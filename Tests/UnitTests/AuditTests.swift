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
            _ = RDPProbe.parse(d); _ = MQTTProbe.code(d); _ = HTTPReply(d); _ = Fingerprint.printable(d)
        }
        XCTAssertFalse(Fingerprint.printable(Data("a\u{1B}[31m\u{202E}b\n# c".utf8)).contains("\u{1B}"))
    }
}
