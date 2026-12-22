import CryptoSecurity
import CyberCore
import NetworkScanner
@testable import SSHManager
import WatchBridge
import XCTest

final class ScopeTests: XCTestCase {
    func scope(_ t: String, expires: Date? = nil) throws -> AuthorizedScope {
        try AuthorizedScope(label: "", target: .init(parsing: t), justification: "propriétaire", expiresAt: expires)
    }
    func testDefaultDeny() {
        XCTAssertThrowsError(try ScopePolicy(scopes: []).authorize(host: "192.168.1.1")) { XCTAssertEqual($0 as? CyberError, .outOfScope("192.168.1.1/32")) }
    }
    func testNetworkMustBeFullyCovered() throws {
        let p = ScopePolicy(scopes: [try scope("192.168.1.0/24")])
        XCTAssertNoThrow(try p.authorize(network: IPv4Network("192.168.1.128/25")!))
        XCTAssertThrowsError(try p.authorize(network: IPv4Network("192.168.0.0/23")!))
        XCTAssertThrowsError(try p.authorize(host: "192.168.2.1"))
    }
    func testWildcardDoesNotLeak() throws {
        let p = ScopePolicy(scopes: [try scope("*.exemple.fr")])
        XCTAssertNoThrow(try p.authorize(host: "A.Exemple.fr"))
        for bad in ["exemple.fr", "mauvaisexemple.fr", "exemple.fr.pirate.com"] { XCTAssertThrowsError(try p.authorize(host: bad), bad) }
        XCTAssertThrowsError(try scope("*.fr"))
        XCTAssertThrowsError(try scope("*"))
    }
    func testExpiryAndJustification() throws {
        let p = ScopePolicy(scopes: [try scope("10.0.0.0/24", expires: .now.addingTimeInterval(-1))])
        XCTAssertThrowsError(try p.authorize(host: "10.0.0.1")) { XCTAssertEqual($0 as? CyberError, .scopeExpired("10.0.0.1/32")) }
        XCTAssertThrowsError(try AuthorizedScope(label: "", target: .init(parsing: "10.0.0.1"), justification: "   "))
    }
    func testScannerSendsNothingOutOfScope() async throws {
        final class Recorder: PortProbing, @unchecked Sendable {
            var touched = false
            func probe(host: String, port: UInt16, timeout: Duration) async -> ProbeOutcome { touched = true; return .noResponse }
        }
        struct NoNames: NameResolving { func reverseName(of ip: IPv4) async -> String? { nil } }
        let r = Recorder()
        let e = ScanEngine(prober: r, resolver: NoNames(), browser: nil)
        do { _ = try await e.scan(IPv4Network("8.8.8.0/24")!, ports: [80], policy: ScopePolicy(scopes: [try scope("10.0.0.0/8")])); XCTFail() } catch {}
        do { _ = try await e.scan(IPv4Network("10.0.0.0/16")!, ports: [80], policy: ScopePolicy(scopes: [try scope("10.0.0.0/8")])); XCTFail() } catch {}
        XCTAssertFalse(r.touched)
    }
}

final class CommandSafetyTests: XCTestCase {
    func testServiceNameCannotInjectShell() {
        let c = ServerCommand.find("service.restart")!
        for bad in ["nginx; rm -rf /", "$(id)", "`id`", "-H root@x", "a b", "", "x\nid", "a|b", "é"] { XCTAssertThrowsError(try c.render(service: bad, confirmed: true), bad) }
        XCTAssertEqual(try c.render(service: "php8.2-fpm", confirmed: true), "sudo -n systemctl restart -- php8.2-fpm")
    }
    func testSensitiveRequiresConfirmation() {
        for c in ServerCommand.catalog where c.risk == .sensitive {
            XCTAssertThrowsError(try c.render(service: "nginx", confirmed: false)) { XCTAssertEqual($0 as? CyberError, .confirmationRequired(c.title)) }
        }
        for c in ServerCommand.catalog where c.risk == .readOnly { XCTAssertFalse(c.template.contains("sudo"), c.id) }
    }
    func testEndpointValidation() {
        XCTAssertThrowsError(try SSHEndpoint(host: "a b", user: "root", trustedFingerprint: nil))
        XCTAssertThrowsError(try SSHEndpoint(host: "x.fr", port: 0, user: "root", trustedFingerprint: nil))
        XCTAssertThrowsError(try SSHEndpoint(host: "x.fr", user: "-oProxy", trustedFingerprint: nil))
    }
}

