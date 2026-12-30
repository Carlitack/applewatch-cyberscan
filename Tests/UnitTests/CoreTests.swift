import CyberCore
import Foundation
import WatchBridge
import XCTest

final class WatchBridgeTests: XCTestCase {
    private func place(_ name: String) -> PhoneSnapshot.PlaceItem { .init(id: UUID(), name: name, latitude: 48.85, longitude: 2.35, icon: "home", tint: "green") }

    func testMessagesSurviveTheTrip() throws {
        var s = PhoneSnapshot()
        s.date = Date(timeIntervalSince1970: 1_800_000_000)
        s.places = [place("Maison")]
        s.plans = [.init(id: UUID(), name: "Appartement", detail: "44,0 m²")]
        for p in [MessagePayload.action(.refresh), .action(.survey(.point)), .snapshot(s), .survey(.closed), .failure("x")] {
            let m = WatchMessage(p)
            XCTAssertEqual(try WatchMessage(decoding: m.encoded()), m)
        }
    }
    func testSnapshotStaysSmall() throws {
        var s = PhoneSnapshot()
        s.places = (0..<500).map { place(String(repeating: "très long nom ", count: 40) + "\($0)") }
        s.plans = (0..<500).map { .init(id: UUID(), name: String(repeating: "plan ", count: 80), detail: "\($0)") }
        s.destination = s.places[499]
        let t = s.trimmed()
        XCTAssertEqual(t.places.count, PhoneSnapshot.placeLimit)
        XCTAssertEqual(t.plans.count, PhoneSnapshot.planLimit)
        XCTAssertTrue(t.places.allSatisfy { $0.name.count <= 120 })
        // Le système refuse un contexte trop gros ; 65 Ko est la limite pratique.
        XCTAssertLessThan(try WatchMessage(.snapshot(t)).encoded().count, 60_000)
    }
    /// L'instantané gardé par la montre vient de la version précédente : ses points restent, le reste est ignoré.
    func testPreviousSnapshotKeepsItsPlaces() throws {
        let json = #"{"date":800000000,"score":72,"coverage":50,"deviceCount":4,"alertCount":1,"places":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Maison","latitude":48.85,"longitude":2.35,"icon":"home","tint":"green"}]}"#
        let s = try JSONDecoder().decode(PhoneSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(s.places.map(\.name), ["Maison"])
        XCTAssertTrue(s.plans.isEmpty)
    }
    func testOtherVersionIsRefusedInPlainWords() {
        XCTAssertThrowsError(try WatchMessage(decoding: Data(#"{"version":1,"id":"x"}"#.utf8))) { XCTAssertTrue($0.localizedDescription.contains("mettez les deux apps à jour")) }
        XCTAssertThrowsError(try WatchMessage(decoding: Data("bonjour".utf8)))
    }
}
