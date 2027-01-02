import Foundation
import SensorKit
import XCTest

final class InstrumentTests: XCTestCase {
    func testLevelReadsSlopeEdgeAndZero() throws {
        XCTAssertEqual(LevelMath.roll(gx: 0, gy: -1), 0, accuracy: 1e-9)
        XCTAssertEqual(LevelMath.roll(gx: sin(0.1), gy: -cos(0.1)), 0.1 * 180 / .pi, accuracy: 1e-9)
        XCTAssertEqual(LevelMath.offSquare(92), 2, accuracy: 1e-9); XCTAssertEqual(LevelMath.offSquare(-91), -1, accuracy: 1e-9); XCTAssertEqual(LevelMath.offSquare(179), -1, accuracy: 1e-9)
        XCTAssertEqual(LevelMath.elevation(gz: 0), 0); XCTAssertEqual(LevelMath.elevation(gz: -1), -90, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(LevelMath.percent(degrees: 45)), 100, accuracy: 1e-9); XCTAssertNil(LevelMath.percent(degrees: 90))
        XCTAssertEqual(LevelMath.angle([0, 0, -1], [0, sin(0.05), -cos(0.05)]), 0.05 * 180 / .pi, accuracy: 1e-6)
        XCTAssertEqual(LevelMath.angle([0, 0, 0], [0, 0, -1]), 0)
    }
    func testKnocksAreCountedOnceAndGiveARhythm() throws {
        // Un coup toutes les demi-secondes, qui rebondit en s'éteignant.
        func count(_ at: [Double], _ c: KnockCounter) -> (KnockCounter, Int) {
            var c = c, n = 0
            for i in 0..<600 {
                let t = Double(i) / 100, near = at.last { $0 <= t }.map { t - $0 } ?? 9
                if c.add(near < 0.1 ? 0.4 * exp(-near * 30) * abs(cos(near * 200)) + 0.005 : 0.005, at: t) { n += 1 }
            }
            return (c, n)
        }
        let (even, n) = count([1, 1.5, 2, 2.5, 3, 3.5], KnockCounter(threshold: 0.08))
        XCTAssertEqual(n, 6); XCTAssertEqual(even.knocks.count, 6); XCTAssertEqual(even.strongest, 0.405, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(even.rhythm), 120, accuracy: 2)
        XCTAssertNil(count([1, 1.3, 2.9, 3.2, 5], KnockCounter(threshold: 0.08)).0.rhythm, "des coups irréguliers n'ont pas de rythme")
        XCTAssertEqual(count([1, 2], KnockCounter(threshold: 1.2)).1, 0, "trop faibles pour une secousse")
    }
    /// Passe au-dessus de pièces posées aux instants donnés, chacune d'un écart de `high`.
    private func sweep(_ at: [Double], high: Double = 40, seconds: Double = 10) -> [Double] {
        var s = MetalScan(rate: 50), found: [Double] = []
        for i in 0..<Int(seconds * 50) {
            let t = Double(i) / 50
            var bumps = 0.0
            for a in at { let u = (t - a) / 0.25; bumps += high * exp(-u * u) }
            if let f = s.add(48 + 0.4 * sin(Double(i) * 1.7) + bumps) { found.append(f) }
        }
        return found
    }
    func testEachPieceOfMetalIsFoundOnce() {
        XCTAssertEqual(sweep([]).count, 0)
        XCTAssertEqual(sweep([4]).count, 1); XCTAssertEqual(sweep([4]).first ?? 0, 40, accuracy: 2)
        XCTAssertEqual(sweep([3, 5, 7]).count, 3)
        // Deux vis proches : l'écart ne retombe pas à zéro entre elles.
        XCTAssertEqual(sweep([4, 4.65]).count, 2)
    }
    func testMetalStrengthGrowsAndStaysBounded() {
        var s = MetalScan(rate: 50), before = 0.0
        for _ in 0..<60 { _ = s.add(50) }
        XCTAssertTrue(s.isReady); XCTAssertEqual(s.strength, 0)
        for d in [8.0, 30, 120, 5000] { _ = s.add(50 + d); XCTAssertGreaterThan(s.strength, before); before = s.strength }
        XCTAssertEqual(before, 1); XCTAssertLessThanOrEqual(s.trace.count, 400)
        // Un aimant laissé là ne devient pas la référence.
        for _ in 0..<2000 { _ = s.add(90) }
        XCTAssertEqual(s.offset, 40, accuracy: 0.5)
    }
    private func tone(_ f: Double, _ amplitude: Double = 1, rate: Double = 48000, count: Int = 4096) -> [Float] { (0..<count).map { Float(amplitude * sin(2 * .pi * f * Double($0) / rate)) } }
    func testSpectrumFindsTonesAndLevels() throws {
        XCTAssertEqual(Spectrum.power([1, 2, 3]), [])
        for f in [100.0, 440, 1000, 7777] {
            let p = Spectrum.power(tone(f))
            XCTAssertEqual(try XCTUnwrap(Spectrum.peak(p, rate: 48000)), f, accuracy: 1.5); XCTAssertEqual(p.reduce(0, +), 0.5, accuracy: 0.01)
        }
        let full = Spectrum.levels(Spectrum.power(tone(1000)), rate: 48000), tenth = Spectrum.levels(Spectrum.power(tone(1000, 0.1)), rate: 48000)
        XCTAssertEqual(full.total, 0, accuracy: 0.2); XCTAssertEqual(tenth.total, -20, accuracy: 0.2)
        XCTAssertEqual(full.bands.indices.max { full.bands[$0] < full.bands[$1] }, 5)
        // À force égale, un grave compte beaucoup moins qu'un médium.
        XCTAssertEqual(Spectrum.levels(Spectrum.power(tone(100)), rate: 48000).total, -19.1, accuracy: 0.6)
        XCTAssertEqual(Spectrum.weightA(1000), 0, accuracy: 0.05)
        XCTAssertNil(Spectrum.peak(Spectrum.power([Float](repeating: 0, count: 512)), rate: 100))
        // Un tambour de machine à laver à 1 200 tours par minute.
        XCTAssertEqual(try XCTUnwrap(Spectrum.peak(Spectrum.power(tone(20, 0.05, rate: 100, count: 512)), rate: 100, above: 1)), 20, accuracy: 0.1)
    }
    func testSightingReadsTheCameraHeading() {
        // iPhone debout, caméra au nord : son axe z regarde le sud.
        XCTAssertEqual(Sighting.heading(m21: 0, m22: 0, m31: -1, m32: 0, m33: 0), 0, accuracy: 1e-9)
        // Caméra à l'est : z regarde l'ouest, qui est +y.
        XCTAssertEqual(Sighting.heading(m21: 0, m22: 0, m31: 0, m32: 1, m33: 0), 90, accuracy: 1e-9)
        // À plat, le haut de l'iPhone vers l'ouest.
        XCTAssertEqual(Sighting.heading(m21: 0, m22: 1, m31: 0, m32: 0, m33: 1), 270, accuracy: 1e-9)
    }
    func testRecordOpensInAFrenchSpreadsheet() throws {
        let r = InstrumentRecord(tool: "Sonomètre", value: "62 dB", details: ["dit \"indicatif\""], columns: ["Temps (s)", "dB"], rows: [[0, 61.25], [0.2, .nan]])
        XCTAssertTrue(r.csv.hasPrefix("\u{FEFF}\"Sonomètre\";\"62 dB\"\r\n\"dit \"\"indicatif\"\"\"")); XCTAssertTrue(r.csv.contains("0,0;61,25\r\n0,2;\r\n"))
        XCTAssertEqual(try JSONDecoder().decode(InstrumentRecord.self, from: JSONEncoder().encode(InstrumentRecord(tool: "a", value: "b"))).value, "b")
    }
}
