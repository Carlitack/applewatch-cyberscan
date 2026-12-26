import CyberCore
import SSHManager
import XCTest

/// Tests contre un véritable `sshd` local. Lancés par `Scripts/ssh-integration.sh`, qui fournit l'environnement ;
/// ignorés (et signalés comme tels) sinon.
final class SSHIntegrationTests: XCTestCase {
    struct Setup {
        let host: String, port: Int, user: String, key: SSHKeyPair, fingerprint: String
        var policy: ScopePolicy { get throws { try SSHIntegrationTests.localhost() } }
    }
    static func localhost() throws -> ScopePolicy { ScopePolicy(scopes: [try AuthorizedScope(label: "test", target: .init(parsing: "127.0.0.1"), justification: "machine locale")]) }
    func setup() throws -> Setup {
        let e = ProcessInfo.processInfo.environment
        guard let port = e["CW_SSH_PORT"].flatMap(Int.init), let user = e["CW_SSH_USER"], let path = e["CW_SSH_KEY"], let f = e["CW_SSH_FINGERPRINT"] else {
            throw XCTSkip("CW_SSH_* non défini : utiliser Scripts/ssh-integration.sh")
        }
        return Setup(host: "127.0.0.1", port: port, user: user, key: try SSHKeyPair(openSSHPrivateKey: String(contentsOfFile: path, encoding: .utf8)), fingerprint: f)
    }
    func endpoint(_ s: Setup, _ f: String?) throws -> SSHEndpoint { try SSHEndpoint(host: s.host, port: s.port, user: s.user, trustedFingerprint: f) }

    func testCommandOutputAndExitStatus() async throws {
        let s = try setup()
        let o = try await SSHClient().run("echo bonjour; echo oups >&2; exit 3", on: endpoint(s, s.fingerprint), key: s.key, policy: s.policy)
        XCTAssertEqual(o, CommandOutput(exitStatus: 3, standardOutput: "bonjour\n", standardError: "oups\n"))
    }
    func testServerOutsideTheScopeIsNeverContacted() async throws {
        let s = try setup()
        do { _ = try await SSHClient().run("true", on: endpoint(s, s.fingerprint), key: s.key, policy: ScopePolicy(scopes: [])); XCTFail() }
        catch { guard case CyberError.outOfScope? = error as? CyberError else { return XCTFail("\(error)") } }
    }
    func testUnknownHostKeyIsRefusedWithItsFingerprint() async throws {
        let s = try setup()
        do { _ = try await SSHClient().run("true", on: endpoint(s, nil), key: s.key, policy: s.policy); XCTFail() }
        catch { XCTAssertEqual(error as? SSHError, .unknownHostKey(fingerprint: s.fingerprint)) }
    }
    func testChangedHostKeyIsRefused() async throws {
        let s = try setup()
        do { _ = try await SSHClient().run("true", on: endpoint(s, "SHA256:autre"), key: s.key, policy: s.policy); XCTFail() }
        catch { XCTAssertEqual(error as? SSHError, .hostKeyChanged(expected: "SHA256:autre", received: s.fingerprint)) }
    }
    func testWrongKeyFails() async throws {
        let s = try setup()
        do { _ = try await SSHClient().run("true", on: endpoint(s, s.fingerprint), key: SSHKeyPair(), policy: s.policy); XCTFail() }
        catch { XCTAssertEqual(error as? SSHError, .authenticationFailed) }
    }
    func testTimeoutCancellationAndOutputLimit() async throws {
        let s = try setup(), e = try endpoint(s, s.fingerprint)
        do { _ = try await SSHClient().run("sleep 20", on: e, key: s.key, policy: s.policy, timeout: .seconds(1)); XCTFail() }
        catch { XCTAssertEqual(error as? SSHError, .timeout) }
        do { _ = try await SSHClient().run("head -c 2000000 /dev/zero", on: e, key: s.key, policy: s.policy); XCTFail() }
        catch { XCTAssertEqual(error as? SSHError, .outputTooLarge) }
        let start = ContinuousClock.now
        let t = Task { try await SSHClient().run("sleep 20", on: e, key: s.key, policy: s.policy) }
        try await Task.sleep(for: .milliseconds(500))
        t.cancel()
        do { _ = try await t.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }
    func testHealthProbe() async throws {
        #if !os(Linux)
        throw XCTSkip("La sonde lit /proc : serveur Linux requis")
        #else
        let s = try setup()
        let o = try await SSHClient().run(ServerHealth.probeCommand, on: endpoint(s, s.fingerprint), key: s.key, policy: s.policy)
        let h = try ServerHealth(parsing: o.standardOutput)
        XCTAssertNotNil(h.cpuPercent)
        XCTAssertNotNil(h.memoryPercent)
        XCTAssertNotNil(h.uptimeSeconds)
        XCTAssertFalse(h.disks.isEmpty)
        #endif
    }
    func testConnectionRefused() async throws {
        do { _ = try await SSHClient().run("true", on: SSHEndpoint(host: "127.0.0.1", port: 1, user: "x", trustedFingerprint: nil), key: SSHKeyPair(), policy: Self.localhost()); XCTFail() }
        catch SSHError.connectionFailed {}
    }
}
