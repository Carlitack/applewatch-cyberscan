@testable import Survey
import XCTest

/// Plan modifié à la main. Le bâtiment d'essai : Salon 5 × 4 m, Chambre 3 × 4 m, 10 cm entre les deux, et une pièce au-dessus.
final class EditTests: XCTestCase {
    private let plan = FloorPlan.example
    private var salon: FloorPlan.Room { plan.rooms[0] }
    private var chambre: FloorPlan.Room { plan.rooms[1] }
    /// Mur du salon collé à la chambre.
    private func partition(_ p: FloorPlan) -> FloorPlan.Wall { p.walls(of: p.rooms[0].id).max { $0.start.x + $0.end.x < $1.start.x + $1.end.x }! }

    func testThicknessBetweenTwoRoomsIsMeasured() throws {
        let w = partition(plan)
        XCTAssertEqual(try XCTUnwrap(plan.thickness(of: w.id)), 0.1, accuracy: 0.005)
        XCTAssertEqual(plan.faces(of: w.id).count, 2)
        XCTAssertEqual(plan.solids(storey: 0).count, 1)
        XCTAssertEqual(plan.walls.filter { plan.thickness(of: $0.id) != nil }.count, 2, "les murs extérieurs n'ont pas d'épaisseur connue")
    }

    /// Toute la cloison avance d'un bloc : ce que gagne une pièce, l'autre le perd, au centimètre près.
    func testPushingAPartitionMovesBothFaces() throws {
        var p = plan
        try p.push(partition(p).id, by: 0.8)
        XCTAssertEqual(p.rooms[0].area, 5.8 * 4, accuracy: 0.02); XCTAssertEqual(p.rooms[1].area, 2.2 * 4, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(p.thickness(of: partition(p).id)), 0.1, accuracy: 0.005)
        XCTAssertEqual(p.walls(of: salon.id).map(\.length).sorted(), [4, 4, 5.8, 5.8].map { $0 }, accuracy: 0.01)
        XCTAssertTrue(p.isEdited(salon.id)); XCTAssertTrue(p.isEdited(chambre.id)); XCTAssertFalse(p.isEdited(plan.rooms[2].id))
        let long = try XCTUnwrap(p.walls(of: salon.id).first { $0.length > 5 })
        XCTAssertTrue(p.isEdited(long.id)); XCTAssertFalse(p.isEdited(partition(p).id), "sa longueur, elle, vient toujours du scan")
        // La porte suit son mur.
        let door = try XCTUnwrap(p.openings.first { $0.kind == .door })
        XCTAssertEqual(abs(cross(door.start - partition(p).start, partition(p).end - partition(p).start)), 0, accuracy: 1e-6)
        XCTAssertEqual(door.width, 0.9, accuracy: 0.01)

        var one = plan
        try one.push(partition(one).id, by: -0.05, whole: false)
        XCTAssertEqual(one.rooms[1].area, chambre.area, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(one.thickness(of: partition(one).id)), 0.15, accuracy: 0.005)
    }

    func testImpossiblePushesAreRefusedAndChangeNothing() {
        var p = plan
        XCTAssertThrowsError(try p.push(partition(p).id, by: 2.9)) { XCTAssertEqual($0 as? FloorPlan.EditError, .tooSmall) }
        XCTAssertThrowsError(try p.push(partition(p).id, by: -4.9))
        XCTAssertEqual(p, plan)
        // La fenêtre du salon s'arrête à 2,20 m du coin gauche : au-delà, elle n'a plus sa place.
        XCTAssertThrowsError(try p.push(partition(p).id, by: -3)) { XCTAssertEqual($0 as? FloorPlan.EditError, .hidesOpening) }
        XCTAssertEqual(p, plan)
    }

