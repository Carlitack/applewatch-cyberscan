@testable import BluetoothAnalyzer
import XCTest

final class BluetoothTests: XCTestCase {
    func testTrackerSmoothsAndMerges() {
        var t = BLETracker(historyLimit: 3)
        let id = UUID()
        XCTAssertTrue(t.ingest(.init(id: id, name: nil, rssi: -50, serviceUUIDs: ["180D"], manufacturerData: Data([0x4C, 0x00, 1]), date: .now)))
        for _ in 0..<5 { XCTAssertFalse(t.ingest(.init(id: id, name: "Ceinture", rssi: -90, date: .now))) }
        let p = t.peripherals[id]!
        XCTAssertEqual(p.name, "Ceinture")
        XCTAssertEqual(p.company, "Apple")
        XCTAssertEqual(p.category, .wearable)
        XCTAssertEqual(p.history.count, 3)
        XCTAssertTrue((-90 ... -80).contains(p.smoothedRSSI))
    }
    func testInvalidRSSIIgnored() {
        var t = BLETracker()
        let id = UUID()
        XCTAssertFalse(t.ingest(.init(id: id, name: "x", rssi: 127, date: .now)))
        XCTAssertTrue(t.peripherals.isEmpty)
        t.ingest(.init(id: id, name: "x", rssi: 127, isConnected: true, date: .now))
        t.ingest(.init(id: id, name: "x", rssi: -60, date: .now))
        XCTAssertEqual(t.peripherals[id]?.smoothedRSSI, -60)
    }
    func testFilter() {
        var t = BLETracker()
        t.ingest(.init(id: UUID(), name: "Clavier", rssi: -40, serviceUUIDs: ["1812"], date: .now))
        t.ingest(.init(id: UUID(), name: "Capteur", rssi: -95, date: .now))
        XCTAssertEqual(t.filtered(text: "clav").map(\.displayName), ["Clavier"])
        XCTAssertEqual(t.filtered(category: .input).count, 1)
        XCTAssertEqual(t.filtered(minimumRSSI: -80).count, 1)
        XCTAssertEqual(t.filtered().first?.displayName, "Clavier")
    }
}
