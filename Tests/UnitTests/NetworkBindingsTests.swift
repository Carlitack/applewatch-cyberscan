import Foundation
import WiFiAnalyzer
import XCTest

final class NetworkBindingsTests: XCTestCase {
    private let home = UUID(), cafe = UUID()
    private let box = AccessPoint(ssid: "Maison", bssid: "AA:BB:CC:00:00:01")

    /// Régression : même adresse 192.168.1.0/24, autre réseau. L'analyse partait toute seule.
    func testSameSubnetOnAnotherNetworkIsNeverAutomatic() {
        var b = NetworkBindings()
        b.bind(box, to: home)
        XCTAssertEqual(b.automatic(AccessPoint(ssid: "Maison", bssid: "aa:bb:cc:00:00:01"), among: [cafe, home]), home)
        XCTAssertNil(b.automatic(AccessPoint(ssid: "Café", bssid: "11:22:33:44:55:66"), among: [home]))
        XCTAssertNil(b.automatic(AccessPoint(ssid: "Maison", bssid: "11:22:33:44:55:66"), among: [home]), "un SSID se copie")
        XCTAssertNil(b.automatic(nil, among: [home]), "sans identité, jamais")
        XCTAssertNil(b.automatic(box, among: []), "périmètre retiré ou expiré")
    }
    func testManualScanIsRefusedOnAnotherNetwork() {
        var b = NetworkBindings()
        XCTAssertTrue(b.allows(home, ssid: "Café"), "déclaré à la main, sans point d'accès")
        b.bind(box, to: home)
        XCTAssertFalse(b.allows(home, ssid: "Café"))
        XCTAssertTrue(b.allows(home, ssid: "Maison"))
        XCTAssertNil(b.declared(ssid: "Café", among: [home]))
    }
    func testBindingsSurviveEncoding() throws {
        var b = NetworkBindings()
        b.bind(box, to: home)
        XCTAssertEqual(try JSONDecoder().decode(NetworkBindings.self, from: JSONEncoder().encode(b)), b)
    }
}
