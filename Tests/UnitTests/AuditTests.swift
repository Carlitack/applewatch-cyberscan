import CyberCore
import Foundation
@testable import ServiceAudit
import XCTest

private struct Scripted: AuditTransport {
    /// Reçoit le port, TLS ou non, et ce qui est envoyé à chaque étape.
    let answer: @Sendable (UInt16, Bool, Data?) -> Data
    let log = Log()
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Data] = []
        func add(_ d: Data) { lock.withLock { items.append(d) } }
        var all: [Data] { lock.withLock { items } }
    }
    func exchange(host: String, port: UInt16, tls: Bool, steps: [Step], timeout: Duration) async throws -> [Data] {
        steps.map { s in s.send.map(log.add); return answer(port, tls, s.send) }
    }
}

final class AuditTests: XCTestCase {
    private func policy() throws -> ScopePolicy {
        ScopePolicy(scopes: [try AuthorizedScope(label: "labo", target: .network(IPv4Network("10.0.0.0/24")!), justification: "propriétaire")])
    }
    private func run(_ ports: [UInt16], access: Bool = true, _ answer: @escaping @Sendable (UInt16, Bool, Data?) -> Data) async throws -> (AuditReport, [Data]) {
        let t = Scripted(answer: answer)
        return (try await ServiceAuditor(transport: t).audit(host: "10.0.0.5", ports: ports, accessChecks: access, policy: policy()), t.log.all)
    }

