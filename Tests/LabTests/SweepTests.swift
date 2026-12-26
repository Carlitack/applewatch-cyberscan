import BluetoothAnalyzer
import Foundation
import LabCore
import LabLink
import Testing
import WatchBridge

@Suite struct SweepTests {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    @Test func theRadarBecomesAFile() throws {
        var radar = BLETracker(nicknames: [UUID(uuidString: "00000000-0000-0000-0000-000000000002")!: "Ma balise"])
        radar.ingest(.init(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Flipper Lab", rssi: -70,
                           serviceUUIDs: ["00003082-0000-1000-8000-00805F9B34FB"], date: now))
        radar.ingest(.init(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: nil, rssi: -40, manufacturerData: Data([0x4C, 0, 0x12, 0x19]), date: now + 5))
        let sweep = BluetoothSweep(of: Array(radar.peripherals.values), recorder: "iPhone")
        #expect(sweep.devices.map(\.signal) == [-40, -70])
        #expect(sweep.devices[0].nickname == "Ma balise" && sweep.devices[0].category == "tracker" && sweep.devices[0].brand == "Apple")
        #expect(sweep.devices[1].name == "Flipper Lab" && sweep.devices[1].services == ["3082"] && sweep.devices[1].category == "hackingTool")
        #expect(sweep.startedAt == now && sweep.endedAt == now + 5)
        #expect(sweep.fileName == "ble-2026-12-23T042640Z.json")
        let file = try #require(JSONSerialization.jsonObject(with: sweep.file()) as? [String: Any])
        #expect(file["format"] as? String == "cwx.ble-sweep/1" && (file["devices"] as? [Any])?.count == 2)
        // Nothing in it follows a device from one listening to another.
        #expect(!String(decoding: try sweep.file(), as: UTF8.self).contains("00000000-0000"))
    }

    @Test func aCrowdIsCut() {
        let one = BluetoothSweep.Device(name: "x", guess: nil, category: "unknown", brand: nil, services: [], signal: -50, firstSeenAt: now, lastSeenAt: now)
        let sweep = BluetoothSweep(devices: Array(repeating: one, count: 501), recorder: "iPhone")
        #expect(sweep.devices.count == 500 && sweep.limitations.count == 4)
    }

    /// The lab has no link of its own: its messages travel in those of the app.
    @Test func theLabTravelsInTheLinkOfTheApp() throws {
        let order = WristMessage.request(WristRequest(at: now, action: .emergencyStop))
        #expect(try WatchMessage(decoding: order.wrapped().encoded()).lab() == order)
        #expect(try WatchMessage.command(.refresh).lab() == nil)
        #expect(throws: (any Error).self) { try WatchMessage(module: .securityCenter, payload: .failure("non")).lab() }
    }
}
