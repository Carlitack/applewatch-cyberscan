import Foundation
@testable import Survey
import XCTest

final class WalkTests: XCTestCase {
    /// Sols et murs droits, faits de deux triangles chacun.
    private func slab(_ s: inout Skin, _ a: F3, _ b: F3, _ c: F3) {
        let n = crossed(b - a, c - a), u = n / length(n), k = UInt32(s.positions.count)
        s.positions += [a, b, c, b + c - a]; s.normals += [u, u, u, u]; s.colours += Array(repeating: SIMD4(200, 200, 200, 255), count: 4)
        s.triangles += [k, k + 1, k + 2, k + 1, k + 3, k + 2]
    }

    func testWalksInAPlanAndThroughItsDoor() throws {
        let p = FloorPlan.example, s = Skin(walking: p), g = try XCTUnwrap(Ground(s))
        var w = Walk(on: g)
        // Départ au rez-de-chaussée, dans une pièce, les yeux à 1,60 m.
        let home = try XCTUnwrap(p.rooms.first { $0.storey == 0 && Polygon.contains($0.outline, V2(Double(w.feet.x), Double(w.feet.z))) })
        XCTAssertEqual(Double(w.feet.y), home.base, accuracy: 0.02); XCTAssertEqual(w.eye.y - w.feet.y, 1.6, accuracy: 0.001)
        // On choisit aussi sa pièce, à l'étage par exemple.
        for r in p.rooms { XCTAssertEqual(p.room(at: Walk(on: g, near: p.middle(of: r)).feet)?.id, r.id, r.name) }
        // Un mur arrête, quel que soit le point touché derrière.
        let salon = p.rooms[0], middle = Polygon.centroid(salon.outline)
        for r in 0..<8 {
            var v = w
            let a = Double(r) * .pi / 4
            v.go(to: F3(Float(middle.x + 30 * cos(a)), v.feet.y, Float(middle.y + 30 * sin(a))), on: g)
            XCTAssertTrue(p.rooms.contains { $0.storey == 0 && Polygon.contains($0.outline, V2(Double(v.feet.x), Double(v.feet.z))) }, "sorti dans la direction \(r)")
        }
        // Sous les combles, on se baisse près du mur bas, pas au milieu.
        let attic = p.rooms[2], low = p.walls(of: attic.id).min { a, b in Polygon.contains(attic.outline, .zero) ? false : p.meanHeight(of: a) < p.meanHeight(of: b) }!
        var up = Walk(on: g, near: p.middle(of: attic))
        XCTAssertEqual(up.eye.y - up.feet.y, 1.6, accuracy: 0.01)
        let foot = (low.start + low.end) / 2
        up.go(to: F3(Float(foot.x), up.feet.y, Float(foot.y)), on: g)
        XCTAssertLessThan(up.eye.y - up.feet.y, 1.35)
        // Un plafond se voit d'en dessous.
        let t = p.ceilingTriangles
        XCTAssertGreaterThan(t.count, 2000); XCTAssertEqual(t.count % 3, 0)
        for i in stride(from: 0, to: t.count, by: 3) { XCTAssertLessThan(cross(t[i + 1] - t[i], t[i + 2] - t[i]).y, 0) }
        // Une porte se traverse : du salon, tout droit par la porte.
        let door = try XCTUnwrap(p.openings.first { $0.kind == .door }), c = (door.start + door.end) / 2, u = try XCTUnwrap(p.outward(try XCTUnwrap(door.wall)))
        func at(_ d: Double) -> F3 { let q = c + u * d; return F3(Float(q.x), w.feet.y, Float(q.y)) }
        w = Walk(feet: at(-0.8), on: g)
        w.go(to: at(0.6), on: g)
        let chambre = p.rooms[1]
        XCTAssertTrue(Polygon.contains(chambre.outline, V2(Double(w.feet.x), Double(w.feet.z))), "la porte n'est pas passée")
    }
    func testClimbsStairsButNotATable() throws {
        var s = Skin()
        // Sol de 5 × 3 m, quatre marches de 18 cm, palier, et une table de 75 cm.
        slab(&s, F3(0, 0, 0), F3(0, 0, 3), F3(5, 0, 0))
        for k in 0..<4 {
            let x = 5 + Float(k) * 0.28, y = Float(k + 1) * 0.18
            slab(&s, F3(x, y - 0.18, 0), F3(x, y - 0.18, 3), F3(x, y, 0))
            slab(&s, F3(x, y, 0), F3(x, y, 3), F3(x + 0.28, y, 0))
        }
        slab(&s, F3(6.12, 0.72, 0), F3(6.12, 0.72, 3), F3(8, 0.72, 0))
        slab(&s, F3(1, 0.75, 1), F3(1, 0.75, 2), F3(2, 0.75, 1))
        let g = try XCTUnwrap(Ground(s))
        XCTAssertEqual(g.level, 0, accuracy: 0.01)
        var w = Walk(on: g)
        XCTAssertGreaterThan(w.feet.x, 2, "le départ évite la table")
        w.go(to: F3(4, 0, 1.5), on: g); w.go(to: F3(7, 0.72, 1.5), on: g)
        XCTAssertEqual(w.feet.y, 0.72, accuracy: 0.01); XCTAssertEqual(w.feet.x, 7, accuracy: 0.05)
        w.go(to: F3(4, 0, 1.5), on: g)
        XCTAssertEqual(w.feet.y, 0, accuracy: 0.01)
        w.go(to: F3(1.5, 0.75, 1.5), on: g)
        XCTAssertEqual(w.feet.y, 0, accuracy: 0.01); XCTAssertGreaterThan(w.feet.x, 2.1)
        // Derrière la table, on la contourne ; dessus, on n'y va pas.
        var v = w
        v.visit(F3(0.5, 0, 1.5), on: g)
        XCTAssertEqual(v.feet.x, 0.5, accuracy: 0.1); XCTAssertEqual(v.feet.y, 0, accuracy: 0.01)
        v = w
        v.visit(F3(1.5, 0.75, 1.5), on: g)
        XCTAssertEqual(v.feet.y, 0, accuracy: 0.01)
        XCTAssertFalse(1...2 ~= v.feet.x && 1...2 ~= v.feet.z)
    }
    func testLowCeilingLowersTheEyes() throws {
        var s = Skin()
        slab(&s, F3(0, 0, 0), F3(0, 0, 3), F3(3, 0, 0)); slab(&s, F3(0, 1.5, 0), F3(3, 1.5, 0), F3(0, 1.5, 3))
        let w = Walk(on: try XCTUnwrap(Ground(s)))
        XCTAssertLessThan(w.eye.y, 1.45); XCTAssertGreaterThan(w.eye.y, 1.2)
        XCTAssertNil(Ground(Skin()))
    }
    func testLooksAroundWithoutTippingOver() {
        var s = Skin()
        slab(&s, F3(0, 0, 0), F3(0, 0, 3), F3(3, 0, 0))
        guard let g = Ground(s) else { return XCTFail("pas de sol") }
        var w = Walk(on: g)
        w.look(left: 0.5 - w.yaw, up: 9)
        XCTAssertEqual(w.pitch, 1.4); XCTAssertEqual(w.yaw, 0.5, accuracy: 1e-5); XCTAssertEqual(length(w.gaze), 1, accuracy: 1e-5)
        w.look(left: 2 * .pi, up: -1.4)
        XCTAssertEqual(w.yaw, 0.5, accuracy: 1e-4); XCTAssertEqual(w.gaze.x, -sin(0.5), accuracy: 1e-4)
    }
    /// Vrai scan calculé : la pièce avec sa balle posée au sol.
    func testWalksInAScan() throws {
        let box = ExampleRoom(), v = Volume(voxel: 0.03)
        box.scan(into: v)
        let s = v.skin(), g = try XCTUnwrap(Ground(s))
        var w = Walk(on: g)
        XCTAssertEqual(w.feet.y, 0, accuracy: 0.03)
        for t in [F3(-5, 0, 1.3), F3(9, 0, 1.3), F3(1.5, 0, -5), F3(1.5, 0, 9)] {
            w.go(to: t, on: g)
            XCTAssertTrue(0.1...2.9 ~= w.feet.x && 0.1...2.5 ~= w.feet.z, "sorti en \(w.feet)")
        }
    }
}
