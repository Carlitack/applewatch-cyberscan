@testable import Survey
import XCTest

/// Deux scans du même endroit : les poser l'un sur l'autre sans aide, puis dire ce qui a changé.
final class CompareTests: XCTestCase {
    private func compared(_ a: Skin, _ b: Skin) -> Comparison { Comparison(a, b, quality: Quality(a, voxel: 0.01), Quality(b, voxel: 0.01)) }
    /// Une pièce meublée : une armoire dans un coin, un lit le long d'un mur.
    private func furnished() -> Skin {
        var s = Skin.room(V3(4.6, 2.4, 3.1))
        s.crate(V3(0.02, 0, 0.02), V3(1.4, 2, 0.6)); s.crate(V3(2.9, 0, 1.5), V3(1.6, 0.5, 1.5))
        return s
    }

    func testFurnitureMovedInIsFoundWithItsSize() throws {
        let before = Skin.room(V3(4, 2.4, 3))
        var after = before
        after.crate(V3(1.4, 0, 1.2), V3(0.5, 0.7, 0.4))
        let c = compared(before, after), one = try XCTUnwrap(c.changes.first)
        XCTAssertEqual(c.changes.count, 1); XCTAssertTrue(one.isAdded); XCTAssertEqual(one.id, 1)
        for (got, want) in zip([one.size.x, one.size.y, one.size.z], [0.5, 0.7, 0.4]) { XCTAssertEqual(got, want, accuracy: 0.08) }
        XCTAssertEqual(one.volume, 0.14, accuracy: 0.04); XCTAssertEqual(one.height, 0.35, accuracy: 0.06)
        XCTAssertLessThan(norm(one.centre - V3(1.65, 0.35, 1.4)), 0.08)
        XCTAssertGreaterThan(c.compared, 0.9); XCTAssertLessThan(c.noise, 0.004)
        XCTAssertEqual(c.csv.components(separatedBy: "\n")[1].components(separatedBy: ";").count, 9)
        // Seul le meuble est en couleur.
        let p = c.painted
        for i in p.positions.indices where p.colours[i] == Comparison.colour(.added) { XCTAssertTrue((1.3...2).contains(p.positions[i].x) && (1.1...1.7).contains(p.positions[i].z)) }
    }
    func testFurnitureTakenAwayIsFoundToo() throws {
        // Sous le meuble, le premier scan n'a pas vu le sol.
        var before = Skin.room(V3(4, 2.4, 3)).kept { _ in true }
        let after = before
        before = before.kept { let p = before.positions[$0]; return !(p.y < 0.1 && p.x > 1.42 && p.x < 1.88 && p.z > 1.22 && p.z < 1.58) }
        before.crate(V3(1.4, 0, 1.2), V3(0.5, 0.7, 0.4))
        let c = compared(before, after), one = try XCTUnwrap(c.changes.first)
        XCTAssertEqual(c.changes.count, 1); XCTAssertFalse(one.isAdded)
        XCTAssertEqual(one.volume, 0.14, accuracy: 0.04); XCTAssertEqual(one.shift, 0.7, accuracy: 0.03)
    }
    func testAWallThatMovedALittleIsMeasured() throws {
        let before = Skin.room(V3(4, 2.4, 3)), after = { () -> Skin in
            var s = before
            // Un doublage de 6 cm sur tout le mur du fond.
            for i in s.positions.indices where s.normals[i].z < -0.5 { s.positions[i].z -= 0.06 }
            return s
        }()
        let c = compared(before, after), one = try XCTUnwrap(c.changes.first)
        XCTAssertEqual(c.changes.count, 1); XCTAssertTrue(one.isAdded); XCTAssertEqual(one.shift, 0.06, accuracy: 0.005); XCTAssertEqual(one.area, 9.6, accuracy: 0.8); XCTAssertEqual(one.volume, 0.576, accuracy: 0.1)
        XCTAssertTrue(one.detail.contains("de 6 cm"))
    }
    /// Deux passages du même endroit ne donnent pas de faux changement.
    func testNothingIsInventedBelowTheMargin() {
        let a = furnished()
        var b = a
        for i in b.positions.indices { b.positions[i] += b.normals[i] * 0.012 * sin(Float(i % 97)) }
        XCTAssertTrue(compared(a, b).changes.isEmpty)
        let empty = compared(a, Skin())
        XCTAssertTrue(empty.changes.isEmpty); XCTAssertEqual(empty.compared, 0)
    }
    func testAPlaceSeenOnlyOnceIsNotAChange() {
        let a = Skin.room(V3(4, 2.4, 3)), half = a.cropped(low: F3(repeating: -9), high: F3(2, 9, 9)), c = compared(half, a)
        XCTAssertTrue(c.changes.isEmpty, "\(c.changes.map(\.detail))")
        XCTAssertLessThan(c.compared, 0.75)
    }

    // MARK: Mise en place

    func testTwoScansFindEachOtherAlone() throws {
        let s = furnished()
        for yaw in [0.4, 2.2, -2.9] {
            let want = Joiner.Motion(yaw: yaw, shift: V3(1.4, -0.3, 2.2)), back = Joiner.Motion(yaw: -yaw)
            // L'inverse du mouvement cherché : le second scan a son propre repère.
            let b = s.moved(by: Joiner.Motion(yaw: -yaw, shift: -back.turned(want.shift))), m = try XCTUnwrap(Joiner(s, b).guessed(), "angle \(yaw)")
            for i in stride(from: 0, to: s.positions.count, by: 997) { XCTAssertLessThan(norm(m.motion.applied(to: V3(b.positions[i])) - V3(s.positions[i])), 0.01) }
        }
    }
    func testAnEmptyRectangleIsLeftToThePerson() {
        let s = Skin.room(V3(4, 2.4, 3))
        XCTAssertNil(Joiner(s, s.turned(0.7)).guessed(), "un demi-tour donne la même pièce")
        var floor = Skin()
        floor.sheet(.zero, V3(3, 0, 0), V3(0, 0, 3), facing: V3(0, 1, 0))
        XCTAssertNil(Joiner(floor, floor).guessed(), "sans mur, rien ne dit comment le tourner")
    }
}