    func testThicknessCanBeSetOnBothKindsOfWalls() throws {
        var p = plan
        try p.setThickness(partition(p).id, 0.07)
        XCTAssertEqual(try XCTUnwrap(p.thickness(of: partition(p).id)), 0.07, accuracy: 1e-6)
        XCTAssertEqual(p.rooms[0].area + p.rooms[1].area, plan.rooms[0].area + plan.rooms[1].area + 0.03 * 4, accuracy: 0.01)
        let rooms = p.rooms
        try p.setOuterThickness(0.3)
        XCTAssertEqual(p.rooms, rooms, "l'épaisseur d'un mur extérieur ne change pas les pièces")
        // Trois murs dehors pour chaque pièce du bas, plus la cloison.
        let solids = p.solids(storey: 0)
        XCTAssertEqual(solids.count, 7)
        XCTAssertEqual(solids.flatMap { $0 }.map(\.x).min()!, p.rooms[0].outline.map(\.x).min()! - 0.3, accuracy: 0.01)
        XCTAssertThrowsError(try p.setThickness(partition(p).id, 0))
    }

    func testDoorAddedInAPartitionShowsOnBothSides() throws {
        var p = plan
        let w = partition(p), h = FloorPlan.Hole(wall: w.id, kind: .door, along: 0.3, width: 0.83, sill: 0, height: 2.04)
        let id = try p.place(h), back = try XCTUnwrap(p.counterpart(of: id))
        XCTAssertEqual(p.openings.count, plan.openings.count + 2)
        XCTAssertEqual(try XCTUnwrap(p.hole(id)).along, 0.3, accuracy: 1e-9)
        let other = try XCTUnwrap(p.openings.first { $0.id == back })
        XCTAssertEqual(other.room, chambre.id); XCTAssertEqual(other.width, 0.83, accuracy: 1e-9)
        XCTAssertEqual(p.counterpart(of: back), id)

        // Corriger un côté corrige l'autre.
        var wide = h
        wide.along = 0.5; wide.width = 0.73
        try p.place(wide, as: id)
        XCTAssertEqual(p.openings.count, plan.openings.count + 2)
        XCTAssertEqual(try XCTUnwrap(p.openings.first { $0.id == back }).width, 0.73, accuracy: 1e-9)
        p.remove(back)
        XCTAssertEqual(p.openings, plan.openings)

        XCTAssertThrowsError(try p.place(FloorPlan.Hole(wall: w.id, kind: .door, along: 3.5, width: 0.83, sill: 0, height: 2.04))) { XCTAssertEqual($0 as? FloorPlan.EditError, .doesNotFit) }
        XCTAssertThrowsError(try p.place(FloorPlan.Hole(wall: w.id, kind: .window, along: 1, width: 1, sill: 1.6, height: 1.2)))
    }

    func testScannedOpeningCanBeCorrectedOrRemoved() throws {
        var p = plan
        let window = try XCTUnwrap(p.openings.first { $0.kind == .window }), before = try XCTUnwrap(p.hole(window.id))
        XCTAssertEqual(before.sill, 0.9, accuracy: 0.01)
        var h = before
        h.kind = .door; h.sill = 0; h.height = 2.15
        try p.place(h, as: window.id)
        let now = try XCTUnwrap(p.openings.first { $0.id == window.id })
        XCTAssertEqual(now.kind, .door); XCTAssertEqual(now.width, window.width, accuracy: 1e-9); XCTAssertEqual(norm(now.start - window.start) < 0.01 || norm(now.end - window.start) < 0.01, true)
        XCTAssertTrue(p.isEdited(window.id))
        p.remove(window.id)
        XCTAssertFalse(p.openings.contains { $0.id == window.id })
        let table = try XCTUnwrap(p.items.first)
        p.remove(table.id)
        XCTAssertTrue(p.items.isEmpty)
    }