final class WatchCommandTests: XCTestCase {
    func testDuplicateAndStaleCommandsAreNotExecuted() {
        var l = CommandLedger()
        let m = WatchMessage.command(.stopAll)
        XCTAssertEqual(l.receive(m), .execute(.stopAll))
        XCTAssertEqual(l.receive(m), .duplicate)
        guard case .reject = l.receive(.command(.stopAll, date: .now.addingTimeInterval(-300))) else { return XCTFail() }
        guard case .reject = l.receive(.command(.stopAll, date: .now.addingTimeInterval(900))) else { return XCTFail() }
        guard case .reject = l.receive(WatchMessage(module: .osint, payload: .failure(""))) else { return XCTFail() }
    }
}

final class VaultTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testRoundTripAndCiphertext() throws {
        let v = EvidenceVault(store: InMemorySecretStore(), directory: dir), secret = Data("capture confidentielle".utf8)
        let r = try v.seal(secret)
        let raw = try Data(contentsOf: dir.appendingPathComponent(r.fileName))
        XCTAssertNil(raw.range(of: secret))
        XCTAssertEqual(try v.open(r.fileName, expecting: r.sha256), secret)
        XCTAssertThrowsError(try v.open("../" + r.fileName, expecting: r.sha256))
    }
    func testTamperingAndSwapDetected() throws {
        let v = EvidenceVault(store: InMemorySecretStore(), directory: dir)
        let a = try v.seal(Data("a".utf8)), b = try v.seal(Data("b".utf8))
        let ua = dir.appendingPathComponent(a.fileName), ub = dir.appendingPathComponent(b.fileName)
        var raw = try Data(contentsOf: ua)
        try Data(contentsOf: ub).write(to: ua)
        XCTAssertThrowsError(try v.open(a.fileName, expecting: a.sha256))
        raw[raw.count - 1] ^= 1
        try raw.write(to: ua)
        XCTAssertThrowsError(try v.open(a.fileName, expecting: a.sha256))
    }
    func testMissingKeyIsReported() throws {
        let store = InMemorySecretStore(), v = EvidenceVault(store: store, directory: dir)
        let r = try v.seal(Data("a".utf8))
        store.delete(SecretKey.evidenceKey)
        XCTAssertThrowsError(try v.open(r.fileName, expecting: r.sha256))
        XCTAssertNil(store.load(SecretKey.evidenceKey))
    }
    func testAuditChain() {
        var previous = AuditChain.genesis
        var entries = ["a", "b", "c"].map { c in previous = AuditChain.hash(previous: previous, content: c); return AuditChain.Entry(content: c, hash: previous) }
        XCTAssertNil(AuditChain.firstBrokenIndex(entries))
        XCTAssertNil(AuditChain.firstBrokenIndex(Array(entries.dropFirst()), anchor: entries[0].hash))
        var cut = entries
        cut.remove(at: 1)
        XCTAssertEqual(AuditChain.firstBrokenIndex(cut), 1)
        entries[1] = .init(content: "falsifié", hash: entries[1].hash)
        XCTAssertEqual(AuditChain.firstBrokenIndex(entries), 1)
    }
}

final class SSHKeyTests: XCTestCase {
    func testOpenSSHImportMatchesSSHKeygen() throws {
        let k = try SSHKeyPair(openSSHPrivateKey: Fixtures.privateKey)
        XCTAssertEqual(k.authorizedKeysLine(comment: "test"), Fixtures.publicKey)
        XCTAssertEqual(HostKeyFingerprint.sha256(openSSHPublicKey: Fixtures.publicKey), Fixtures.fingerprint)
        XCTAssertThrowsError(try SSHKeyPair(openSSHPrivateKey: Fixtures.encryptedKey)) { XCTAssertTrue($0.localizedDescription.contains("phrase secrète")) }
        XCTAssertThrowsError(try SSHKeyPair(openSSHPrivateKey: "bonjour"))
    }
    func testRawRoundTrip() throws {
        let k = SSHKeyPair()
        XCTAssertEqual(try SSHKeyPair(rawRepresentation: k.rawRepresentation).authorizedKeysLine(), k.authorizedKeysLine())
    }
}
