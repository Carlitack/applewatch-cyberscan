import CyberCore
@testable import NetworkScanner
import WiFiAnalyzer
import XCTest

final class FakeProber: PortProbing, @unchecked Sendable {
    let table: [String: ProbeOutcome]
    private let lock = NSLock()
    private var _calls: [String] = [], current = 0, _peak = 0
    var calls: [String] { lock.withLock { _calls } }
    var peak: Int { lock.withLock { _peak } }
    init(_ t: [String: ProbeOutcome]) { table = t }
    func probe(host: String, port: UInt16, timeout: Duration) async -> ProbeOutcome {
        lock.withLock { _calls.append("\(host):\(port)"); current += 1; _peak = max(_peak, current) }
        await Task.yield()
        lock.withLock { current -= 1 }
        return table["\(host):\(port)"] ?? .noResponse
    }
}
struct FakeNames: NameResolving {
    func reverseName(of ip: IPv4) async -> String? { ip.description == "10.0.0.1" ? "routeur.local" : nil }
}
struct FakeBrowser: ServiceBrowsing {
    let services: [AnnouncedService]
    func browse(for d: Duration) async throws -> [AnnouncedService] { services }
}

final class NetworkTests: XCTestCase {
    let net = IPv4Network("10.0.0.0/28")!
    func policy() throws -> ScopePolicy { ScopePolicy(scopes: [try AuthorizedScope(label: "labo", target: .network(net), justification: "propriétaire")]) }

