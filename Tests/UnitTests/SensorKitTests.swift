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
        XCTAssertEqual(b.x, 10, accuracy: 0.001)   // borné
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
}
