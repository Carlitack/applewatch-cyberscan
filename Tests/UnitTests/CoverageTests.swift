import XCTest
@testable import Survey

/// Le petit plan d'un scan en cours : où il manque un mur, et où c'est complet.
final class CoverageTests: XCTestCase {
    /// Rectangle en petits triangles, porté par `u` et `v`.
    private func sheet(_ o: F3, _ u: F3, _ v: F3) -> Skin {
        var s = Skin()
        let n = Int((length(u) / 0.05).rounded()), m = Int((length(v) / 0.05).rounded()), across = crossed(v, u), normal = across / length(across)
        for j in 0...m { for i in 0...n { s.positions.append(o + u * (Float(i) / Float(n)) + v * (Float(j) / Float(m))); s.normals.append(normal); s.colours.append(SIMD4(9, 9, 9, 200)) } }
        for j in 0..<m { for i in 0..<n { let a = UInt32(j * (n + 1) + i), b = a + UInt32(n + 1); s.triangles += [a, b, a + 1, a + 1, b, b + 1] } }
        return s
    }
    private let eye = V3(2, 1.5, 1.5)
    /// Pièce de 4 × 3 m. Chaque mur est un morceau à part, comme dans le vrai volume.
    private func room(walls: Set<Int>) -> Coverage {
        var c = Coverage()
        c.set(SIMD3(0, 0, 0), sheet(F3(0, 0, 0), F3(4, 0, 0), F3(0, 0, 3)))
        let up = F3(0, 2.4, 0), all = [(F3(0, 0, 0), F3(4, 0, 0)), (F3(4, 0, 0), F3(0, 0, 3)), (F3(0, 0, 3), F3(4, 0, 0)), (F3(0, 0, 0), F3(0, 0, 3))]
        for i in walls { c.set(SIMD3(Int32(i) + 1, 0, 0), sheet(all[i].0, all[i].1, up)) }
        return c
    }
    func testClosedRoomLacksNothing() throws {
        let m = try XCTUnwrap(room(walls: [0, 1, 2, 3]).map(eye: eye))
        XCTAssertEqual(m.missing, 0); XCTAssertEqual(m.closed, 1); XCTAssertFalse(m.tiles.contains(.missing)); XCTAssertGreaterThan(m.tiles.count { $0 == .wall }, 100)
        // Le milieu de la pièce est du sol, au bon endroit.
        let p = (V2(2, 1.5) - m.origin) / CoverageMap.pitch
        XCTAssertEqual(m.tiles[Int(p.y) * m.columns + Int(p.x)], .floor)
    }
    func testUnseenWallIsShownThenCloses() throws {
        var c = room(walls: [0, 2, 3])
        let m = try XCTUnwrap(c.map(eye: eye))
        // Les coins, à 30 cm d'un mur déjà vu, comptent comme vus.
        XCTAssertEqual(m.missing, 2.4, accuracy: 0.21)
        for i in m.tiles.indices where m.tiles[i] == .missing { XCTAssertGreaterThan(m.origin.x + Double(i % m.columns) * CoverageMap.pitch, 3.6, "le rouge n'est pas du bon côté") }
        c.set(SIMD3(2, 0, 0), sheet(F3(4, 0, 0), F3(0, 0, 3), F3(0, 2.4, 0)))
        XCTAssertEqual(try XCTUnwrap(c.map(eye: eye)).missing, 0)
        // Un mur effacé du volume manque à nouveau.
        c.set(SIMD3(2, 0, 0), Skin())
        XCTAssertGreaterThan(try XCTUnwrap(c.map(eye: eye)).missing, 2)
    }
    func testWallBehindFurnitureStillCounts() throws {
        // Un lit de 2 × 1,5 m contre le mur du fond cache le sol, pas le mur.
        var c = Coverage()
        for (i, s) in [sheet(F3(0, 0, 0), F3(4, 0, 0), F3(0, 0, 1)), sheet(F3(0, 0, 1), F3(1, 0, 0), F3(0, 0, 2)), sheet(F3(3, 0, 1), F3(1, 0, 0), F3(0, 0, 2)), sheet(F3(1, 0.5, 1), F3(2, 0, 0), F3(0, 0, 2)), sheet(F3(1, 0, 1), F3(2, 0, 0), F3(0, 0.5, 0))].enumerated() { c.set(SIMD3(Int32(i), 1, 0), s) }
        let up = F3(0, 2.4, 0)
        c.set(SIMD3(1, 0, 0), sheet(F3(0, 0, 0), F3(4, 0, 0), up)); c.set(SIMD3(2, 0, 0), sheet(F3(4, 0, 0), F3(0, 0, 3), up)); c.set(SIMD3(4, 0, 0), sheet(F3(0, 0, 0), F3(0, 0, 3), up))
        // Au-dessus du lit seulement : le bas du mur n'a pas été vu.
        c.set(SIMD3(3, 0, 0), sheet(F3(0, 0.5, 3), F3(4, 0, 0), F3(0, 1.9, 0)))
        XCTAssertEqual(try XCTUnwrap(c.map(eye: eye)).missing, 0)
    }
    func testNoFloorNoMap() {
        XCTAssertNil(Coverage().map(eye: eye))
        var c = Coverage()
        c.set(SIMD3(0, 0, 0), sheet(F3(0, 0, 0), F3(4, 0, 0), F3(0, 2.4, 0)))
        XCTAssertNil(c.map(eye: eye))
    }
}
