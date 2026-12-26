@testable import CyberCore
import XCTest

final class CoreTests: XCTestCase {
    func testIPv4StrictParsing() {
        XCTAssertEqual(IPv4("192.168.1.10")?.description, "192.168.1.10")
        for bad in ["", "1.2.3", "1.2.3.4.5", "256.1.1.1", "01.2.3.4", "1.2.3.a", " 1.2.3.4", "1..2.3", "+1.2.3.4", "１.2.3.4"] {
            XCTAssertNil(IPv4(bad), bad)
        }
        XCTAssertTrue(IPv4("172.31.0.1")!.isPrivate)
        XCTAssertFalse(IPv4("172.32.0.1")!.isPrivate)
    }
    func testNetworkHosts() {
        let n = IPv4Network("192.168.1.77/24")!
        XCTAssertEqual(n.description, "192.168.1.0/24")
        XCTAssertEqual(n.hosts.count, 254)
        XCTAssertEqual(n.hosts.first, IPv4("192.168.1.1"))
        XCTAssertEqual(n.hosts.last, IPv4("192.168.1.254"))
        XCTAssertEqual(IPv4Network("10.0.0.4/31")!.hosts.count, 2)
        XCTAssertEqual(IPv4Network("255.255.255.255/32")!.hosts, [IPv4("255.255.255.255")!])
        XCTAssertTrue(IPv4Network("0.0.0.0/0")!.contains(IPv4("8.8.8.8")!))
        XCTAssertNil(IPv4Network("10.0.0.0/33"))
        for wide in ["0.0.0.0/0", "10.0.0.0/7", "8.0.0.0/8"] { XCTAssertThrowsError(try AuthorizedScope.Target(parsing: wide), "trop large pour être une autorisation") }
        for fine in ["10.0.0.0/8", "192.168.1.0/24", "203.0.113.0/24"] { XCTAssertNoThrow(try AuthorizedScope.Target(parsing: fine)) }
        XCTAssertNil(IPv4Network(address: IPv4("10.0.0.1")!, netmask: IPv4("255.0.255.0")!))
        XCTAssertEqual(IPv4Network(address: IPv4("10.1.2.3")!, netmask: IPv4("255.255.252.0")!)?.description, "10.1.0.0/22")
    }
    func testOperationTransitions() throws {
        var o = CyberOperation(module: .network, action: "scan")
        XCTAssertThrowsError(try o.transition(to: .completed))
        try o.transition(to: .running)
        try o.transition(to: .completed, result: "ok")
        XCTAssertThrowsError(try o.transition(to: .running))
        XCTAssertEqual(o.result, "ok")
    }
    @MainActor func testOperationCenterRunsOnceAndRecordsFailure() async {
        let c = OperationCenter()
        var runs = 0, seen: [OperationStatus] = []
        c.onChange = { seen.append($0.status) }
        let id = UUID()
        let a = await c.run(id: id, module: .osint, action: "x") { p in runs += 1; p(0.5); return "fait" }
        let b = await c.run(id: id, module: .osint, action: "x") { _ in runs += 1; return "encore" }
        XCTAssertEqual(runs, 1)
        XCTAssertEqual(a, b)
        XCTAssertEqual(seen, [.pending, .running, .completed])
        let f = await c.run(module: .osint, action: "y") { _ in throw CyberError.timeout("hôte") }
        XCTAssertEqual(f.status, .failed)
        XCTAssertEqual(f.result, "Délai dépassé : hôte.")
    }
    @MainActor func testStopAllCancels() async throws {
        let c = OperationCenter()
        let t = Task { await c.run(module: .network, action: "long") { _ in try await Task.sleep(for: .seconds(30)); return "" } }
        while c.running.first?.status != .running { await Task.yield() }
        XCTAssertEqual(c.stopAll(), 1)
        let o = await t.value
        XCTAssertEqual(o.status, .cancelled)
        XCTAssertTrue(c.running.isEmpty)
    }
    func testRateLimiterDelays() async throws {
        let l = RateLimiter(limit: 2, per: .milliseconds(200))
        let start = ContinuousClock.now
        for _ in 0..<3 { try await l.acquire() }
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(195))
    }
    func testCSVNeutralizesFormulas() {
        XCTAssertEqual(CSV.field("=1+1"), "'=1+1")
        XCTAssertEqual(CSV.field("a\"b,c"), "\"a\"\"b,c\"")
    }
    func testHostnames() {
        XCTAssertEqual(Hostname.normalize("Exemple.FR."), "exemple.fr")
        XCTAssertNil(Hostname.normalize("a b.fr"))
        XCTAssertNil(Hostname.normalize("-x.fr"))
        XCTAssertNil(Hostname.publicDomain("localhost"))
        XCTAssertNil(Hostname.publicDomain("1.2.3.4"))
    }
    /// Régression : « nas.local » était accepté comme site public, donc hors de toute liste blanche.
    func testLocalNamesAreNotPublicDomains() {
        for n in ["nas.local", "routeur.lan", "nas.home", "a.home.arpa", "srv.internal", "x.localhost", "demo.test", "a.onion"] { XCTAssertNil(Hostname.publicDomain(n), n) }
        for n in ["nas", "nas.local", "*.lan", "a.home.arpa"] { XCTAssertTrue(Hostname.isLocal(n), n) }
        for n in ["exemple.fr", "localhost.fr", "monlocal.net", "arpa.fr"] { XCTAssertFalse(Hostname.isLocal(n), n); XCTAssertEqual(Hostname.publicDomain(n), n) }
    }
    /// Régression : la mesure de latence sondait n'importe quelle adresse du réseau local.
    func testLatencyOnTheLocalNetworkNeedsTheScope() throws {
        let p = ScopePolicy(scopes: [try AuthorizedScope(label: "labo", target: .init(parsing: "10.0.0.0/24"), justification: "propriétaire"),
                                     try AuthorizedScope(label: "ancien", target: .init(parsing: "10.9.0.0/24"), justification: "propriétaire", expiresAt: .distantPast)])
        for h in ["1.1.1.1", "exemple.fr", "10.0.0.8", "192.168.1.1"] { XCTAssertNoThrow(try p.authorizeLatency(host: h, gateway: "192.168.1.1"), h) }
        for h in ["192.168.1.2", "nas.local", "routeur", "10.9.0.1", "a b"] { XCTAssertThrowsError(try p.authorizeLatency(host: h, gateway: "192.168.1.1"), h) }
        XCTAssertEqual(p.covering(try .init(parsing: "10.0.0.5")).map(\.label), ["labo"])
        XCTAssertTrue(p.covering(try .init(parsing: "10.9.0.5")).isEmpty, "expiré")
        XCTAssertFalse(try AuthorizedScope.Target(parsing: "8.8.8.8").isLocal)
        XCTAssertTrue(try AuthorizedScope.Target(parsing: "192.168.0.0/16").isLocal)
    }
}
