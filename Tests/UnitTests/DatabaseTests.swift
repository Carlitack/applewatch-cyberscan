#if canImport(SwiftData)
import CyberCore
import Database
import NetworkScanner
import SecurityEngine
import SwiftData
import XCTest

@MainActor
final class DatabaseTests: XCTestCase {
    let net = IPv4Network("10.0.0.0/24")!
    func repo() throws -> Repository { Repository(container: try CyberDatabase.container(inMemory: true)) }
    func report(_ ips: [String], at d: Date = .now) -> ScanReport {
        .init(network: net, startedAt: d, finishedAt: d, ports: [80], hosts: ips.map { .init(ip: IPv4($0)!, openPorts: [.init(port: 80, latencyMS: 1)], lastSeen: d) })
    }
    func testSchemaListsRequestedModels() {
        let names = Set(Schema(versionedSchema: SchemaV1.self).entities.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["Device", "Network", "ScanSession", "ScanResult", "BluetoothDevice", "Domain", "IPAddress", "Vulnerability", "PentestProject",
                                           "PentestFinding", "PentestEvidence", "Server", "ServerMetric", "CommandHistory", "SecurityAlert", "ApplicationSettings"]))
    }
    func testScanStorageDetectsNewDevicesAfterBaseline() throws {
        let r = try repo(), scope = try AuthorizedScope(label: "labo", target: .network(net), justification: "propriétaire")
        XCTAssertTrue(try r.store(report(["10.0.0.1"], at: .now.addingTimeInterval(-60)), scope: scope).newDevices.isEmpty)
        let second = try r.store(report(["10.0.0.2"]), scope: scope)
        XCTAssertEqual(second.newDevices.map(\.ip), ["10.0.0.2"])
        XCTAssertEqual(second.diff?.silent, [IPv4("10.0.0.1")!])
        XCTAssertEqual(try r.fetch(nil as Predicate<DeviceRecord>?).count, 2)
        XCTAssertEqual(try r.count(#Predicate<DeviceRecord> { $0.respondedLastScan }), 1)
        let n = try XCTUnwrap(r.fetch(nil as Predicate<NetworkRecord>?).first)
        r.context.delete(n)
        try r.save()
        XCTAssertTrue(try r.fetch(nil as Predicate<ScanResultRecord>?).isEmpty, "suppression en cascade")
        XCTAssertTrue(try r.fetch(nil as Predicate<DeviceRecord>?).isEmpty)
    }
    func testDeletingScopeRemovesItsData() throws {
        let r = try repo(), scope = try AuthorizedScope(label: "labo", target: .network(net), justification: "propriétaire")
        let record = ScopeRecord(scope)
        r.context.insert(record)
        _ = try r.store(report(["10.0.0.1"]), scope: scope)
        try r.delete(record)
        XCTAssertTrue(try r.policy().scopes.isEmpty)
        XCTAssertTrue(try r.fetch(nil as Predicate<DeviceRecord>?).isEmpty)
    }
    func testAlertsAreDeduplicatedUntilAcknowledged() throws {
        let r = try repo()
        func event() -> SecurityEvent { .init(module: .network, severity: .high, title: "t", detail: "d", key: "k") }
        let a = try XCTUnwrap(r.raise(event()))
        XCTAssertNil(try r.raise(event()))
        a.isAcknowledged = true
        try r.save()
        XCTAssertNotNil(try r.raise(event()))
    }
    func testAuditLogDetectsTamperingAndSurvivesPurge() throws {
        let r = try repo()
        for i in 0..<4 {
            let d = Date.now.addingTimeInterval(i < 2 ? -100 * 86400 : 0)
            var o = CyberOperation(createdAt: d, module: .osint, action: "a\(i)")
            try o.transition(to: .cancelled, at: d)
            try r.log(o)
            try r.log(o)
        }
        XCTAssertNil(try r.firstTamperedSequence())
        try r.purge()
        let rest = try r.fetch(nil as Predicate<CommandHistoryRecord>?, sort: [SortDescriptor(\.sequence)])
        XCTAssertEqual(rest.map(\.sequence), [3, 4])
        XCTAssertNil(try r.firstTamperedSequence())
        rest[0].action = "falsifié"
        XCTAssertEqual(try r.firstTamperedSequence(), 3)
    }
    func testPersistsOnDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).store")
        let schema = Schema(versionedSchema: SchemaV1.self)
        func open() throws -> ModelContainer { try ModelContainer(for: schema, migrationPlan: CyberWatchMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)) }
        let scope = ScopeRecord(try AuthorizedScope(label: "l", target: .init(parsing: "*.exemple.fr"), justification: "contrat"))
        let id = scope.uuid
        let first = Repository(container: try open())
        first.context.insert(scope)
        try first.save()
        XCTAssertEqual(try Repository(container: open()).policy().scopes.first?.id, id)
    }
}
#endif
