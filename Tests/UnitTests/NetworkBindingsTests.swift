import Foundation
import WiFiAnalyzer
import XCTest

final class NetworkBindingsTests: XCTestCase {
    private let home = UUID(), cafe = UUID()
    private let box = NetworkIdentity(point: AccessPoint(ssid: "Maison", bssid: "AA:BB:CC:00:00:01"))
    private func wifi(_ ssid: String, _ bssid: String) -> NetworkIdentity { .init(point: AccessPoint(ssid: ssid, bssid: bssid)) }
    private func v6(_ p: String...) -> NetworkIdentity { .init(prefixes: Set(p)) }

    /// Régression : même adresse 192.168.1.0/24, autre réseau. L'analyse partait toute seule.
    func testSameSubnetOnAnotherNetworkIsNeverAutomatic() {
        var b = NetworkBindings()
        b.bind(box, to: home)
        XCTAssertEqual(b.automatic(wifi("Maison", "aa:bb:cc:00:00:01"), among: [cafe, home]), home)
        XCTAssertNil(b.automatic(wifi("Café", "11:22:33:44:55:66"), among: [home]))
        XCTAssertNil(b.automatic(wifi("Maison", "11:22:33:44:55:66"), among: [home]), "un SSID se copie")
        XCTAssertNil(b.automatic(.init(), among: [home]), "sans identité, jamais")
        XCTAssertNil(b.automatic(box, among: []), "périmètre retiré ou expiré")
    }
    /// Compte Apple gratuit : ni SSID ni BSSID, seul le préfixe IPv6 distingue les réseaux.
    func testPrefixIdentifiesNetworkWithoutWiFiName() {
        var b = NetworkBindings()
        b.bind(v6("2a01:e0a:1:1::/64", "fd12:3456:789a:1::/64"), to: home)
        XCTAssertEqual(b.automatic(v6("fd12:3456:789a:1::/64", "2a01:e0a:5:5::/64"), among: [home]), home, "un seul préfixe commun suffit")
        XCTAssertNil(b.automatic(v6("2a01:cb00:9:9::/64"), among: [home]))
        XCTAssertNil(b.automatic(.init(), among: [home]), "IPv6 absent")
        XCTAssertFalse(b.allows(home, on: v6("2a01:cb00:9:9::/64")))
        XCTAssertTrue(b.allows(home, on: .init()), "à la main, sans moyen de comparer")
    }
    func testManualScanIsRefusedOnAnotherNetwork() {
        var b = NetworkBindings()
        XCTAssertTrue(b.allows(home, on: wifi("Café", "1")), "déclaré à la main, sans réseau lié")
        b.bind(box, to: home)
        XCTAssertFalse(b.allows(home, on: wifi("Café", "1")))
        XCTAssertTrue(b.allows(home, on: wifi("Maison", "2")))
        XCTAssertNil(b.declared(wifi("Café", "1"), among: [home]))
        XCTAssertEqual(b.declared(wifi("Maison", "2"), among: [home]), home)
    }
    func testBindingsSurviveEncodingAndOlderVersions() throws {
        var b = NetworkBindings()
        b.bind(box, to: home)
        // Réglages de la version précédente : aucun champ « prefixes ».
        let old = try JSONEncoder().encode(b)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("prefixes"))
        XCTAssertEqual(try JSONDecoder().decode(NetworkBindings.self, from: old), b)
        b.bind(v6("2a01:e0a:1:1::/64"), to: home)
        XCTAssertEqual(try JSONDecoder().decode(NetworkBindings.self, from: JSONEncoder().encode(b)), b)
    }
    func testOnlyDistinctivePrefixesAreKept() {
        func p(_ head: [UInt8]) -> String? { IPv6Prefix.identifying(head + Array(repeating: 1, count: 16 - head.count)) }
        XCTAssertEqual(p([0x2A, 0x01, 0x0E, 0x0A, 0, 1, 0, 2]), "2a01:e0a:1:2::/64")
        XCTAssertEqual(p([0xFD, 0x12, 0x34, 0x56, 0x78, 0x9A, 0, 1]), "fd12:3456:789a:1::/64")
        XCTAssertNil(p([0xFE, 0x80, 0, 0, 0, 0, 0, 0]), "lien-local")
        XCTAssertNil(p([0xFD, 0, 0, 0, 0, 0, 0, 1]), "ULA sans partie aléatoire")
        XCTAssertNil(p([0x20, 0x01, 0, 0, 0, 0, 0, 0]), "Teredo")
        XCTAssertNil(p([0x20, 0x02, 1, 1, 1, 1, 0, 0]), "6to4")
        XCTAssertNil(IPv6Prefix.identifying([0x2A]))
    }
}
