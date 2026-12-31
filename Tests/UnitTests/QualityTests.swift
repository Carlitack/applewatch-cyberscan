import XCTest
@testable import Survey

/// Contrôle du scan : ce que la surface dit de sa propre justesse.
final class QualityTests: XCTestCase {
    /// Plaque de 1 cm de maille, avec une hauteur choisie à chaque point.
    private func plate(_ side: Int, _ height: (Int, Int) -> Float = { _, _ in 0 }, hole: (Int, Int) -> Bool = { _, _ in false }) -> Skin {
        var s = Skin()
        for z in 0..<side { for x in 0..<side { s.positions.append(F3(Float(x) * 0.01, height(x, z), Float(z) * 0.01)); s.normals.append(F3(0, 1, 0)); s.colours.append(SIMD4(128, 128, 128, 255)) } }
        for z in 0..<side - 1 { for x in 0..<side - 1 where !hole(x, z) {
            let a = UInt32(z * side + x), b = a + 1, c = a + UInt32(side), d = c + 1
            s.triangles += [a, c, b, b, c, d]
        } }
        return s
    }

    func testDistanceToTheNearestEdge() {
        let s = plate(101), far = Signs(s, voxel: 0.01).border
        XCTAssertEqual(far[0], 0); XCTAssertEqual(far[50 * 101], 0)
        XCTAssertEqual(far[50 * 101 + 10], 0.1, accuracy: 0.005); XCTAssertEqual(far[50 * 101 + 50], 0.5, accuracy: 0.02)
        // Un trou au milieu est un bord aussi, même d'une seule case.
        let holed = Signs(plate(101, hole: { $0 == 50 && $1 == 50 }), voxel: 0.01).border
        XCTAssertEqual(holed[50 * 101 + 40], 0.1, accuracy: 0.01)
    }
    func testThicknessSeesGrainAndDoubleSurfaces() {
        let middle = 50 * 101 + 50
        XCTAssertLessThan(Signs(plate(101), voxel: 0.01).rough[middle], 0.0002)
        let grain = Signs(plate(101) { x, z in (x + z) % 2 == 0 ? 0.004 : -0.004 }, voxel: 0.01).rough[middle]
        XCTAssertEqual(grain, 0.004, accuracy: 0.0005)
        // Deux passages décalés de 3 cm : chaque face est lisse, et pourtant l'une des deux est fausse.
        var two = plate(101)
        let n = UInt32(two.positions.count), other = plate(101) { _, _ in 0.03 }
        two.positions += other.positions; two.normals += other.normals; two.colours += other.colours; two.triangles += other.triangles.map { $0 + n }
        XCTAssertEqual(Signs(two, voxel: 0.01).rough[middle], 0.015, accuracy: 0.001)
        let q = Quality(two, voxel: 0.01), one = Quality(plate(101), voxel: 0.01)
        XCTAssertEqual(q.grades[middle], .weak); XCTAssertEqual(one.grades[middle], .sure)
        XCTAssertGreaterThan(one.shares[0], 0.6); XCTAssertLessThan(q.shares[0], 0.1)
        XCTAssertEqual(one.shares.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertEqual(one.grade(at: V3(0.503, 0.004, 0.5), on: plate(101)), .sure); XCTAssertNil(one.grade(at: V3(0.5, 0.2, 0.5), on: plate(101)))
    }
    func testQualityOfAnEmptyScan() {
        let q = Quality(Skin(), voxel: 0.01)
        XCTAssertTrue(q.grades.isEmpty); XCTAssertEqual(q.shares, [0, 0, 0])
    }
    /// La pièce inventée, vue en entier : le milieu des murs est sûr, ce qui borde un trou l'est moins.
    func testWellSeenRoomIsMostlySure() {
        let v = Volume(voxel: 0.02), room = ExampleRoom()
        for i in 0..<ExampleRoom.count { v.add(room.frame(i, noise: 0.002)) }
        let s = v.skin().cleaned(), signs = Signs(s, voxel: 0.02), q = Quality(s, voxel: 0.02)
        XCTAssertGreaterThan(q.shares[0], 0.4); XCTAssertGreaterThan(q.shares[0], q.shares[2])
        let edges = s.positions.indices.filter { signs.border[$0] == 0 }, sure = edges.filter { q.grades[$0] == .sure }
        XCTAssertGreaterThan(edges.count, 50); XCTAssertLessThan(sure.count, edges.count / 2)
    }
}
