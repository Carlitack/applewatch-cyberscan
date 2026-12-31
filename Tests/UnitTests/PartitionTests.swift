@testable import Survey
import XCTest

/// Cloisons ajoutées et murs enlevés. Le bâtiment d'essai : Salon 5 × 4 m, sa fenêtre en haut de 0,80 à 2,20 m et sa porte à droite, Chambre 3 × 4 m, 10 cm entre les deux, et une pièce au-dessus.
final class PartitionTests: XCTestCase {
    private let plan = FloorPlan.example
    private var salon: FloorPlan.Room { plan.rooms[0] }
    /// Point du salon, compté depuis le coin en haut à gauche.
    private func at(_ x: Double, _ y: Double) -> V2 { salon.outline.reduce(salon.outline[0], pointwiseMin) + V2(x, y) }
    private func between(_ p: FloorPlan) -> FloorPlan.Wall { p.walls(of: p.rooms[0].id).max { $0.start.x + $0.end.x < $1.start.x + $1.end.x }! }

    /// Chaque pièce est fermée, et tout ce qu'elle contient est vraiment chez elle.
    private func inspect(_ p: FloorPlan, _ context: String = "", file: StaticString = #filePath, line: UInt = #line) {
        for r in p.rooms {
            XCTAssertGreaterThan(r.area, 0.29, context, file: file, line: line)
            XCTAssertEqual(Polygon.signedArea(r.outline) > 0, Polygon.signedArea(plan.rooms.first { $0.storey == r.storey }!.outline) > 0, "sens du contour \(context)", file: file, line: line)
            // Les murs couvrent tout le contour, une fois.
            XCTAssertEqual(p.walls(of: r.id).reduce(0) { $0 + $1.length }, r.perimeter, accuracy: 0.03, "murs et contour \(context)", file: file, line: line)
            for w in p.walls(of: r.id) { XCTAssertLessThan(abs(Site.locate(r.outline, (w.start + w.end) / 2, within: 9).map { norm($0.at - (w.start + w.end) / 2) } ?? 9), 0.01, "mur hors du contour \(context)", file: file, line: line) }
        }
        XCTAssertEqual(Set(p.rooms.map(\.id)).count, p.rooms.count, file: file, line: line); XCTAssertEqual(Set(p.walls.map(\.id)).count, p.walls.count, "identifiant en double \(context)", file: file, line: line)
        for o in p.openings {
            guard let w = p.walls.first(where: { $0.id == o.wall }) else { XCTFail("ouverture sans mur \(context)", file: file, line: line); continue }
            XCTAssertEqual(w.room, o.room, context, file: file, line: line)
            XCTAssertLessThan(max(FloorPlan.gap(o.start, w), FloorPlan.gap(o.end, w)), 0.02, "ouverture hors du mur \(context)", file: file, line: line)
        }
        for i in p.items { XCTAssertTrue(p.rooms.contains { $0.id == i.room }, context, file: file, line: line) }
        for f in p.fixtures { XCTAssertTrue(p.rooms.contains { $0.id == f.room }, context, file: file, line: line); if let w = f.wall { XCTAssertTrue(p.walls.contains { $0.id == w }, context, file: file, line: line) } }
    }

