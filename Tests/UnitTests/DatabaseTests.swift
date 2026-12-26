#if canImport(SwiftData)
import CyberCore
import Database
import NetworkScanner
import SecurityEngine
import SSHManager
import SwiftData
@testable import VulnerabilityMonitor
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
    /// Régression : un disque passé de 86 à 96 % restait signalé « élevé » tant que l'alerte n'était pas acquittée.
    func testWorseningAlertIsRaisedAgain() throws {
        let r = try repo()
        func event(_ s: Severity, _ detail: String) -> SecurityEvent { .init(module: .servers, severity: s, title: "srv", detail: detail, key: "disk") }
        let id = try XCTUnwrap(r.raise(event(.high, "86 %"))).uuid
        XCTAssertNil(try r.raise(event(.medium, "80 %")))
        let worse = try XCTUnwrap(r.raise(event(.critical, "96 %")))
        XCTAssertEqual(worse.uuid, id); XCTAssertEqual(worse.level, .critical); XCTAssertEqual(worse.detail, "96 %")
        XCTAssertEqual(try r.fetch(nil as Predicate<SecurityAlertRecord>?).count, 1)
    }
    func testScoreIgnoresEmptyStaleAndUntestedScans() throws {
        let r = try repo(), scope = try AuthorizedScope(label: "labo", target: .network(net), justification: "propriétaire")
        func state(_ id: String) throws -> PostureIndicator.State? { try Posture(r.postureFacts(wifiEncrypted: nil)).indicators.first { $0.id == id }?.state }
        _ = try r.store(report([]), scope: scope)
        XCTAssertNil(try r.postureFacts(wifiEncrypted: nil).lastScan, "un relevé vide ne prouve rien")
        XCTAssertEqual(try state("devices"), .unknown)
        // Port 80 seul : présence connue, ports en clair non.
        _ = try r.store(report(["10.0.0.1"]), scope: scope)
        XCTAssertNotNil(try r.postureFacts(wifiEncrypted: nil).lastScan)
        XCTAssertEqual(try state("cleartext"), .unknown)
        let d = try XCTUnwrap(r.fetch(nil as Predicate<DeviceRecord>?).first)
        try r.update(d, with: .init(ip: IPv4("10.0.0.1")!, openPorts: [.init(port: 23, latencyMS: 1)], lastSeen: .now), tested: PortProfile.extended.ports)
        XCTAssertEqual(try state("cleartext"), .bad)
        // Une analyse qui ne teste pas ces ports ne fait pas disparaître Telnet.
        _ = try r.store(report(["10.0.0.1"]), scope: scope)
        XCTAssertEqual(try state("cleartext"), .bad)
        XCTAssertEqual(d.lastObservation?.openPorts.map(\.port), [23, 80])
        XCTAssertNil(try r.postureFacts(wifiEncrypted: nil, now: .now.addingTimeInterval(8 * 86400)).unacknowledgedDevices, "appareils vus il y a plus de 7 jours")
    }
    func testUnreachableServerIsNotHealthy() throws {
        let r = try repo(), s = ServerRecord(name: "srv", host: "srv.exemple.fr", port: 22, user: "u")
        r.context.insert(s)
        try r.save()
        XCTAssertEqual(s.condition(), .never)
        let healthy = try ServerHealth(parsing: "#mem\nMemTotal: 100 kB\nMemAvailable: 90 kB\n")
        try r.store(healthy, for: s)
        XCTAssertEqual(s.condition(), .good)
        XCTAssertEqual(s.condition(at: .now.addingTimeInterval(8 * 86400)), .stale)
        XCTAssertTrue(try r.storeFailure("délai dépassé", for: s))
        XCTAssertFalse(try r.storeFailure("délai dépassé", for: s), "déjà signalé")
        XCTAssertNotNil(s.condition().issue)
        let f = try r.postureFacts(wifiEncrypted: nil)
        XCTAssertEqual([f.serversTotal, f.serversChecked, f.serversWithIssues], [1, 1, 1])
        try r.store(healthy, for: s)
        XCTAssertEqual(s.condition(), .good)
        XCTAssertNil(s.lastFailureAt)
    }
    func testExploitationDiscoveredLaterReopensTheEntry() throws {
        let r = try repo()
        var v = VulnerabilityRecord(id: "CVE-2024-0001", summary: "", references: [], configurations: [])
        let first = try r.store(v)
        XCTAssertTrue(first.isNew); XCTAssertFalse(first.becameExploited)
        first.entry.isDismissed = true
        XCTAssertFalse(try r.store(v).becameExploited)
        XCTAssertTrue(first.entry.isDismissed)
        v.kevAdded = "2024-07-01"
        let again = try r.store(v)
        XCTAssertFalse(again.isNew); XCTAssertTrue(again.becameExploited)
        XCTAssertFalse(again.entry.isDismissed, "à revoir")
        XCTAssertFalse(try r.store(v).becameExploited, "signalé une seule fois")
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
        func open() throws -> ModelContainer { try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)) }
        let scope = ScopeRecord(try AuthorizedScope(label: "l", target: .init(parsing: "*.exemple.fr"), justification: "contrat"))
        let id = scope.uuid
        let first = Repository(container: try open())
        first.context.insert(scope)
        try first.save()
        XCTAssertEqual(try Repository(container: open()).policy().scopes.first?.id, id)
    }
}
#endif
