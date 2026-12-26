import CyberCore
@testable import PentestManager
import SecurityEngine
@testable import SSHManager
@testable import WatchBridge
import XCTest

final class ServerTests: XCTestCase {
    func testHealthParsing() throws {
        let h = try ServerHealth(parsing: """
        #host
        web1
        #cpu1
        cpu  100 0 100 800 0 0 0 0 0 0
        #cpu2
        cpu  150 0 150 850 50 0 0 0 0 0
        #mem
        MemTotal:       2000000 kB
        MemAvailable:    100000 kB
        #load
        0.42 0.30 0.20 1/200 1234
        #uptime
        86400.55 1000.0
        #disk
        Filesystem 1024-blocks Used Available Capacity Mounted on
        /dev/vda1 1000 960 40 96% /
        udev 500 0 500 0% /dev
        #units
        nginx.service loaded failed failed A server
        """)
        XCTAssertEqual(h.hostname, "web1")
        XCTAssertEqual(h.cpuPercent!, 50, accuracy: 0.01)
        XCTAssertEqual(h.memoryPercent!, 95, accuracy: 0.01)
        XCTAssertEqual(h.load1, 0.42)
        XCTAssertEqual(h.disks, [.init(mount: "/", totalKB: 1000, usedPercent: 96)])
        XCTAssertEqual(h.failedUnits, ["nginx.service"])
        XCTAssertEqual(h.issues.map(\.severity), [.critical, .high, .high])
        XCTAssertEqual(h.issues.map(\.key), ["disk|/", "memory", "units"], "la clé ne dépend pas de la valeur mesurée")
        XCTAssertThrowsError(try ServerHealth(parsing: "sh: command not found"))
    }
    /// Régression : une valeur absurde envoyée par le serveur arrêtait l'app.
    /// Régression : un montage illisible faisait compter les disques deux fois et ajoutait les paquets « snap », toujours à 100 %.
    func testOnlyRealVolumesAreMeasured() throws {
        let h = try ServerHealth(parsing: """
        #mem
        MemTotal: 100 kB
        #disk
        Filesystem 1024-blocks Used Available Capacity Mounted on
        udev 1000 0 1000 0% /dev
        tmpfs 1000 10 990 1% /run
        rpool/ROOT/ubuntu 1000 870 130 87% /
        /dev/loop3 1000 1000 0 100% /snap/core/1
        /dev/sda1 1000 100 900 10% /boot
        efivarfs 100 90 10 90% /sys/firmware/efi/efivars
        overlay 1000 990 10 99% /var/lib/docker/overlay2/x/merged
        nas:/partage 1000 500 500 50% /mnt/nas disque
        /dev/sda1 1000 100 900 10% /boot
        """)
        XCTAssertEqual(h.disks.map(\.mount), ["/", "/boot", "/mnt/nas disque"])
        XCTAssertEqual(h.issues.map(\.key), ["disk|/"])
    }
    func testAbsurdMeasuresAreDiscarded() throws {
        for v in ["1e30", "inf", "nan", "-5", "1e400"] {
            let h = try ServerHealth(parsing: "#mem\nMemTotal: \(v) kB\nMemAvailable: \(v) kB\n#uptime\n\(v) 1\n#load\n\(v) 0 0\n")
            XCTAssertNil(h.memoryTotalMB, v); XCTAssertNil(h.memoryPercent, v); XCTAssertNil(h.uptimeSeconds, v); XCTAssertNil(h.load1, v)
        }
        XCTAssertEqual(try ServerHealth(parsing: "#mem\nMemTotal: 100 kB\nMemAvailable: 900 kB\n").memoryPercent, 0)
    }
    func testNoSystemdIsUnknownNotHealthy() throws {
        XCTAssertNil(try ServerHealth(parsing: "#mem\nMemTotal: 10 kB\n").failedUnits)
        XCTAssertEqual(try ServerHealth(parsing: "#mem\nMemTotal: 10 kB\n#units\n").failedUnits, [])
    }
}

