import CryptoSecurity
import CyberCore
@testable import CyberWatch
import Database
import PDFKit
import WatchBridge
import XCTest

/// Tests hébergés par l'app : trousseau réel, composition, parcours transverses.
@MainActor
final class AppTests: XCTestCase {
    private func app() throws -> AppModel { try AppModel(container: CyberDatabase.container(inMemory: true), testing: true) }

    func testKeychainRoundTrip() throws {
        let k = KeychainSecretStore(service: "tests.\(UUID())")
        XCTAssertNil(try k.load("a"))
        try k.save(Data("1".utf8), for: "a")
        try k.save(Data("2".utf8), for: "a")
        XCTAssertEqual(try k.load("a"), Data("2".utf8))
        try k.delete("a")
        try k.delete("a")
        XCTAssertNil(try k.load("a"))
    }
    func testScanWithoutScopeFailsAndIsLogged() async throws {
        let a = try app()
        a.start()
        let o = await a.network.scan(scopeID: UUID(), profile: .discovery)
        XCTAssertEqual(o.status, .failed)
        let log = try a.services.repository.fetch(nil as Predicate<CommandHistoryRecord>?)
        XCTAssertEqual(log.map(\.status), ["failed"])
        XCTAssertNil(try a.services.repository.firstTamperedSequence())
    }
    func testServerCreationKeepsKeyOutOfDatabase() throws {
        let a = try app()
        let s = try a.servers.add(name: "", host: "Srv.exemple.fr", port: 22, user: "admin", importedKey: nil)
        XCTAssertTrue(try a.servers.publicKey(of: s).hasPrefix("ssh-ed25519 "))
        XCTAssertNoThrow(try a.services.repository.policy().authorize(host: "srv.exemple.fr"))
        a.servers.delete(s)
        XCTAssertNil(try a.services.secrets.load(SecretKey.sshKey(s.uuid)))
    }
    func testSensitiveCommandFromWatchIsRefusedByDefault() async throws {
        let a = try app()
        let s = try a.servers.add(name: "x", host: "127.0.0.1", port: 1, user: "admin", importedKey: nil)
        let refused = await a.servers.run("reboot", service: nil, on: s.uuid, confirmed: true, origin: .watch)
        XCTAssertTrue(refused.result?.contains("désactivées") == true, refused.result ?? "")
        let unconfirmed = await a.servers.run("reboot", service: nil, on: s.uuid, confirmed: false, origin: .watch)
        XCTAssertTrue(unconfirmed.result?.contains("Confirmation") == true)
    }
    func testWatchCommandsAreConfirmedByTheEngineAndRunOnce() async throws {
        let a = try app()
        a.start()
        guard case .snapshot? = await a.watch.handle(.command(.refresh))?.payload else { return XCTFail("instantané attendu") }

        let m = WatchMessage.command(.scanNetwork(scopeID: UUID()))
        guard case .operation(let first)? = await a.watch.handle(m)?.payload else { return XCTFail() }
        XCTAssertEqual(first.status, .pending, "rien n'est annoncé avant le moteur")
        for _ in 0..<100 where a.services.operations.operation(m.id)?.status.isFinal != true { try await Task.sleep(for: .milliseconds(20)) }
        guard case .operation(let second)? = await a.watch.handle(m)?.payload else { return XCTFail() }
        XCTAssertEqual(second.status, .failed)
        XCTAssertEqual(try a.services.repository.fetch(nil as Predicate<CommandHistoryRecord>?).count, 1, "le renvoi ne relance rien")

        guard case .operation(let old)? = await a.watch.handle(.command(.stopAll, date: .now.addingTimeInterval(-600)))?.payload else { return XCTFail() }
        XCTAssertEqual(old.status, .failed)
    }
    func testPDFPaginates() {
        let d = PDFDocument(data: PDFExport.render("# Titre\n" + String(repeating: "ligne accentuée é\n", count: 300)))
        XCTAssertGreaterThan(d?.pageCount ?? 0, 2)
        XCTAssertTrue(d?.string?.contains("accentuée") == true)
    }
    func testBonjourTypesAreDeclared() {
        XCTAssertFalse((Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String] ?? []).isEmpty)
    }
}