    func testPartitionCutsARoomInTwo() throws {
        var p = plan
        let id = try p.build([at(2.4, 0.05), at(2.45, 3.9)], storey: 0)
        inspect(p)
        let two = p.rooms.filter { $0.storey == 0 }
        XCTAssertEqual(two.map(\.name).sorted(), ["Chambre", "Salon", "Salon 2"])
        let big = try XCTUnwrap(two.first { $0.name == "Salon" }), small = try XCTUnwrap(two.first { $0.name == "Salon 2" })
        XCTAssertEqual(big.id, salon.id, "la plus grande partie garde le nom et l'identité")
        // Mise d'équerre : ce que prend la cloison est la seule surface perdue.
        XCTAssertEqual(big.area + small.area, salon.area - 0.072 * 4, accuracy: 0.01); XCTAssertEqual(small.area, (2.4 - 0.036) * 4, accuracy: 0.1)
        let faces = p.walls.filter { p.work(of: $0.id)?.id == id }
        XCTAssertEqual(faces.count, 2); XCTAssertEqual(Set(faces.map(\.room)), [big.id, small.id])
        for f in faces { XCTAssertEqual(try XCTUnwrap(p.thickness(of: f.id)), 0.072, accuracy: 1e-9); XCTAssertEqual(f.length, 4, accuracy: 0.02) }
        XCTAssertEqual(p.solids(storey: 0).count, 2, "la cloison et l'ancien mur")
        XCTAssertEqual(p.openings.count, plan.openings.count); XCTAssertEqual(p.items.count, plan.items.count)
        XCTAssertEqual(p.openings.first { $0.kind == .door }?.room, big.id)
        XCTAssertTrue(p.isEdited(big.id)); XCTAssertTrue(p.areaMarginText.contains("à la main"))
        XCTAssertEqual(p.area, plan.area - 0.072 * 4, accuracy: 0.01)
        // Tous les fichiers la contiennent.
        XCTAssertTrue(p.csv.contains("Salon 2")); XCTAssertTrue(p.dxf.contains("Salon 2")); XCTAssertEqual(p.takeoffs.count, 4)
        let ifc = String(decoding: Building(name: "Maison", plan: p).ifc, as: UTF8.self)
        XCTAssertEqual(ifc.components(separatedBy: "=IFCSPACE(").count - 1, 4)
        let ids = ifc.components(separatedBy: "('").dropFirst().map { String($0.prefix(22)) }.filter { $0.count == 22 && !$0.contains("'") && !$0.contains(" ") }
        XCTAssertEqual(ids.count, Set(ids).count, "identifiant IFC en double")

        p.demolish(id)
        XCTAssertEqual(p, plan, "retirée, elle ne laisse rien")
    }

    /// Une cloison qui s'arrête en route laisse une seule pièce, avec ses deux faces et son bout.
    func testPartitionMayStopHalfway() throws {
        var p = plan
        let id = try p.build([at(2.5, 0), at(2.5, 2)], thickness: 0.1, storey: 0)
        inspect(p)
        XCTAssertEqual(p.rooms.count, 3); XCTAssertEqual(p.rooms[0].area, salon.area - 0.2, accuracy: 0.01)
        XCTAssertEqual(p.rooms[0].perimeter, salon.perimeter + 4, accuracy: 0.02)
        XCTAssertEqual(p.walls.filter { p.work(of: $0.id)?.id == id }.count, 3)
        // Dans l'autre sens, le même résultat.
        var q = plan
        try q.build([at(2.5, 2), at(2.5, 0)], thickness: 0.1, storey: 0)
        XCTAssertEqual(q.rooms[0].area, p.rooms[0].area, accuracy: 1e-6)
    }

    func testPartitionTurnsCorners() throws {
        var p = plan
        try p.build([at(0, 2.5), at(2, 2.5), at(2, 4)], thickness: 0.08, storey: 0)
        inspect(p)
        let small = try XCTUnwrap(p.rooms.first { $0.name == "Salon 2" })
        XCTAssertEqual(small.area, 1.96 * 1.46, accuracy: 0.02); XCTAssertEqual(small.outline.count, 4)
        XCTAssertEqual(p.rooms[0].outline.count, 6)
        XCTAssertEqual(p.rooms[0].area + small.area, salon.area - 0.08 * 3.5, accuracy: 0.02)
    }

    func testImpossiblePartitionsAreRefused() throws {
        var p = plan
        let door = try XCTUnwrap(plan.openings.first { $0.kind == .door && $0.room == salon.id }), middle = (door.start + door.end) / 2
        XCTAssertThrowsError(try p.build([middle, middle - V2(2, 0)], storey: 0)) { XCTAssertEqual($0 as? FloorPlan.EditError, .hidesOpening) }
        XCTAssertThrowsError(try p.build([at(2, 2), at(3, 2)], storey: 0)) { XCTAssertEqual($0 as? FloorPlan.EditError, .startsAway) }
        XCTAssertThrowsError(try p.build([at(0, 2), at(6.5, 2)], storey: 0)) { XCTAssertEqual($0 as? FloorPlan.EditError, .leavesRoom) }
        XCTAssertThrowsError(try p.build([at(0.08, 0), at(0.08, 4)], storey: 0))
        XCTAssertThrowsError(try p.build([at(0, 1), at(3, 1), at(3, 3), at(1.5, 3), at(1.5, 0.5)], storey: 0), "elle se recoupe")
        XCTAssertThrowsError(try p.build([at(2, 0)], storey: 0)); XCTAssertThrowsError(try p.build([at(2, 0), at(2, 4)], thickness: 3, storey: 0))
        XCTAssertEqual(p, plan, "un refus ne change rien")
    }

