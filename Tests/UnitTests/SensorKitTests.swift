import Foundation
@testable import SensorKit
import XCTest

final class SensorKitTests: XCTestCase {
    func testLevelFlatAndTilted() {
        // Posé à plat, écran vers le haut : gravité ~ (0,0,-1).
        let flat = LevelMath.angles(gx: 0, gy: 0, gz: -1)
        XCTAssertEqual(flat.pitch, 0, accuracy: 0.5)
        XCTAssertEqual(flat.roll, 0, accuracy: 0.5)
        XCTAssertEqual(flat.tilt, 0, accuracy: 0.5)
        XCTAssertTrue(LevelMath.isLevel(pitch: flat.pitch, roll: flat.roll))
        // Incliné de 45° sur le côté.
        let tilted = LevelMath.angles(gx: sin(.pi / 4), gy: 0, gz: -cos(.pi / 4))
        XCTAssertEqual(tilted.roll, 45, accuracy: 1)
        XCTAssertFalse(LevelMath.isLevel(pitch: tilted.pitch, roll: tilted.roll))
        let b = LevelMath.bubble(gx: 2, gy: -0.5, radius: 10)
        XCTAssertEqual(b.x, -10, accuracy: 0.001, "bord droit baissé : la bulle part à gauche, bornée")
        XCTAssertEqual(b.y, -5, accuracy: 0.001)
    }
    func testMagnetLevels() {
        XCTAssertEqual(MagnetMath.magnitude(x: 3, y: 4, z: 0), 5, accuracy: 0.001)
        XCTAssertEqual(MagnetMath.level(magnitude: 50, baseline: 48), .calm)
        XCTAssertEqual(MagnetMath.level(magnitude: 90, baseline: 48), .near)
        XCTAssertEqual(MagnetMath.level(magnitude: 200, baseline: 48), .strong)
        XCTAssertEqual(MagnetMath.level(magnitude: 400, baseline: 48), .veryStrong)
        XCTAssertGreaterThan(MagnetMath.intensity(magnitude: 200, baseline: 48), MagnetMath.intensity(magnitude: 60, baseline: 48))
        XCTAssertEqual(MagnetMath.intensity(magnitude: 1000, baseline: 48), 1, accuracy: 0.001) // borné à 1
        // Régression : un aimant qui réduit le champ passait pour « normal ».
        XCTAssertEqual(MagnetMath.level(magnitude: 10, baseline: 48), .near)
        XCTAssertGreaterThan(MagnetMath.intensity(magnitude: 10, baseline: 48), 0.1)
    }
    func testEMATracksValue() {
        var e = EMA(factor: 0.5)
        XCTAssertEqual(e.update(10), 10)      // premier échantillon
        XCTAssertEqual(e.update(20), 15)      // 10 + 0.5*(20-10)
    }
    func testBarometerTrend() {
        let t0 = Date()
        func s(_ mins: Double, _ hpa: Double) -> Barometer.Sample { .init(date: t0.addingTimeInterval(mins * 60), hPa: hpa) }
        // Chute de 3 hPa en 1 h → orage.
        let storm = [s(0, 1013), s(30, 1011.5), s(60, 1010)]
        XCTAssertEqual(Barometer.trend(storm), .storm)
        let steady = [s(0, 1013), s(60, 1013.1)]
        XCTAssertEqual(Barometer.trend(steady), .steady)
        let rising = [s(0, 1010), s(60, 1012)]
        XCTAssertEqual(Barometer.trend(rising), .rising)
        XCTAssertNil(Barometer.trend([s(0, 1013)]))     // pas assez d'échantillons
        XCTAssertEqual(Barometer.altitude(hPa: 1013.25), 0, accuracy: 1)
        XCTAssertEqual(Barometer.altitude(hPa: 898.7), 1000, accuracy: 30)   // ~1000 m
    }
    func testSoundMeter() {
        XCTAssertEqual(SoundMeter.dBFS(amplitude: 1), 0, accuracy: 0.001)
        XCTAssertEqual(SoundMeter.dBFS(amplitude: 0.1), -20, accuracy: 0.001)
        XCTAssertEqual(SoundMeter.dBFS(amplitude: 0), -120, accuracy: 0.001)
        XCTAssertEqual(SoundMeter.scale(spl: 40), .quiet)
        XCTAssertEqual(SoundMeter.scale(spl: 90), .harmful)
    }
    func testTrendNeedsHalfAnHour() {
        let t = Date()
        // Deux secondes de bruit ne doivent jamais annoncer un orage.
        XCTAssertNil(Barometer.trend([.init(date: t, hPa: 1013), .init(date: t.addingTimeInterval(2), hPa: 1012.9)]))
    }
    func testYesterdaysTrendIsNotShown() {
        let t = Date(), s: [Barometer.Sample] = [.init(date: t, hPa: 1013), .init(date: t.addingTimeInterval(3600), hPa: 1009)]
        XCTAssertEqual(Barometer.trend(s, at: t.addingTimeInterval(3700)), .storm)
        XCTAssertNil(Barometer.trend(s, at: t.addingTimeInterval(86400)))
    }
    func testBarometerHistory() {
        let t = Date()
        var s = Barometer.record(.init(date: t, hPa: 1000), in: [])
        s = Barometer.record(.init(date: t.addingTimeInterval(10), hPa: 1001), in: s)
        XCTAssertEqual(s.count, 1)
        s = Barometer.record(.init(date: t.addingTimeInterval(60), hPa: 1002), in: s)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(Barometer.record(.init(date: t.addingTimeInterval(5 * 3600), hPa: 1003), in: s).count, 1)
    }
    func testSoundAverageIsEnergetic() {
        var s = SoundStats()
        XCTAssertNil(s.average)
        s.add(40); s.add(80)
        XCTAssertEqual(s.average ?? 0, 77, accuracy: 0.1)
        XCTAssertEqual(s.peak, 80)
    }
    func testGeo() {
        let paris = GeoPoint(latitude: 48.8566, longitude: 2.3522), lyon = GeoPoint(latitude: 45.7640, longitude: 4.8357)
        XCTAssertEqual(paris.distance(to: lyon), 391_500, accuracy: 1500)
        XCTAssertEqual(paris.bearing(to: lyon), 150, accuracy: 2)
        XCTAssertEqual(paris.bearing(to: GeoPoint(latitude: 48.8566, longitude: 2.34)), 270, accuracy: 0.1)
        XCTAssertEqual(paris.distance(to: paris), 0)
        XCTAssertEqual([0, 44, 135, 200, 359, -45].map(GeoPoint.cardinal), ["N", "NE", "SE", "S", "N", "NO"])
    }
    func testHeartStatsIgnoreImpossibleAndRepeatedValues() {
        var h = HeartStats()
        let t = Date(timeIntervalSince1970: 1000)
        XCTAssertNil(h.average); XCTAssertFalse(h.isLive(at: t))
        h.add(60, at: t); h.add(80, at: t + 5); h.add(80, at: t + 5); h.add(0, at: t + 6); h.add(400, at: t + 7)
        XCTAssertEqual(h.samples.count, 2)
        XCTAssertEqual([h.minimum, h.average, h.maximum], [60, 70, 80])
        XCTAssertTrue(h.isLive(at: t + 20)); XCTAssertFalse(h.isLive(at: t + 60), "un relevé ancien n'est plus en direct")
        for i in 0..<400 { h.add(90, at: t + 10 + Double(i)) }
        XCTAssertEqual(h.samples.count, 300); XCTAssertEqual(h.minimum, 60, "le minimum couvre toute la mesure")
    }
}
