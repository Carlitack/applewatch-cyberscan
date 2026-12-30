import Atlas
import CyberCore
import SensorKit
import XCTest

/// Vérifie que Wikipédia répond toujours au format attendu. CW_LIVE=1 pour l'activer.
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
}