    func testWallBetweenTwoRoomsIsOpened() throws {
        var p = plan
        let w = between(p), n = p.neighbours(of: w.id)
        XCTAssertEqual(n.map(\.room.name), ["Chambre"])
        p.add(.light, at: at(6, 2), storey: 0)
        try p.open(w.id, on: XCTUnwrap(n.first).wall)
        inspect(p)
        let one = p.rooms.filter { $0.storey == 0 }
        XCTAssertEqual(one.count, 1); XCTAssertEqual(one[0].name, "Salon"); XCTAssertEqual(one[0].id, salon.id)
        XCTAssertEqual(one[0].area, 8.1 * 4, accuracy: 0.03); XCTAssertEqual(one[0].outline.count, 4, "les murs du haut et du bas n'en font plus qu'un")
        XCTAssertEqual(p.walls(of: one[0].id).count, 4)
        XCTAssertNil(p.openings.first { $0.kind == .door }, "la porte part avec le mur"); XCTAssertEqual(p.openings.count, 3)
        XCTAssertEqual(p.fixtures.first?.room, salon.id)
        p.demolish(try XCTUnwrap(p.works.first?.id))
        XCTAssertEqual(p.rooms, plan.rooms); XCTAssertEqual(p.openings, plan.openings); XCTAssertEqual(p.fixtures.first?.room, plan.rooms[1].id)
    }

    /// Ouvrir, puis recloisonner ailleurs.
    func testWorksFollowOneAnother() throws {
        var p = plan
        let w = between(p)
        try p.open(w.id, on: XCTUnwrap(p.neighbours(of: w.id).first).wall)
        let id = try p.build([at(4, 0), at(4, 4)], storey: 0)
        inspect(p)
        XCTAssertEqual(p.rooms.filter { $0.storey == 0 }.map(\.area).sorted(), [3.964 * 4, 4.064 * 4], accuracy: 0.03)
        // Sans le premier travail, le second n'a plus de sens à la même place, mais le plan reste entier.
        p.demolish(p.works[0].id)
        inspect(p)
        XCTAssertTrue(p.works.isEmpty || p.works.map(\.id) == [id])
    }

    func testPartitionIsMovedAndThickened() throws {
        var p = plan
        let id = try p.build([at(2.4, 0), at(2.4, 4)], storey: 0)
        let small = try XCTUnwrap(p.rooms.first { $0.name == "Salon 2" }), face = try XCTUnwrap(p.walls(of: small.id).first { p.work(of: $0.id)?.id == id })
        try p.push(face.id, by: 0.5)
        inspect(p)
        XCTAssertEqual(try XCTUnwrap(p.rooms.first { $0.id == small.id }).area, small.area + 2, accuracy: 0.01)
        try p.setThickness(face.id, 0.15)
        inspect(p)
        XCTAssertEqual(try XCTUnwrap(p.thickness(of: face.id)), 0.15, accuracy: 1e-9)
        XCTAssertEqual(p.rooms[0].area + p.rooms[1].area, salon.area - 0.6, accuracy: 0.01)
        // Le mur d'origine, coupé en deux par la cloison, bouge d'un bloc.
        let top = try XCTUnwrap(p.walls(of: small.id).first { p.traces.roots[$0.id] != nil || p.isEdited($0.id) && p.work(of: $0.id) == nil })
        let before = p.rooms.filter { $0.storey == 0 }.reduce(0) { $0 + $1.area }
        try p.push(top.id, by: 0.1)
        inspect(p)
        XCTAssertEqual(p.rooms.filter { $0.storey == 0 }.reduce(0) { $0 + $1.area }, before + 0.485, accuracy: 0.02)
    }

