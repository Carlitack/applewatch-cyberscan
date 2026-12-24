import BluetoothAnalyzer
import CyberCore
import Foundation
import XCTest

final class SweepTests: XCTestCase {
    func testRanking() {
        var t = BLETracker(historyLimit: 5)
        let ids = (0..<6).map { _ in UUID() }, now = Date()
        t.ingest(.init(id: ids[0], name: "IPC-Cam 12", rssi: -80, date: now))
        t.ingest(.init(id: ids[1], name: nil, rssi: -45, date: now))
        t.ingest(.init(id: ids[2], name: nil, rssi: -90, date: now))
        t.ingest(.init(id: ids[3], name: "iPhone de Camille", rssi: -40, date: now))
        t.ingest(.init(id: ids[4], name: nil, rssi: -70, serviceUUIDs: ["FEED"], date: now))
        t.ingest(.init(id: ids[5], name: nil, rssi: -30, date: now))
        let r = SweepItem.assess(t.filtered(), known: [ids[5]])
        XCTAssertEqual(r.map(\.id), [ids[4], ids[1], ids[0]])
        XCTAssertEqual(r.first?.severity, .high)
    }
}