    func testScanMergesSourcesAndStaysInScope() async throws {
        let p = FakeProber(["10.0.0.1:80": .open(latencyMS: 2), "10.0.0.1:443": .refused(latencyMS: 1), "10.0.0.3:80": .refused(latencyMS: 5)])
        let b = FakeBrowser(services: [
            .init(name: "Salon", type: "_googlecast._tcp", ip: IPv4("10.0.0.9"), txt: ["md": "Chromecast"]),
            .init(name: "Ailleurs", type: "_http._tcp", ip: IPv4("10.9.9.9")),
        ])
        var o = ScanEngine.Options()
        o.maxConcurrent = 5
        let r = try await ScanEngine(prober: p, resolver: FakeNames(), browser: b, options: o).scan(net, ports: [80, 443, 80], policy: try policy())
        XCTAssertEqual(r.hosts.map(\.ip.description), ["10.0.0.1", "10.0.0.3", "10.0.0.9"])
        XCTAssertEqual(r.hosts[0].hostname, "routeur.local")
        XCTAssertEqual(r.hosts[0].openPorts.map(\.port), [80])
        XCTAssertEqual(r.hosts[0].latencyMS, 1)
        XCTAssertTrue(r.hosts[1].openPorts.isEmpty, "un port fermé révèle l'hôte sans être déclaré ouvert")
        XCTAssertEqual(r.hosts[2].declaredModel, "Chromecast")
        XCTAssertEqual(p.calls.count, 28)
        XCTAssertEqual(Set(p.calls).count, 28)
        XCTAssertLessThanOrEqual(p.peak, 5)
        let decoded = try JSONDecoder().decode(ScanReport.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(decoded.hosts, r.hosts)
        XCTAssertTrue(r.csv().contains("10.0.0.1,routeur.local,80"))
    }
    func testPermissionDeniedIsReported() async throws {
        let e = ScanEngine(prober: FakeProber(["10.0.0.1:80": .permissionDenied]), resolver: FakeNames(), browser: nil)
        do { _ = try await e.scan(net, ports: [80], policy: try policy()); XCTFail() }
        catch CyberError.permissionDenied {}
    }
    /// Régression : l'arrêt attendait la fin des résolutions de noms, jusqu'à 7,7 s.
    func testStopDoesNotWaitForNames() async throws {
        struct Slow: NameResolving {
            func reverseName(of ip: IPv4) async -> String? { try? await Task.sleep(for: .seconds(20)); return nil }
        }
        let hosts = Dictionary(uniqueKeysWithValues: net.hosts.map { ("\($0):80", ProbeOutcome.open(latencyMS: 1)) })
        let e = ScanEngine(prober: FakeProber(hosts), resolver: Slow(), browser: nil), p = try policy(), net = net
        let t = Task { try await e.scan(net, ports: [80], policy: p) }
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        t.cancel()
        do { _ = try await t.value; XCTFail() } catch is CancellationError {}
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
    }
    func testNameResolutionStopsWaitingWhenCancelled() async {
        // 192.0.2.0/24 est réservé à la documentation : aucune réponse à attendre.
        let t = Task { await SystemNameResolver(timeout: 30).reverseName(of: IPv4("192.0.2.1")!) }
        t.cancel()
        let start = ContinuousClock.now
        _ = await t.value
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
    }
    func testOnceKeepsTheFirstValue() async {
        let early = Once<Int>()
        XCTAssertTrue(early.resume(1)); XCTAssertFalse(early.resume(2))
        let v = await withCheckedContinuation { XCTAssertFalse(early.attach($0)) }
        XCTAssertEqual(v, 1)
        let late = Once<Int>()
        let w = await withCheckedContinuation { XCTAssertTrue(late.attach($0)); late.resume(3); late.resume(4) }
        XCTAssertEqual(w, 3)
    }
    /// Première analyse : iOS refuse tout tant que l'utilisateur n'a pas répondu à la demande « Réseau local ».
    func testScanWaitsForTheLocalNetworkPrompt() async throws {
        final class Prompt: PortProbing, @unchecked Sendable {
            private let lock = NSLock()
            private var refusals = 2
            func probe(host: String, port: UInt16, timeout: Duration) async -> ProbeOutcome {
                lock.withLock { if refusals > 0 { refusals -= 1; return .permissionDenied }; return .open(latencyMS: 1) }
            }
        }
        var o = ScanEngine.Options()
        o.permissionGrace = .seconds(10)
        let r = try await ScanEngine(prober: Prompt(), resolver: FakeNames(), browser: nil, options: o).scan(net, ports: [80], policy: try policy())
        XCTAssertFalse(r.hosts.isEmpty)
    }
    func testDiff() {
        func report(_ ports: [UInt16], _ h: [HostObservation]) -> ScanReport { .init(network: net, startedAt: .now, finishedAt: .now, ports: ports, hosts: h) }
        func host(_ ip: String, _ p: [UInt16]) -> HostObservation { .init(ip: IPv4(ip)!, openPorts: p.map { .init(port: $0, latencyMS: 1) }, lastSeen: .now) }
        let d = ScanDiff(from: report([22, 80], [host("10.0.0.1", [22]), host("10.0.0.2", [])]),
                         to: report([22, 80, 443], [host("10.0.0.1", [80, 443]), host("10.0.0.5", [])]))
        XCTAssertEqual(d.appeared, [IPv4("10.0.0.5")!])
        XCTAssertEqual(d.silent, [IPv4("10.0.0.2")!])
        XCTAssertEqual(d.portChanges.first?.opened, [80], "443 n'était pas testé auparavant : pas un changement")
        XCTAssertEqual(d.portChanges.first?.closed, [22])
    }
    /// Régression : une découverte rapide effaçait le Telnet trouvé par une analyse étendue, et le score remontait.
    func testQuickScanKeepsWhatItDidNotTest() {
        let t0 = Date(timeIntervalSince1970: 0), t1 = Date(timeIntervalSince1970: 100)
        func host(_ ports: [UInt16], _ d: Date, _ name: String? = nil) -> HostObservation {
            .init(ip: IPv4("10.0.0.1")!, hostname: name, openPorts: ports.map { .init(port: $0, latencyMS: 1) }, lastSeen: d)
        }
        let full = host([22, 23, 80], t0).completed(by: nil, tested: Set(PortProfile.extended.ports))
        XCTAssertEqual(full.cleartextCheckedAt, t0)
        let quick = host([443], t1).completed(by: full, tested: [80, 443])
        XCTAssertEqual(quick.openPorts.map(\.port), [22, 23, 443], "80 testé et fermé, le reste conservé")
        XCTAssertEqual(quick.cleartextCheckedAt, t0)
        XCTAssertNil(host([443], t1).completed(by: nil, tested: [443]).cleartextCheckedAt)
        XCTAssertEqual(host([443], t1, "imprimante").completed(by: host([23], t0, "nas"), tested: [443]).openPorts.map(\.port), [443], "adresse reprise par une autre machine")
        for p in [PortProfile.common, .extended] { XCTAssertTrue(Set(p.ports).isSuperset(of: WellKnownPorts.cleartext), p.title) }
    }
    /// Les observations enregistrées par les versions précédentes restent lisibles.
    func testObservationWithoutCleartextDateIsReadable() throws {
        let old = #"{"ip":\#(String(decoding: try JSONEncoder().encode(IPv4("10.0.0.1")!), as: UTF8.self)),"services":[],"openPorts":[],"lastSeen":0}"#
        XCTAssertNil(try JSONDecoder().decode(HostObservation.self, from: Data(old.utf8)).cleartextCheckedAt)
    }
    func testLatencyStats() {
        XCTAssertNil(LatencyStats(samples: [nil, nil]))
        let s = LatencyStats(samples: [10, nil, 20, 12])!
        XCTAssertEqual(s.averageMS, 14)
        XCTAssertEqual(s.jitterMS, 9)
        XCTAssertEqual(s.lossPercent, 25)
    }
    func testLatencyMeterFallsBackToAnsweringPort() async throws {
        let p = FakeProber(["10.0.0.1:80": .refused(latencyMS: 3)])
        let policy = ScopePolicy(scopes: [try AuthorizedScope(label: "labo", target: .init(parsing: "10.0.0.0/30"), justification: "propriétaire")])
        let s = try await LatencyMeter(prober: p).measure(host: "10.0.0.1", policy: policy, count: 3, interval: .zero)
        XCTAssertEqual(s?.received, 3)
        let none = try await LatencyMeter(prober: p).measure(host: "10.0.0.2", policy: policy, count: 3, interval: .zero)
        XCTAssertNil(none)
    }
    func testConnectionChanges() {
        let a = ConnectionSnapshot(date: .now, interface: .wifi, ssid: "Maison", gateway: "10.0.0.1", dnsServers: ["1.1.1.1", "8.8.8.8"])
        var b = a
        b.dnsServers.reverse()
        XCTAssertTrue(b.changes(since: a).isEmpty)
        b.ssid = "Café"
        XCTAssertEqual(b.changes(since: a), ["SSID : Maison → Café"])
    }
}