    /// Une porte dans la cloison existe des deux côtés, et part avec elle.
    func testDoorInAPartition() throws {
        var p = plan
        let id = try p.build([at(2.4, 0), at(2.4, 4)], storey: 0), face = try XCTUnwrap(p.walls.first { p.work(of: $0.id)?.id == id })
        let door = try p.place(.init(wall: face.id, kind: .door, along: 1, width: 0.8, sill: 0, height: 2.04))
        inspect(p)
        XCTAssertEqual(p.openings.count, plan.openings.count + 2); XCTAssertNotNil(p.counterpart(of: door))
        let hole = try XCTUnwrap(p.openings.first { $0.wall.flatMap { p.work(of: $0) }?.id == id && $0.room == salon.id }), middle = (hole.start + hole.end) / 2
        XCTAssertThrowsError(try p.build([middle, middle + V2(1.5, 0)], storey: 0)) { XCTAssertEqual($0 as? FloorPlan.EditError, .hidesOpening) }
        p.demolish(id)
        XCTAssertEqual(p.openings, plan.openings)
    }

    /// La mesure au mètre règle toujours tout le plan, cloison comprise ; un mur coupé, lui, ne peut plus servir.
    func testTapeStillWorksAfterAPartition() throws {
        var p = plan
        let id = try p.build([at(2.4, 0), at(2.4, 4)], storey: 0)
        let far = try XCTUnwrap(p.walls(of: p.rooms.first { $0.name == "Chambre" }!.id).first { !p.isEdited($0.id) && $0.length > 3.5 })
        let area = p.area
        try p.check(far.id, actual: far.length * 1.01)
        inspect(p)
        XCTAssertGreaterThan(p.area, area * 1.005)
        let face = try XCTUnwrap(p.walls.first { p.work(of: $0.id)?.id == id })
        XCTAssertThrowsError(try p.check(face.id, actual: 4)) { XCTAssertEqual($0 as? FloorPlan.EditError, .remade) }
        // Le nom d'une pièce née d'une cloison se garde.
        p.rename(try XCTUnwrap(p.rooms.first { $0.name == "Salon 2" }).id, to: "Bureau")
        let again = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(again, p); XCTAssertTrue(again.rooms.contains { $0.name == "Bureau" })
    }

    /// Les retouches gardées par la version d'avant se relisent : aucune ne doit se perdre.
    func testOlderEditsAreStillRead() throws {
        var p = plan
        try p.push(between(p).id, by: 0.2)
        p.add(.socket, at: at(1, 0), storey: 0)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p.edits)) as? [String: Any])
        for k in ["works", "names", "routes"] { XCTAssertNotNil(json.removeValue(forKey: k), k) }
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.Edits.self, from: JSONSerialization.data(withJSONObject: json)), p.edits)
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.Edits.self, from: Data("{}".utf8)), FloorPlan.Edits())
    }

    /// Sous les combles, chaque moitié garde la hauteur de son propre plafond.
    func testCeilingIsSharedByBothSides() throws {
        var p = plan
        let attic = plan.rooms[2], low = attic.outline.reduce(attic.outline[0], pointwiseMin), high = attic.outline.reduce(attic.outline[0], pointwiseMax), before = try XCTUnwrap(plan.headroom(of: attic.id))
        try p.build([V2(low.x, low.y + 1.2), V2(high.x, low.y + 1.2)], storey: 1)
        inspect(p)
        let parts = p.rooms.filter { $0.storey == 1 }
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.reduce(0) { $0 + (p.headroom(of: $1.id)?.low ?? 0) }, before.low, accuracy: 0.3)
        func volume(_ q: FloorPlan) -> Double { q.rooms.reduce(0) { $0 + q.volume(of: $1) } }
        XCTAssertEqual(volume(p), volume(plan), accuracy: volume(plan) * 0.03)
    }

    /// Des cloisons tirées au hasard, l'une après l'autre : acceptées, elles laissent un plan juste ; refusées, elles ne changent rien.
    func testRandomPartitionsNeverBreakThePlan() throws {
        var seed = UInt64(42)
        func random(_ a: Double, _ b: Double) -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return a + (b - a) * Double(seed >> 33) / Double(1 << 31) }
        var made = 0, refused: [String: Int] = [:]
        for round in 0..<60 {
            var p = plan
            for _ in 0..<5 {
                let r = p.rooms.filter { $0.storey == 0 }[Int(random(0, Double(p.rooms.filter { $0.storey == 0 }.count) - 0.01))], w = p.walls(of: r.id)[Int(random(0, Double(p.walls(of: r.id).count) - 0.01))]
                var line = [w.start + (w.end - w.start) * random(0, 1)]
                let low = r.outline.reduce(r.outline[0], pointwiseMin), high = r.outline.reduce(r.outline[0], pointwiseMax)
                for _ in 0..<Int(random(1, 3.99)) { line.append(V2(random(low.x - 0.2, high.x + 0.2), random(low.y - 0.2, high.y + 0.2))) }
                let before = p, thickness = random(0.05, 0.25)
                do {
                    let id = try p.build(line, thickness: thickness, storey: 0)
                    made += 1
                    let lost = before.area - p.area
                    XCTAssertTrue(lost > 0 && lost < 0.26 * 30, "tour \(round)")
                    inspect(p, "tour \(round)")
                    var q = p
                    q.demolish(id)
                    XCTAssertEqual(q.rooms, before.rooms, "tour \(round)"); XCTAssertEqual(q.walls, before.walls, "tour \(round)")
                } catch { XCTAssertEqual(p, before, "tour \(round)"); refused["\(error)", default: 0] += 1 }
            }
        }
        XCTAssertGreaterThan(made, 60, "presque tout est refusé : \(refused)")
        print("cloisons au hasard : \(made) posées, refus \(refused)")
    }
}