    func testFixturesStickToTheirWall() throws {
        var p = plan
        let w = partition(p), u = (w.end - w.start) / w.length, inside = salon.center
        let tap = w.start + u * 1.2 + (inside - (w.start + w.end) / 2) / norm(inside - (w.start + w.end) / 2) * 0.1
        let socket = try XCTUnwrap(p.add(.socket, at: tap, storey: 0)), light = try XCTUnwrap(p.add(.light, at: inside, storey: 0))
        XCTAssertNil(p.add(.light, at: V2(-3, -3), storey: 0), "un plafonnier se pose dans une pièce")
        func found(_ id: UUID) throws -> FloorPlan.Fixture { try XCTUnwrap(p.fixtures.first { $0.id == id }) }
        XCTAssertEqual(try found(socket).wall, w.id, "le mur de la pièce touchée, pas l'autre face")
        XCTAssertEqual(try XCTUnwrap(p.corner(of: found(socket))), 1.2, accuracy: 0.01)
        XCTAssertEqual(try norm(found(light).position - inside), 0, accuracy: 1e-6); XCTAssertEqual(try found(light).height, salon.height, accuracy: 1e-6)

        try p.push(w.id, by: 0.5)
        XCTAssertEqual(try abs(cross(found(socket).position - partition(p).start, u)), 0, accuracy: 1e-6, "la prise suit son mur")
        p.move(socket, to: p.walls.first { $0.id == w.id }!.start + u * 2)
        p.set(socket, height: 1.1, note: "Plan de travail")
        XCTAssertEqual(try XCTUnwrap(p.corner(of: found(socket))), 2, accuracy: 0.01); XCTAssertEqual(try found(socket).height, 1.1)
        let kept = try found(light).position
        p.move(light, to: V2(-3, -3))
        XCTAssertEqual(try found(light).position, kept)
        p.remove(socket)
        XCTAssertEqual(p.fixtures.map(\.id), [light])
    }