final class PentestTests: XCTestCase {
    func testChecklistCoversAllCategories() throws {
        let items = try Checklist.load()
        XCTAssertEqual(Set(items.map(\.category)), Set(PentestCategory.allCases))
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
    }
    /// Valeurs de référence publiées par le NVD / FIRST.
    func testCVSS31() throws {
        for (v, s) in [("AV:N/AC:L/PR:N/UI:N/S:C/C:H/I:H/A:H", 10.0), ("AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H", 9.8), ("AV:N/AC:H/PR:N/UI:N/S:U/C:H/I:H/A:H", 8.1),
                       ("AV:N/AC:L/PR:N/UI:R/S:C/C:L/I:L/A:N", 6.1), ("AV:L/AC:L/PR:L/UI:N/S:U/C:H/I:N/A:N", 5.5), ("AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:N/A:N", 0)] {
            XCTAssertEqual(try CVSS31.baseScore("CVSS:3.1/" + v), s, v)
        }
        XCTAssertThrowsError(try CVSS31.baseScore("CVSS:3.1/AV:N"))
        XCTAssertThrowsError(try CVSS31.baseScore("n'importe quoi"))
    }
    func testReport() throws {
        let scope = try AuthorizedScope(label: "", target: .init(parsing: "*.exemple.fr"), justification: "Contrat 42")
        let f = { (t: String, s: Severity) in PentestReport.Finding(title: t, category: .application, severity: s, status: .open, target: "", cvssVector: "", details: "", recommendation: "Corriger", evidence: [("capture", "abc")]) }
        let m = PentestReport(name: "Audit", client: "Exemple", scope: [scope], notes: "", date: .now, findings: [f("mineur", .low), f("grave", .critical)], checklist: [], journal: ["ok"]).markdown()
        XCTAssertLessThan(m.range(of: "grave")!.lowerBound, m.range(of: "mineur")!.lowerBound)
        XCTAssertTrue(m.contains("*.exemple.fr — Contrat 42"))
        XCTAssertTrue(m.contains("SHA-256 abc"))
    }
}

final class PostureTests: XCTestCase {
    func testNoScoreWithoutMeasurements() {
        let p = Posture(PostureFacts())
        XCTAssertNil(p.score)
        XCTAssertEqual(p.coveragePercent, 10)
        XCTAssertEqual(p.indicators.reduce(0) { $0 + $1.weight }, 100)
    }
    func testScoreIsDerivedFromMeasuredIndicators() {
        var f = PostureFacts()
        f.appLockEnabled = true; f.wifiEncrypted = true; f.lastScan = .now; f.unacknowledgedDevices = 1; f.cleartextServices = 1
        let p = Posture(f)
        XCTAssertEqual(p.coveragePercent, 55)
        XCTAssertEqual(p.score, 59) // (10 + 15 + 7,5 + 0) / 55
    }
    /// Régression : une découverte rapide, qui ne teste pas ces ports, donnait « aucun service en clair ».
    func testUntestedCleartextPortsAreUnknown() {
        var f = PostureFacts()
        f.lastScan = .now; f.unacknowledgedDevices = 0; f.cleartextServices = 0; f.cleartextUntested = 1
        func state() -> PostureIndicator.State? { Posture(f).indicators.first { $0.id == "cleartext" }?.state }
        XCTAssertEqual(state(), .unknown)
        f.cleartextServices = 1
        XCTAssertEqual(state(), .bad, "un port trouvé ouvert suffit à conclure")
        f.cleartextServices = 0; f.cleartextUntested = 0
        XCTAssertEqual(state(), .good)
        f.cleartextServices = nil; f.unacknowledgedDevices = nil
        XCTAssertEqual(state(), .unknown, "aucun appareil n'a répondu")
        XCTAssertNil(Posture(f).score)
    }
    func testStaleScanIsUnknown() {
        var f = PostureFacts()
        f.lastScan = .now.addingTimeInterval(-8 * 86400); f.unacknowledgedDevices = 0; f.cleartextServices = 0
        XCTAssertEqual(Posture(f).indicators.first { $0.id == "devices" }?.state, .unknown)
    }
}