final class RouteTests: XCTestCase {
    private let plan = FloorPlan.example
    private func at(_ x: Double, _ y: Double) -> V2 { plan.rooms[0].outline.reduce(plan.rooms[0].outline[0], pointwiseMin) + V2(x, y) }

    /// Tableau à 1,80 m, prise à 30 cm, passage au plafond : l'horizontale, plus deux descentes.
    func testLengthCountsClimbsToFixtures() throws {
        var p = plan
        let panel = try XCTUnwrap(p.add(.panel, at: at(0, 2), storey: 0)), socket = try XCTUnwrap(p.add(.socket, at: at(3, 4), storey: 0))
        p.set(panel, height: 1.8); p.set(socket, height: 0.3)
        let id = try XCTUnwrap(p.lay(.electricity, along: [at(0.1, 2.05), at(3.05, 2.1), at(3, 3.95)], storey: 0)), r = try XCTUnwrap(p.routes.first)
        XCTAssertEqual(r.id, id); XCTAssertEqual(r.height, p.rooms[0].height, accuracy: 0.01)
        let l = p.run(of: r)
        XCTAssertEqual(l.flat, 5, accuracy: 0.12); XCTAssertEqual(l.vertical, (2.5 - 1.8) + (2.5 - 0.3), accuracy: 0.02)
        XCTAssertEqual(p.title(route: r), "Électricité : \(FloorPlan.Fixture.Kind.panel.title) → \(FloorPlan.Fixture.Kind.socket.title)")
        // D'équerre : le premier coin est à la hauteur du tableau.
        XCTAssertEqual(p.path(of: r)[0].y, p.path(of: r)[1].y, accuracy: 1e-9)
        p.set(route: id, height: 0)
        XCTAssertEqual(p.run(of: p.routes[0]).vertical, 2.1, accuracy: 0.01)
        XCTAssertEqual(p.supplies.first?.ordered ?? 0, p.run(of: p.routes[0]).total * 1.1, accuracy: 1e-9)
        // La prise déplacée emmène le bout du trajet.
        p.move(socket, to: at(4, 4))
        XCTAssertEqual(p.path(of: p.routes[0])[2], p.fixtures.first { $0.id == socket }?.position)
        XCTAssertEqual(p.route(at: at(1.5, 2.1), storey: 0, reach: 0.3), id); XCTAssertNil(p.route(at: at(1.5, 3.5), storey: 0, reach: 0.3))
        XCTAssertTrue(p.csv.contains("Trajets;Nombre")); XCTAssertTrue(p.dxf.contains("RESEAUX"))
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p)), p)
        p.remove(route: id)
        XCTAssertTrue(p.routes.isEmpty); XCTAssertNil(p.lay(.cold, along: [at(1, 1)], storey: 0)); XCTAssertNil(p.lay(.cold, along: [at(1, 1), at(1, 1.01)], storey: 0))
    }
    /// Un équipement desservi en passant : on descend et on remonte.
    func testMiddleFixtureCountsTwice() throws {
        var p = plan
        let a = try XCTUnwrap(p.add(.socket, at: at(2, 0), storey: 0))
        p.set(a, height: 0.4)
        p.lay(.electricity, along: [at(0.5, 0.1), at(2, 0.05), at(4, 0.1)], storey: 0)
        XCTAssertEqual(p.run(of: p.routes[0]).vertical, 2 * (2.5 - 0.4), accuracy: 0.02)
    }
}