    /// Une vraie mesure après une retouche ajuste le reste sans perdre la retouche, et tout s'annule.
    func testEditsSurviveChecksStorageAndUndo() throws {
        var p = plan
        try p.push(partition(p).id, by: 0.2)
        try p.place(FloorPlan.Hole(wall: partition(p).id, kind: .door, along: 0.3, width: 0.83, sill: 0, height: 2.04))
        _ = p.add(.lightSwitch, at: salon.center, storey: 0)
        let edits = p.edits
        try p.check(partition(p).id, actual: 4.03)
        XCTAssertEqual(partition(p).length, 4.03, accuracy: 0.01)
        XCTAssertEqual(p.openings.count { abs($0.width - 0.83) < 1e-9 }, 2)
        let back = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.edits, edits); XCTAssertEqual(back.fixtures, p.fixtures); XCTAssertEqual(back.openings, p.openings)
        p.removeChecks(); p.restore(.init())
        XCTAssertEqual(p, plan)
        XCTAssertTrue(p.edits.isEmpty)
    }

    /// Mesurer un mur déplacé corrige le déplacement, pas l'échelle de tout le plan.
    func testMeasuringAMovedWallCorrectsTheMove() throws {
        var p = plan
        let top = try XCTUnwrap(plan.walls(of: salon.id).first { $0.length > 4.5 })
        try p.check(top.id, actual: 5.1)
        let scale = p.bias.scale, up = p.rooms[2].area
        try p.push(partition(p).id, by: 0.3)
        XCTAssertEqual(p.bias.scale, scale, accuracy: 1e-9, "déplacer un mur ne change pas les vraies mesures")
        XCTAssertEqual(p.checks[0].gap, 0, accuracy: 0.005); XCTAssertFalse(p.checks[0].isDoubtful)
        XCTAssertEqual(try XCTUnwrap(p.walls.first { $0.id == top.id }).length, 5.4, accuracy: 0.01)
        try p.check(top.id, actual: 5.25)
        XCTAssertEqual(try XCTUnwrap(p.walls.first { $0.id == top.id }).length, 5.25, accuracy: 0.001)
        XCTAssertEqual(p.checks.count, 1); XCTAssertEqual(p.rooms[2].area, up, accuracy: 1e-9)
        XCTAssertThrowsError(try p.check(top.id, actual: 52.5))

        let id = try p.place(FloorPlan.Hole(wall: top.id, kind: .door, along: 0.2, width: 0.8, sill: 0, height: 2))
        try p.check(id, actual: 0.9)
        XCTAssertEqual(try XCTUnwrap(p.hole(id)).width, 0.9, accuracy: 1e-9); XCTAssertEqual(try XCTUnwrap(p.hole(id)).along, 0.15, accuracy: 1e-9)
    }

    /// « Depuis le coin gauche » se lit face au mur, comme sur place, quel que soit le sens où le scan l'a tracé.
    func testLeftCornerIsSeenFromTheRoom() throws {
        for w in plan.walls {
            var p = plan
            let id = try p.place(FloorPlan.Hole(wall: w.id, kind: .window, along: 0.2, width: 0.5, sill: 1, height: 0.6)), h = try XCTUnwrap(p.hole(id)), seen = try XCTUnwrap(p.holes(in: w.id).first { abs($0.high.x - $0.low.x - 0.5) < 1e-6 && abs($0.low.y - 1) < 1e-6 })
            XCTAssertEqual(p.fromLeft(h), seen.low.x, accuracy: 1e-6)
            XCTAssertEqual(p.moved(h, fromLeft: p.fromLeft(h)).along, h.along, accuracy: 1e-9)
        }
    }

    func testEditsAppearInTheFiles() throws {
        var p = plan
        XCTAssertFalse(p.csv.contains("Équipement")); XCTAssertFalse(p.sheet.contains { $0.title == "Retouches" })
        try p.push(partition(p).id, by: 0.1); try p.setOuterThickness(0.2)
        let id = try XCTUnwrap(p.add(.socket, at: salon.center, storey: 0))
        p.set(id, note: "=1+1")
        XCTAssertTrue(p.csv.contains("modifié à la main")); XCTAssertTrue(p.csv.contains("Prise;0,30;")); XCTAssertTrue(p.csv.contains("\"'=1+1\""))
        XCTAssertTrue(p.dxf.contains("0\nCIRCLE\n8\nEQUIPEMENTS")); XCTAssertTrue(p.dxf.contains("0\nLINE\n8\nEPAISSEURS"))
        XCTAssertEqual(p.dxf.components(separatedBy: "0\nLAYER\n2\n").count - 1, 8)
        XCTAssertTrue(p.sheet.contains { $0.title == "Retouches" }); XCTAssertEqual(p.areaMarginText, "avec des murs déplacés à la main")
        XCTAssertEqual(p.marginText(wall: partition(p).id).first, "±"); XCTAssertEqual(p.marginText(area: salon.id), "modifié")
    }

    /// Les retouches illisibles d'un fichier abîmé ne font pas perdre le plan.
    func testBrokenEditsLeaveTheScan() throws {
        var p = plan
        _ = p.add(.light, at: salon.center, storey: 0)
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        o["edits"] = "abîmé"
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: o)), plan)
    }

    /// Un grand logement reste fluide sous le doigt.
    func testEditingALargePlanIsQuick() throws {
        var scans: [RoomScan] = []
        for i in 0..<12 {
            let x = Double(i % 4) * 4.1, z = Double(i / 4) * 3.1, y = V3(0, 1, 0), a = V3(1, 0, 0), b = V3(0, 0, 1)
            func wall(_ p: V3, _ l: Double, _ u: V3, _ n: V3) -> RoomScan.Surface { .init(kind: .wall, pose: Pose(x: u, y: y, z: n, center: p), width: l, height: 2.5) }
            scans.append(RoomScan(name: nil, surfaces: [wall(V3(x + 2, 1.25, z), 4, a, b), wall(V3(x + 4, 1.25, z + 1.5), 3, b, -a), wall(V3(x + 2, 1.25, z + 3), 4, -a, -b), wall(V3(x, 1.25, z + 1.5), 3, -b, a)], objects: []))
        }
        var p = FloorPlan(scans: scans)
        XCTAssertEqual(p.faces(of: partition(p).id).count, 2)
        let t = Date()
        for _ in 0..<5 { try p.push(partition(p).id, by: 0.01) }
        XCTAssertLessThan(Date().timeIntervalSince(t) / 5, 0.5, "sans optimisation, une retouche doit rester sous la demi-seconde")
        print("retouche : \(Int(Date().timeIntervalSince(t) / 5 * 1000)) ms, \(p.walls.count) murs")
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