    func testRefusesTargetsOutsideTheScope() async throws {
        let t = Scripted { _, _, _ in Data() }
        do { _ = try await ServiceAuditor(transport: t).audit(host: "10.0.1.5", ports: [22], accessChecks: false, policy: policy()); XCTFail("hors périmètre") }
        catch CyberError.outOfScope {}
        XCTAssertTrue(t.log.all.isEmpty)
    }
    func testNeverWritesToAPrinter() async throws {
        let (r, sent) = try await run([515, 9100]) { _, _, _ in Data("x".utf8) }
        XCTAssertTrue(sent.isEmpty); XCTAssertTrue(r.findings.isEmpty)
    }
    func testAccessChecksAreOptional() async throws {
        let (r, sent) = try await run([21, 1883, 6379], access: false) { p, _, _ in p == 21 ? Data("220 (vsFTPd 3.0.3)\r\n".utf8) : Data() }
        XCTAssertFalse(sent.contains { String(decoding: $0, as: UTF8.self).contains("anonymous") || $0.first == 0x10 || $0.starts(with: Data("PING".utf8)) })
        XCTAssertEqual(r.software.first?.title, "vsftpd 3.0.3")
    }
    func testClearTextLoginAndCookieValuesStayPrivate() async throws {
        let (r, _) = try await run([8080]) { _, tls, _ in
            tls ? Data() : Data("HTTP/1.1 200 OK\r\nServer: Apache/2.4.49 (Debian)\r\nSet-Cookie: sid=SECRET123; Path=/\r\n\r\n<html><title>Box</title><input type=\"password\"></html>".utf8)
        }
        XCTAssertEqual(Set(r.findings.map(\.check)), ["http-login", "http-cookie", "http-headers", "http-version"])
        XCTAssertEqual(r.findings.first?.severity, .high, "les plus graves d'abord")
        XCTAssertTrue(r.software[0].isDistributionBuild)
        XCTAssertFalse(String(decoding: try r.json(), as: UTF8.self).contains("SECRET123"))
    }
    func testVNCWithoutPassword() async throws {
        func check(_ types: [UInt8]) async throws -> [String] {
            try await run([5900]) { _, _, sent in sent == nil ? Data("RFB 003.008\n".utf8) : Data(types) }.0.findings.map(\.check)
        }
        let open = try await check([1, 1]), weak = try await check([1, 2]), modern = try await check([1, 30])
        XCTAssertEqual(open, ["vnc-open"]); XCTAssertEqual(weak, ["vnc-weak"]); XCTAssertEqual(modern, [])
    }
    /// Un service qui se tait à la deuxième question ne prouve ni un défaut ni une correction.
    func testSilenceIsNeitherAFlawNorAFix() async throws {
        let banner = Data("220 (vsFTPd 3.0.3)\r\n".utf8), no = Data("530 non\r\n".utf8)
        let (clear, _) = try await run([21]) { _, _, sent in sent == nil ? banner : no }
        XCTAssertEqual(clear.findings.map(\.check), ["ftp-clear"])
        let (silent, _) = try await run([21]) { _, _, sent in sent == nil ? banner : Data() }
        XCTAssertFalse(silent.findings.contains { $0.check == "ftp-clear" }); XCTAssertEqual(silent.services[0].incomplete, true)
        let diff = AuditDiff(from: clear, to: silent)
        XCTAssertTrue(diff.resolved.isEmpty); XCTAssertEqual(diff.unverified.count, 1)
    }
    func testTLS13IsProvenNotAssumed() {
        func hello(_ ext: [UInt8]) -> Data {
            let body = [3, 3] + [UInt8](repeating: 7, count: 32) + [0, 0x13, 0x01, 0, 0, UInt8(ext.count)] + ext
            return Data([22, 3, 3, 0, UInt8(body.count + 4), 2, 0, 0, UInt8(body.count)] + body)
        }
        XCTAssertEqual(TLSProbe.parse(hello([0, 43, 0, 2, 3, 4])).selected, 0x0304)
        XCTAssertNil(TLSProbe.parse(hello([])).selected)
        XCTAssertNil(TLSProbe.parse(Data([21, 3, 3, 0, 2, 2, 40])).selected, "un refus ne prouve aucune version")
    }
    func testDiffOnlyClaimsAFixWhenTheServiceAnswered() {
        func report(_ access: Bool, _ named: Bool, _ checks: [String]) -> AuditReport {
            var s = AuditedService(port: 21); s.name = named ? "FTP" : nil
            return AuditReport(host: "h", startedAt: .now, finishedAt: .now, accessChecks: access, services: [s],
                               findings: checks.map { AuditFinding($0, port: 21, $0, .configuration, .low, evidence: "", recommendation: "", reference: "") })
        }
        let old = report(true, true, ["ftp-anon"])
        XCTAssertEqual(AuditDiff(from: old, to: report(true, true, [])).resolved.count, 1)
        XCTAssertEqual(AuditDiff(from: old, to: report(true, false, [])).unverified.count, 1, "service muet")
        XCTAssertEqual(AuditDiff(from: old, to: report(false, true, [])).unverified.count, 1, "accès non testés")
        XCTAssertEqual(AuditDiff(from: old, to: report(true, true, ["ftp-anon", "ftp-clear"])).appeared.map(\.check), ["ftp-clear"])
        XCTAssertTrue(AuditDiff(from: old, to: old).isEmpty)
    }
    func testExposedFilesNeedTheRightContent() async throws {
        func checks(_ body: String) async throws -> Set<String> {
            Set(try await run([80]) { _, _, _ in Data("HTTP/1.1 200 OK\r\n\r\n\(body)".utf8) }.0.findings.map(\.check))
        }
        let git = try await checks("ref: refs/heads/main\n"), spa = try await checks("<html>app</html>")
        XCTAssertTrue(git.contains("http-git")); XCTAssertFalse(spa.contains("http-git")); XCTAssertFalse(spa.contains("http-status"))
    }
    func testDNSVersion() {
        let q = Array(DNSProbe.versionQuery)
        XCTAssertEqual(q.count, 32)
        let answer: [UInt8] = [0, 0, 0x43, 0x57, 0x84, 0, 0, 1, 0, 1, 0, 0, 0, 0] + q[14...] + [0xC0, 12, 0, 16, 0, 3, 0, 0, 0, 0, 0, 5, 4] + Array("9.18".utf8)
        XCTAssertEqual(DNSProbe.version(Data(answer)), "9.18")
        XCTAssertNil(DNSProbe.version(Data(q)), "une question n'est pas une réponse")
    }
    /// Régression : une machine éteinte obtenait « 0 constat », comme une machine saine.
    func testSilentHostIsAFailureNotACleanReport() async throws {
        struct Partial: AuditTransport {
            let alive: Set<UInt16>
            func exchange(host: String, port: UInt16, tls: Bool, steps: [Step], timeout: Duration) async throws -> [Data] {
                guard alive.contains(port) else { throw CyberError.unavailable("ne répond pas") }
                return steps.map { _ in Data("SSH-2.0-Test_1.0\r\n".utf8) }
            }
        }
        let p = try policy()
        do { _ = try await ServiceAuditor(transport: Partial(alive: [])).audit(host: "10.0.0.5", ports: [22, 80, 445], accessChecks: true, policy: p); XCTFail() }
        catch CyberError.unavailable(let why) { XCTAssertTrue(why.contains("ne répond plus"), why) }
        let r = try await ServiceAuditor(transport: Partial(alive: [22])).audit(host: "10.0.0.5", ports: [22, 445, 9100], accessChecks: true, policy: p)
        XCTAssertEqual(r.services.map(\.reached), [true, false, nil], "9100 imprime tout octet reçu : jamais sollicité")
        // Uniquement des ports volontairement non sollicités : rien à reprocher à la machine.
        let quiet = try await ServiceAuditor(transport: Partial(alive: [])).audit(host: "10.0.0.5", ports: [9100], accessChecks: false, policy: p)
        XCTAssertEqual(quiet.services.count, 1)
    }
    func testTerrapin() {
        var a = SSHProbe.Algorithms(kex: ["curve25519-sha256"], hostKeys: [], ciphers: ["chacha20-poly1305@openssh.com"], macs: [])
        XCTAssertTrue(SSHProbe.terrapin(a))
        a.kex.append("kex-strict-s-v00@openssh.com")
        XCTAssertFalse(SSHProbe.terrapin(a))
    }
    func testBinaryAnswers() {
        XCTAssertEqual(RDPProbe.parse(Data([3, 0, 0, 19, 14, 0xD0, 0, 0, 0, 0, 0, 3, 0, 8, 0, 5, 0, 0, 0])), .nlaRequired)
        XCTAssertEqual(RDPProbe.parse(Data([3, 0, 0, 19, 14, 0xD0, 0, 0, 0, 0, 0, 2, 0, 8, 0, 1, 0, 0, 0])), .tlsWithoutNLA)
        XCTAssertEqual(RDPProbe.parse(Data([3, 0, 0, 11, 6, 0xD0, 0, 0, 0, 0, 0])), .legacy)
        XCTAssertEqual(MQTTProbe.code(Data([0x20, 2, 0, 5])), 5)
        XCTAssertEqual(TLSProbe.hello(version: 0x0303, ciphers: [0x2F], host: "10.0.0.5").count, Int(TLSProbe.hello(version: 0x0303, ciphers: [0x2F], host: "10.0.0.5")[4]) + 5)
    }
    /// Un service hostile contrôle toutes ces données.
    func testGarbageNeverCrashes() {
        var g = SystemRandomNumberGenerator()
        let seeds: [[UInt8]] = [[22, 3, 3, 0, 50, 2, 0, 0, 46, 3, 3], [0, 0, 0, 80, 0xFE, 0x53, 0x4D, 0x42], Array("SSH-2.0-x\n".utf8) + [0, 0, 1, 0, 4, 20], [3, 0, 0, 19, 14, 0xD0], Array("HTTP/1.1 200\r\n\r\n".utf8)]
        for i in 0..<20_000 {
            var b = seeds[i % seeds.count]
            for _ in 0..<Int.random(in: 0...90, using: &g) { b.append(.random(in: 0...255, using: &g)) }
            // Tranche dont les indices ne commencent pas à zéro.
            let d = Data([0, 0] + b)[2...]
            _ = TLSProbe.parse(d); _ = SSHProbe.algorithms(d); _ = SMBProbe.smb2(d); _ = SMBProbe.acceptsSMB1(d)
            _ = RDPProbe.parse(d); _ = DNSProbe.version(d); _ = MQTTProbe.code(d); _ = HTTPReply(d); _ = Fingerprint.printable(d)
        }
        XCTAssertFalse(Fingerprint.printable(Data("a\u{1B}[31m\u{202E}b\n# c".utf8)).contains("\u{1B}"))
    }
}
