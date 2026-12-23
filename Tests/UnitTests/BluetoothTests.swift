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
    func testTrackersAndFlipperAreFlaggedAsSuppositions() {
        var t = BLETracker()
        func add(_ services: [String] = [], _ data: Data? = nil) -> TrackedPeripheral {
            let id = UUID()
            t.ingest(.init(id: id, name: nil, rssi: -50, serviceUUIDs: services, manufacturerData: data, date: .now))
            return t.peripherals[id]!
        }
        XCTAssertEqual(add(["FD5A"]).category, .tracker)
        XCTAssertEqual(add([], Data([0x4C, 0, 0x12, 0x19, 0x10])).category, .tracker)
        XCTAssertEqual(add([], Data([0x4C, 0, 0x12, 0x02, 0x00])).category, .unknown, "appareil Apple près de son propriétaire")
        XCTAssertEqual(add(["3082"]).category, .hackingTool)
        let long = add(["00003081-0000-1000-8000-00805f9b34fb"])
        XCTAssertEqual(long.category, .hackingTool)
        XCTAssertTrue(long.notice?.contains("supposé") == true)
        XCTAssertNil(add(["180D"]).notice)
    }
    func testRecentWindow() {
        var t = BLETracker()
        let id = UUID(), now = Date()
        t.ingest(.init(id: id, name: nil, rssi: -50, date: now))
        XCTAssertTrue(t.peripherals[id]!.isRecent(at: now.addingTimeInterval(10)))
        XCTAssertFalse(t.peripherals[id]!.isRecent(at: now.addingTimeInterval(60)))
    }
    func testReportKeepsOnlyStandardNonIdentifyingValues() {
        var r = PeripheralReport()
        r.add(characteristic: "2A19", data: Data([87]))
        r.add(characteristic: "2A29", data: Data("Garmin\0".utf8))
        r.add(characteristic: "2A25", data: Data("SERIAL".utf8))
        r.add(characteristic: "2A24", data: Data([0xFF, 0xFE]))
        XCTAssertEqual(r.values.map(\.text), ["87 %", "Garmin"])
    }
}
