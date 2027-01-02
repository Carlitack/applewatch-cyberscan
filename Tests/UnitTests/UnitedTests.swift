@testable import Survey
import XCTest

/// Deux scans d'une même pièce, et les vraies couleurs du plan.
final class UnitedTests: XCTestCase {
    private func wall(_ p: V3, _ l: Double, _ u: V3, _ n: V3) -> RoomScan.Surface { .init(kind: .wall, pose: Pose(x: u, y: V3(0, 1, 0), z: n, center: p), width: l, height: 2.5) }
    private func thing(_ k: FloorPlan.Item.Kind, _ x: Double, _ z: Double, _ size: V3) -> RoomScan.Object { .init(kind: k, pose: Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: V3(x, size.y / 2, z)), size: size) }
    /// Pièce de 5 sur 4 m.
    private func room(_ objects: [RoomScan.Object], door: Bool = false) -> RoomScan {
        let a = V3(1, 0, 0), b = V3(0, 0, 1)
        var s = [wall(V3(2.5, 1.25, 0), 5, a, b), wall(V3(5, 1.25, 2), 4, b, -a), wall(V3(2.5, 1.25, 4), 5, -a, -b), wall(V3(0, 1.25, 2), 4, -b, a)]
        if door { s.append(.init(kind: .opening(.door), pose: Pose(x: a, y: V3(0, 1, 0), z: b, center: V3(1, 1, 0.03)), width: 0.8, height: 2, parent: s[0].id)) }
        return RoomScan(name: nil, surfaces: s, objects: objects)
    }
    private let sofa = V3(2, 0.8, 0.9)

    func testOnePlanHoldsWhatEitherScanSaw() throws {
        let first = room([thing(.sofa, 2.5, 3.4, sofa), thing(.chair, 1, 1, V3(0.5, 0.9, 0.5))])
        // Le second iPhone a son propre repère.
        let there = Joiner.Motion(yaw: 0.7, shift: V3(3, 0.1, -2)), back = Joiner.Motion(yaw: -0.7), seen = room([thing(.sofa, 2.55, 3.38, sofa), thing(.table, 2.5, 1.8, V3(1.2, 0.7, 0.8))], door: true)
        let away = seen.posed(turn: 0, by: Joiner.Motion(yaw: -0.7, shift: -back.turned(there.shift)))
        XCTAssertGreaterThan(norm(away.surfaces[0].pose.center - seen.surfaces[0].pose.center), 1)
        let all = RoomScan.united([first], [away.posed(turn: 0, by: there)])
        XCTAssertEqual(all.count, 1, "la même pièce")
        XCTAssertEqual(all[0].objects.map(\.kind.rawValue).sorted(), ["chair", "sofa", "table"])
        let plan = FloorPlan(scans: all)
        XCTAssertEqual(plan.rooms.count, 1); XCTAssertEqual(plan.area, 20, accuracy: 0.1)
        XCTAssertEqual(plan.openings.count, 1); XCTAssertEqual(plan.walls.count, 4)
        // Une pièce voisine s'ajoute.
        XCTAssertEqual(RoomScan.united([first], [room([]).posed(turn: 0, by: Joiner.Motion(shift: V3(5.2, 0, 0)))]).count, 2)
        // Réglé au mètre ruban, tout suit.
        XCTAssertEqual(FloorPlan(scans: [first.posed(turn: 0.3, scale: 1.1)]).area, 20 * 1.21, accuracy: 0.1)
    }
    func testADoorSeenByTheLesserScanIsKept() {
        let rich = room([thing(.sofa, 2.5, 3.4, sofa), thing(.chair, 1, 1, V3(0.5, 0.9, 0.5)), thing(.table, 3, 1.5, V3(1, 0.7, 0.8))]), poor = room([], door: true)
        let all = RoomScan.united([rich], [poor]), door = all[0].surfaces.last
        XCTAssertEqual(all[0].surfaces.count, 5); XCTAssertEqual(door?.parent, rich.surfaces[0].id); XCTAssertEqual(door?.pose.center.z ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(RoomScan.united(all, [poor])[0].surfaces.count, 5, "pas deux fois la même porte")
    }

    private func sheet(_ s: inout Skin, _ o: V3, _ u: V3, _ v: V3, _ n: V3, _ c: SIMD4<UInt8>) {
        let a = Int(norm(u) / 0.04), b = Int(norm(v) / 0.04), first = UInt32(s.positions.count)
        for y in 0...b { for x in 0...a {
            let p = o + u * (Double(x) / Double(a)) + v * (Double(y) / Double(b))
            s.positions.append(F3(Float(p.x), Float(p.y), Float(p.z))); s.normals.append(F3(Float(n.x), Float(n.y), Float(n.z))); s.colours.append(c)
        } }
        for y in 0..<b { for x in 0..<a { let i = first + UInt32(y * (a + 1) + x), d = i + UInt32(a + 1); s.triangles += [i, i + 1, d, i + 1, d + 1, d] } }
    }
    func testFurnitureTakesItsRealColour() throws {
        let scan = room([thing(.sofa, 2.5, 3, sofa), thing(.chair, 1, 1, V3(0.5, 0.9, 0.5))])
        var plan = FloorPlan(scans: [scan]), s = Skin()
        // Murs blancs sous des lampes jaunes, sol sombre, canapé rouge. La chaise n'a pas été vue.
        let lit = SIMD4<UInt8>(167, 146, 122, 255), up = V3(0, 1, 0)
        sheet(&s, V3(0, 0, 0), V3(5, 0, 0), V3(0, 2.5, 0), V3(0, 0, 1), lit); sheet(&s, V3(0, 0, 0), V3(0, 0, 4), V3(0, 2.5, 0), V3(1, 0, 0), lit)
        sheet(&s, V3(0, 0, 0), V3(5, 0, 0), V3(0, 0, 2.4), up, SIMD4(60, 50, 42, 255))
        sheet(&s, V3(1.5, 0.8, 2.55), V3(2, 0, 0), V3(0, 0, 0.9), up, SIMD4(120, 30, 30, 255)); sheet(&s, V3(1.5, 0.1, 2.55), V3(2, 0, 0), V3(0, 0.7, 0), V3(0, 0, -1), SIMD4(120, 30, 30, 255))
        let h = try XCTUnwrap(plan.hues(from: s.turned(0.4), turn: Double(Float(0.4)))), red = try XCTUnwrap(h.items[plan.items.first { $0.kind == .sofa }!.id]?.main)
        XCTAssertGreaterThan(red.x, 0.45); XCTAssertGreaterThan(red.x, red.y * 2); XCTAssertGreaterThan(red.x, red.z * 2)
        XCTAssertNil(h.items[plan.items.first { $0.kind == .chair }!.id])
        let ground = try XCTUnwrap(h.floors[plan.rooms[0].id])
        XCTAssertLessThan(ground.max(), 0.5); XCTAssertLessThan(ground.max() - ground.min(), 0.12, "le jaune des lampes n'est pas celui du sol")
        // La maquette la porte, et le fichier la garde.
        plan.hues = h
        let back = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(back.hues, h); XCTAssertEqual(Dollhouse(plan).pieces.first { $0.layer == .floors }?.hue, ground)
        XCTAssertTrue(Dollhouse(plan).pieces.contains { $0.layer == .furniture && $0.matter == .fabric && $0.hue == red })
        plan.decorate([plan.rooms[0].id], floor: .tiles)
        XCTAssertNil(Dollhouse(plan).pieces.first { $0.layer == .floors }?.hue, "un sol choisi à la main reste")
        // Le motif garde son grain.
        let p = try XCTUnwrap(Grain.pixels(.fabric, side: 64)), t = Grain.tinted(p, .fabric, V3(0.8, 0.1, 0.1))
        XCTAssertEqual(t.count, p.count); XCTAssertGreaterThan(Set(t).count, 8); XCTAssertEqual(t[3], 255)
    }
}
