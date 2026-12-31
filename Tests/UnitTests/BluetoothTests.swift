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
    /// Mesures d'un DISTO telles que des particuliers les ont relevées : quatre octets, le plus petit d'abord.
    func testLaserReading() {
        func bytes(_ v: Float) -> Data { withUnsafeBytes(of: v.bitPattern.littleEndian) { Data($0) } }
        XCTAssertEqual(LaserReading.metres(bytes(2.345)), 2.345); XCTAssertEqual(LaserReading.metres(bytes(12.0387) + Data([1, 2])), 12.0387)
        // Une tranche de données ne commence pas toujours à zéro.
        XCTAssertEqual(LaserReading.metres((Data([9, 9]) + bytes(3.5)).dropFirst(2)), 3.5)
        for bad in [bytes(0), bytes(-1), bytes(.nan), bytes(.infinity), bytes(1e9), Data([1, 2, 3]), Data()] { XCTAssertNil(LaserReading.metres(bad)) }
        XCTAssertTrue(LaserReading.isMeter(name: "DISTO 123456", services: [])); XCTAssertTrue(LaserReading.isMeter(name: nil, services: [LaserReading.service.lowercased()]))
        XCTAssertFalse(LaserReading.isMeter(name: "Mon DISTO", services: [])); XCTAssertFalse(LaserReading.isMeter(name: nil, services: ["180D"]))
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
    private func seen(_ services: [String] = [], _ data: [UInt8]? = nil, name: String? = nil, nicknames: [UUID: String] = [:], id: UUID = UUID()) -> TrackedPeripheral {
        var t = BLETracker(nicknames: nicknames)
        t.ingest(.init(id: id, name: name, rssi: -50, serviceUUIDs: services, manufacturerData: data.map { Data($0) }, date: .now))
        return t.peripherals[id]!
    }
    func testNamelessDevicesAreDescribed() {
        XCTAssertEqual(seen([], [0x4C, 0, 0x07, 0x19, 0x01, 0x0E, 0x20]).displayName, "AirPods ou Beats")
        XCTAssertEqual(seen([], [0x4C, 0, 0x0C, 0x02, 1, 2, 0x10, 0x01, 3]).displayName, "iPhone, iPad, Mac ou Watch")
        XCTAssertEqual(seen([], [0x06, 0, 0x01, 0x2F, 0x20]).displayName, "PC portable Windows")
        XCTAssertEqual(seen([], [0x06, 0]).displayName, "Appareil Microsoft")
        XCTAssertEqual(seen(["180D"], [0x87, 0]).displayName, "Capteur cardiaque Garmin")
        XCTAssertEqual(seen(["FD5A"]).displayName, "Samsung SmartTag")
        XCTAssertEqual(seen([], [0x31, 0x01, 9]).company, BLERegistry.companies[0x0131])
        XCTAssertTrue(seen(["FE9F"]).displayName.contains("Google"), "marque déduite d'un service réservé")
        XCTAssertFalse(seen().isIdentified)
        XCTAssertTrue(seen(["FD5A"]).isNameGuessed)
        let id = UUID()
        XCTAssertEqual(seen([], nil, name: "TV", nicknames: [id: "Télé du salon"], id: id).displayName, "Télé du salon")
        XCTAssertFalse(seen([], nil, name: "TV").isNameGuessed)
    }
    func testRegistryIsComplete() {
        XCTAssertGreaterThan(BLERegistry.companies.count, 4000)
        XCTAssertGreaterThan(BLERegistry.members.count, 500)
        XCTAssertTrue(BLERegistry.companies[0x004C]?.hasPrefix("Apple") == true)
    }
    func testTruncatedAppleDataIsHarmless() {
        for n in 0..<8 { _ = seen([], Array([0x4C, 0, 0x07, 0xFF, 1, 2, 3, 4].prefix(n))) }
        XCTAssertEqual(BLEIdentity.appleMessageTypes([0x4C, 0, 0x10, 0xFF, 1]), [0x10])
    }
    func testSampleCarriesNothingPersonal() throws {
        let id = UUID()
        let p = seen(["6E400001-B5A3-F393-E0A9-E50E24DCCA9E", "180F"], [0x4C, 0, 0x10, 0x05, 1, 2, 0xAA, 0xBB, 0xCC], name: "iPhone de Camille", id: id)
        let json = String(decoding: try JSONEncoder().encode(RadarSample(p)), as: UTF8.self)
        for secret in ["Camille", id.uuidString, "6E400001", "AABBCC"] { XCTAssertFalse(json.contains(secret), secret) }
        XCTAssertTrue(json.contains("4C0010050102"))
    }
    func testPersistentTracker() {
        let id = UUID(), now = Date()
        func notice(after s: TimeInterval, name: String? = nil, earlier: [UUID: Date] = [:]) -> TrackedPeripheral {
            var t = BLETracker(nicknames: name.map { [id: $0] } ?? [:], firstSeen: earlier)
            for d in [now, now.addingTimeInterval(s)] { t.ingest(.init(id: id, name: nil, rssi: -50, serviceUUIDs: ["FD5A"], manufacturerData: nil, date: d)) }
            return t.peripherals[id]!
        }
        XCTAssertFalse(notice(after: 60).isPersistent)
        XCTAssertTrue(notice(after: 900).notice?.contains("15 min") == true)
        XCTAssertTrue(notice(after: 60, earlier: [id: now.addingTimeInterval(-1200)]).isPersistent, "écoute précédente")
        XCTAssertNil(notice(after: 900, name: "Mes clés").notice)
    }
}