final class WatchProtocolTests: XCTestCase {
    func testRoundTripAndTypes() throws {
        var snapshot = DashboardSnapshot()
        snapshot.devices = (0..<200).map { .init(id: "\($0)", title: String(repeating: "x", count: 500), detail: "d") }
        let messages = [WatchMessage.command(.runCommand(serverID: UUID(), commandID: "uptime", confirmed: false)),
                        WatchMessage(module: .network, payload: .operation(.init(module: .network, action: "a"))),
                        WatchMessage(module: .osint, payload: .failure("x")), WatchMessage(module: .securityCenter, payload: .snapshot(snapshot.trimmed()))]
        XCTAssertEqual(messages.map(\.type), [.command, .status, .error, .synchronization])
        for m in messages { XCTAssertEqual(try WatchMessage(decoding: m.encoded()).payload, m.payload) }
        XCTAssertLessThan(try messages[3].encoded().count, 20_000)
        XCTAssertThrowsError(try WatchMessage(decoding: Data(#"{"version":99}"#.utf8)))
    }
    func testPendingNeedsRealConfirmation() throws {
        var p = PendingCommands()
        let m = WatchMessage.command(.stopAll)
        p.add(m)
        XCTAssertEqual(p.entries[0].operation.status, .pending)
        XCTAssertEqual(p.resendable().map(\.id), [m.id])
        var o = CyberOperation(id: m.id, module: .securityCenter, action: "x")
        try o.transition(to: .running)
        let running = o
        try o.transition(to: .completed)
        p.apply(o)
        XCTAssertEqual(p.entries[0].operation.status, .completed)
        p.apply(running) // arrivé en retard
        XCTAssertEqual(p.entries[0].operation.status, .completed)
        XCTAssertTrue(p.resendable().isEmpty)
    }
    /// Régression : après une coupure, l'arrêt d'urgence partait avant l'analyse qu'il devait arrêter.
    func testEmergencyStopAlsoCancelsWhatWasNotSent() {
        var p = PendingCommands()
        let t = Date(), scan = WatchMessage.command(.scanNetwork(scopeID: UUID()), date: t), refresh = WatchMessage.command(.refresh, date: t.addingTimeInterval(1))
        p.add(scan); p.add(refresh)
        XCTAssertEqual(p.resendable().map(\.id), [scan.id, refresh.id], "dans l'ordre des gestes")
        let stop = WatchMessage.command(.stopAll, date: t.addingTimeInterval(2)), after = WatchMessage.command(.refresh, date: t.addingTimeInterval(3))
        p.add(stop); p.add(after)
        XCTAssertEqual(p.resendable().map(\.id), [stop.id, after.id])
        XCTAssertEqual(p.entries.last?.operation.status, .cancelled)
        // Côté iPhone : une commande plus ancienne que l'arrêt, livrée après lui, est refusée.
        var l = CommandLedger()
        XCTAssertEqual(l.receive(stop), .execute(.stopAll))
        guard case .reject = l.receive(scan) else { return XCTFail() }
        XCTAssertEqual(l.receive(after), .execute(.refresh))
    }
    func testAlertsReceivedBySnapshot() {
        func alert(_ id: UUID, _ s: Severity, _ d: Date) -> WatchAlert { .init(id: id, date: d, module: .servers, severity: s, title: "t", detail: "d") }
        let now = Date(), id = UUID()
        var s = DashboardSnapshot(); s.date = now
        XCTAssertFalse(s.receive(alert(UUID(), .high, now.addingTimeInterval(-60))), "déjà acquittée sur l'iPhone")
        XCTAssertEqual(s.alertCount, 0)
        XCTAssertTrue(s.receive(alert(id, .high, now.addingTimeInterval(1))))
        XCTAssertTrue(s.receive(alert(id, .critical, now.addingTimeInterval(2))), "aggravée")
        XCTAssertEqual(s.alerts.map(\.severity), [.critical]); XCTAssertEqual(s.alertCount, 1)
        XCTAssertTrue(s.receive(alert(id, .high, now)), "arrivée en retard : toujours en attente")
        XCTAssertEqual(s.alerts.map(\.severity), [.critical])
        s.date = now.addingTimeInterval(10); s.alertCount = 40
        XCTAssertTrue(s.receive(alert(UUID(), .high, now)), "liste tronquée : peut encore être en attente")
        XCTAssertEqual(s.alertCount, 40)
    }
    func testPendingExpires() {
        var p = PendingCommands()
        p.add(.command(.refresh, date: .now.addingTimeInterval(-500)))
        XCTAssertTrue(p.resendable().isEmpty)
        p.expire()
        XCTAssertEqual(p.entries[0].operation.status, .failed)
    }
    /// Régression : un résultat arrivé après cinq minutes de silence était jeté.
    func testLateResultReplacesThePresumedFailure() throws {
        var p = PendingCommands()
        let t = Date(), m = WatchMessage.command(.refreshVulnerabilities, date: t)
        p.add(m)
        var o = CyberOperation(id: m.id, createdAt: t, module: .vulnerabilities, action: "x")
        try o.transition(to: .running, at: t)
        p.apply(o)
        p.expire(at: t.addingTimeInterval(400))
        XCTAssertEqual(p.entries[0].operation.status, .failed)
        try o.transition(to: .completed, result: "3 CVE", at: t.addingTimeInterval(500))
        p.apply(o)
        XCTAssertEqual(p.entries[0].operation.status, .completed); XCTAssertEqual(p.entries[0].operation.result, "3 CVE")
        p.expire(at: t.addingTimeInterval(5000))
        XCTAssertEqual(p.entries[0].operation.status, .completed)
    }
    /// Un instantané écrit par une version précédente reste lisible.
    func testOlderSnapshotIsStillReadable() throws {
        var s = DashboardSnapshot(); s.networkName = "Maison"; s.unknownDevices = 2; s.networkDate = .now
        var j = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        for k in ["networkName", "unknownDevices", "networkDate"] { XCTAssertNotNil(j.removeValue(forKey: k)) }
        XCTAssertNil(try JSONDecoder().decode(DashboardSnapshot.self, from: JSONSerialization.data(withJSONObject: j)).networkName)
    }
}
