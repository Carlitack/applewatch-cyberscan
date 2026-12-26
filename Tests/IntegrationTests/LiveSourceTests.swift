import Atlas
import CyberCore
import NetworkScanner
import OSINT
import SensorKit
import VulnerabilityMonitor
import XCTest

/// Vérifie que les sources publiques répondent toujours au format attendu. CW_LIVE=1 pour les activer.
final class LiveSourceTests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["CW_LIVE"] == "1" else { throw XCTSkip("CW_LIVE non défini") }
    }
    func testDiscoveries() async throws {
        let s = DiscoveryService(http: SecureHTTPClient())
        let r: [Discovery]
        do { r = try await s.around(GeoPoint(latitude: 48.857, longitude: 2.352), radius: 3000) }
        catch CyberError.http(status: 429, host: _) { throw XCTSkip("Wikipédia limite cette adresse partagée") }
        let louvre = try XCTUnwrap(r.first { $0.title == "Musée du Louvre" })
        XCTAssertEqual(louvre.kind, .museum)
        XCTAssertGreaterThan(r.count, 10)
        let text = try await s.summary(of: louvre.id)
        XCTAssertTrue(text?.contains("musée") == true)
    }
    func testDomain() async throws {
        #if canImport(Network)
        let tls: (any TLSInspecting)? = TLSInspector()
        #else
        let tls: (any TLSInspecting)? = nil
        #endif
        let r = try await OSINTInvestigator(http: SecureHTTPClient(), tls: tls).investigate("www.example.com")
        XCTAssertEqual(r.failures, [:])
        XCTAssertEqual(r.registration?.name, "example.com")
        XCTAssertTrue(r.records.contains { $0.type == .a })
        XCTAssertFalse(r.ipRegistrations.isEmpty)
        #if canImport(Network)
        XCTAssertEqual(r.tls?.trusted, true)
        #endif
    }
    func testVulnerabilitySources() async throws {
        let s = VulnerabilityService(http: SecureHTTPClient())
        let r = try await s.search("CVE-2021-44228")
        XCTAssertEqual(r.first?.severity, .critical)
        XCTAssertNotNil(r.first?.kevAdded)
        XCTAssertNotNil(r.first?.epss)
        let r2 = try await s.review(DeclaredSoftware(vendor: "openbsd", product: "openssh", version: "9.6p1"))
        XCTAssertEqual(r2.hits.first { $0.record.id == "CVE-2024-6387" }?.verdict, .versionListed)
        XCTAssertTrue(r2.coversEverything); XCTAssertFalse(r2.cleared.isEmpty)
    }
    func testInternetCheck() async {
        let r = await InternetChecker(http: SecureHTTPClient()).run(samples: 2)
        XCTAssertEqual(r.isDirect, true)
        XCTAssertTrue(r.resolves)
        XCTAssertNotNil(r.publicIP)
    }
    #if canImport(Security)
    func testSiteChecker() async throws {
        let ok = try await SiteChecker().check("https://www.apple.com/fr/")
        XCTAssertEqual(ok.verdict, .good, ok.summary)
        XCTAssertGreaterThan(ok.daysRemaining ?? 0, 0)
        XCTAssertNotNil(ok.latencyMS)
        let expired = try await SiteChecker().check("expired.badssl.com")
        XCTAssertEqual(expired.verdict, .bad)
        XCTAssertEqual(expired.tls?.trusted, false)
    }
    #endif
    func testProviderGoogle() async throws {
        let a = try await DNSClient(http: SecureHTTPClient(), provider: .google).query("example.com", .soa)
        XCTAssertEqual(a.records.first?.type, .soa)
    }
}

#if canImport(Network)
import Network

/// Connexions réelles sur l'interface de bouclage.
final class LoopbackProbeTests: XCTestCase {
    func testOpenRefusedAndTimeout() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        let ready = expectation(description: "ready")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .global())
        await fulfillment(of: [ready], timeout: 5)
        let port = listener.port!.rawValue
        guard case .open = await TCPProbe().probe(host: "127.0.0.1", port: port, timeout: .seconds(2)) else { return XCTFail() }
        listener.cancel()
        guard case .refused = await TCPProbe().probe(host: "127.0.0.1", port: 1, timeout: .seconds(2)) else { return XCTFail() }
        // 192.0.2.0/24 (TEST-NET-1) n'est jamais routé.
        let silent = await TCPProbe().probe(host: "192.0.2.1", port: 81, timeout: .milliseconds(300))
        XCTAssertEqual(silent, .noResponse)
    }
    func testSystemResolver() async {
        let name = await SystemNameResolver().reverseName(of: IPv4("127.0.0.1")!)
        XCTAssertEqual(name, "localhost")
    }
}
#endif
