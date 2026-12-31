@testable import Survey
import XCTest

final class TerrainTests: XCTestCase {
    /// Terrain de 6 × 5 m, penché de 4 cm par mètre vers x. `bump` : hauteur ajoutée à cet endroit.
    private func ground(_ bump: @escaping (Double, Double) -> Double = { _, _ in 0 }) -> Skin {
        var s = Skin()
        s.sheet(.zero, V3(6, 0, 0), V3(0, 0, 5), facing: V3(0, 1, 0), step: 0.04) { a, b in 0.5 - 0.04 * a * 6 + bump(a * 6, b * 5) }
        return s
    }
    /// Cône de 80 cm de haut et de 1,5 m de rayon : 1,885 m³.
    private func cone(_ x: Double, _ z: Double) -> Double { max(0, 0.8 * (1 - hypot(x - 3, z - 2.5) / 1.5)) }

    func testHeapOnASlopeGivesItsVolume() throws {
        let t = try XCTUnwrap(Terrain(ground(cone))), h = t.heap(.edge)
        XCTAssertEqual(h.above, .pi * 1.5 * 1.5 * 0.8 / 3, accuracy: 0.05); XCTAssertLessThan(h.below, 0.05); XCTAssertFalse(h.isHole); XCTAssertTrue(h.isSure)
        XCTAssertEqual(h.highest, 0.8, accuracy: 0.03); XCTAssertEqual(h.area, 30, accuracy: 0.8); XCTAssertEqual(t.filled, 0)
        // Un sol supposé plat se trompe sur un terrain penché, et le dit par sa marge.
        XCTAssertGreaterThan(t.heap(.level).margin, h.margin)
    }
    func testOnlyTheTouchedZoneCounts() throws {
        let ring = [V3(1.2, 0, 0.7), V3(4.8, 0, 0.7), V3(4.8, 0, 4.3), V3(1.2, 0, 4.3)], h = try XCTUnwrap(Terrain(ground(cone), outline: ring)).heap(.edge)
        XCTAssertEqual(h.area, 12.96, accuracy: 0.4); XCTAssertEqual(h.above, 1.885, accuracy: 0.06)
        XCTAssertNil(Terrain(ground(), outline: [V3(1, 0, 1), V3(1.05, 0, 1), V3(1, 0, 1.05)])); XCTAssertNil(Terrain(ground(), outline: [V3(40, 0, 40), V3(44, 0, 40), V3(44, 0, 44)])); XCTAssertNil(Terrain(Skin()))
    }
    func testHoleIsAHole() throws {
        let h = try XCTUnwrap(Terrain(ground { -self.cone($0, $1) })).heap(.edge)
        XCTAssertTrue(h.isHole); XCTAssertEqual(h.main, 1.885, accuracy: 0.05); XCTAssertEqual(h.deepest, 0.8, accuracy: 0.03)
    }
    func testFlatGroundHasNoVolumeWorthSaying() throws { XCTAssertFalse(try XCTUnwrap(Terrain(ground())).heap(.edge).isSure) }
    func testUnseenPartIsFilledAndCounted() throws {
        let s = ground(cone), holed = s.kept { let p = s.positions[$0]; return hypot(p.x - 3, p.z - 2.5) > 0.3 }, t = try XCTUnwrap(Terrain(holed)), h = t.heap(.edge)
        XCTAssertGreaterThan(t.filled, 0.005); XCTAssertEqual(h.above, 1.885, accuracy: 0.12); XCTAssertGreaterThan(h.margin, try XCTUnwrap(Terrain(s)).heap(.edge).margin)
    }
    func testCeilingIsNotTheGround() throws {
        var s = ground()
        s.sheet(V3(0, 2.4, 0), V3(6, 0, 0), V3(0, 0, 5), facing: V3(0, -1, 0))
        XCTAssertLessThan(try XCTUnwrap(Terrain(s)).highest, 0.6)
    }
    func testSlopeAndWhereWaterGoes() throws {
        let s = try XCTUnwrap(try XCTUnwrap(Terrain(ground())).slope)
        XCTAssertEqual(s.percent, 4, accuracy: 0.1); XCTAssertEqual(s.degrees, 2.29, accuracy: 0.06); XCTAssertGreaterThan(s.way.x, 0.99)
    }
    func testContoursFollowTheHeap() throws {
        var flat = Skin()
        flat.sheet(.zero, V3(6, 0, 0), V3(0, 0, 5), facing: V3(0, 1, 0), step: 0.04, grain: 0) { a, b in self.cone(a * 6, b * 5) }
        let t = try XCTUnwrap(Terrain(flat)), lines = t.contours(every: 0.2)
        XCTAssertEqual(lines.map(\.height).map { ($0 * 10).rounded() }, [2, 4, 6]); XCTAssertTrue(lines.allSatisfy(\.isClosed))
        for l in lines { let r = 1.5 * (1 - l.height / 0.8); for p in l.line { XCTAssertEqual(norm(p - V2(3, 2.5)), r, accuracy: 0.05) } }
        XCTAssertTrue(t.contours(every: 0).isEmpty); XCTAssertTrue(t.contours(every: 1e-6).isEmpty)
        let dxf = t.dxf(every: 0.2)
        XCTAssertEqual(dxf.components(separatedBy: "\nPOLYLINE\n").count - 1, 4); XCTAssertTrue(dxf.hasSuffix("0\nEOF\n")); XCTAssertFalse(dxf.contains("nan"))
        let rows = t.asc.split(separator: "\n")
        XCTAssertEqual(rows.count, 6 + t.rows); XCTAssertEqual(rows[6].split(separator: " ").count, t.columns); XCTAssertEqual(t.picture.count, t.columns * t.rows * 4)
    }
}
