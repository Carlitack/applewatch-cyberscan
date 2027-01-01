import Foundation
@testable import Survey
import WatchBridge
import XCTest

final class SurveyTests: XCTestCase {
    // MARK: Plan

    func testARealDoorWidthChangesOnlyTheDoor() throws {
        var p = FloorPlan.example
        let before = p, door = try XCTUnwrap(p.openings.first { $0.kind == .door })
        try p.check(door.id, actual: 0.83)
        let now = try XCTUnwrap(p.openings.first { $0.id == door.id })
        XCTAssertEqual(now.width, 0.83, accuracy: 1e-9)
        XCTAssertEqual(norm((now.start + now.end) / 2 - (door.start + door.end) / 2), 0, accuracy: 1e-9)
        XCTAssertLessThan(p.margin(opening: now), before.margin(opening: door))
        XCTAssertEqual(p.walls, before.walls); XCTAssertEqual(p.area, before.area)
        XCTAssertFalse(p.isScaled); XCTAssertNil(p.observedBias)
        XCTAssertEqual(p.title(of: door.id), "Porte, Salon")
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p)), p)
        XCTAssertThrowsError(try p.check(door.id, actual: 83))
        // Le plan entier peut ensuite changer d'échelle : la porte garde sa vraie largeur.
        try p.check(p.walls[0].id, actual: p.walls[0].length * 1.02)
        XCTAssertEqual(try XCTUnwrap(p.openings.first { $0.id == door.id }).width, 0.83, accuracy: 1e-9); XCTAssertTrue(p.isScaled)
        p.removeChecks()
        XCTAssertEqual(p, before)
    }

    func testDefectsReadInPlainWordsAndHolesAreSeenFromTheRoom() throws {
        let p = FloorPlan.example, salon = try XCTUnwrap(p.rooms.first), walls = p.walls(of: salon.id)
        // Mur du haut, regardé depuis la pièce : fenêtre de 1,40 m dont le bord gauche est à 0,80 m, à 0,90 m du sol.
        let window = try XCTUnwrap(p.openings.first { $0.kind == .window && $0.room == salon.id }), h = try XCTUnwrap(p.holes(in: XCTUnwrap(window.wall)).first)
        XCTAssertEqual(h.low.x, 0.8, accuracy: 0.02); XCTAssertEqual(h.high.x, 2.2, accuracy: 0.02)
        XCTAssertEqual(h.low.y, 0.9, accuracy: 0.02); XCTAssertEqual(h.high.y, 2.1, accuracy: 0.02)
        // Mur de droite, en lui faisant face : la porte est à droite du milieu.
        let door = try XCTUnwrap(p.openings.first { $0.kind == .door }), d = try XCTUnwrap(p.holes(in: XCTUnwrap(door.wall)).first)
        XCTAssertEqual((d.low.x + d.high.x) / 2, 2.5, accuracy: 0.02)

        // Bosse de 18 mm au sommet ; le lissage sur 30 cm en rabote un.
        let flawed = walls.filter { !p.flaws(of: $0.id).isEmpty }
        XCTAssertEqual(flawed.count, 1)
        XCTAssertEqual(p.flaws(of: flawed[0].id), ["Bosse de 17 mm", "Penché de 4 cm vers la pièce"])
        XCTAssertEqual(p.flaws(of: salon.id).count, 1); XCTAssertTrue(p.flaws(of: salon.id)[0].hasPrefix("Creux de 1"), p.flaws(of: salon.id)[0])
        XCTAssertTrue(p.csv.contains("\"Bosse de 17 mm, Penché de 4 cm vers la pièce\""), p.csv)
        XCTAssertTrue(p.sheet.contains { $0.title == "Vraies mesures" && $0.value == "aucune" })
        XCTAssertEqual(Set(p.sheet.map(\.id)).count, p.sheet.count)
    }

    func testExampleBuildingIsStraightenedAndMeasured() throws {
        let p = FloorPlan.example
        XCTAssertEqual(p.rooms.map(\.name), ["Salon", "Chambre", "Pièce 1"])
        XCTAssertEqual(p.storeys, [0, 1])
        for (i, r) in p.rooms.enumerated() {
            let area = [20.0, 12, 12][i], perimeter = [18.0, 14, 14][i]
            XCTAssertEqual(r.area, area, accuracy: 1e-6, r.name)
            XCTAssertEqual(r.perimeter, perimeter, accuracy: 1e-6, r.name)
            XCTAssertEqual(r.height, 2.5, accuracy: 1e-9)
            XCTAssertEqual(r.volume, area * 2.5, accuracy: 1e-6)
            XCTAssertTrue(r.isComplete)
        }
        XCTAssertEqual(p.area, 44, accuracy: 1e-6)
        // Le bâtiment était tourné de 20° : tous les murs sont maintenant horizontaux ou verticaux.
        for w in p.walls { XCTAssertLessThan(min(abs(w.end.x - w.start.x), abs(w.end.y - w.start.y)), 1e-6) }
        // Coin haut gauche et sol du bas à zéro, étage 2,8 m plus haut.
        XCTAssertEqual(p.bounds(storey: 0).min.x, 0, accuracy: 1e-6)
        XCTAssertEqual(p.bounds(storey: 0).min.y, 0, accuracy: 1e-6)
        XCTAssertEqual(p.rooms[0].base, 0, accuracy: 1e-9)
        XCTAssertEqual(p.rooms[2].base, 2.8, accuracy: 1e-9)
        let climb = try XCTUnwrap(p.climb(to: 1))
        XCTAssertEqual(climb.scan, 2.8, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(climb.barometer), 2.85, accuracy: 1e-9)
        XCTAssertNil(p.climb(to: 0))
    }

    /// Une note dictée pendant le scan est dans le repère de l'iPhone : elle doit tomber au bon endroit du plan.
    func testNoteTakenWhileScanningLandsInItsRoom() throws {
        let p = FloorPlan.example, m = try XCTUnwrap(p.mount), c = cos(m.turn), s = sin(m.turn)
        for r in p.rooms {
            // Le même endroit, remis dans le repère de l'appareil.
            let q = V3(r.center.x, r.center.y, r.base + 1.2), x = q.x + m.corner.x, z = q.y + m.corner.z, seen = V3(x * c + z * s, q.z + m.corner.y, -x * s + z * c)
            XCTAssertLessThan(norm(m.spot(seen) - q), 1e-9)
            let n = try XCTUnwrap(p.pinned(seen: seen))
            XCTAssertEqual(p.room(of: n)?.id, r.id); XCTAssertEqual(n.storey, r.storey); XCTAssertEqual(n.place.z, 1.2, accuracy: 1e-9)
        }
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p)).mount, m)
        XCTAssertNil(FloorPlan(scans: []).pinned(seen: .zero))
    }

    func testOpeningsKeepTheirSizeAndSill() throws {
        let p = FloorPlan.example, door = try XCTUnwrap(p.openings.first { $0.kind == .door })
        XCTAssertEqual(door.width, 0.9, accuracy: 1e-6)
        XCTAssertEqual(door.height, 2.04, accuracy: 1e-6)
        XCTAssertEqual(door.base, 0, accuracy: 1e-6)
        let window = try XCTUnwrap(p.openings.first { $0.kind == .window })
        XCTAssertEqual(window.base, 0.9, accuracy: 1e-6)
        XCTAssertTrue(p.walls.contains { $0.id == window.wall })
    }

    /// Pièce en L, murs donnés dans le désordre et à l'envers, avec des trous de 4 cm aux coins.
    func testOutlineOfShuffledWallsWithGaps() {
        let c = [V2(0, 0), V2(5, 0), V2(5, 2), V2(2, 2), V2(2, 4), V2(0, 4)], room = UUID()
        var walls = c.indices.map { i -> FloorPlan.Wall in
            let a = c[i], b = c[(i + 1) % c.count], u = (b - a) / norm(b - a) * 0.04
            return i % 2 == 0 ? wall(a + u, b - u, room) : wall(b - u, a + u, room)
        }
        walls = [3, 0, 5, 2, 4, 1].map { walls[$0] }
        let o = FloorPlan.outline(walls)
        XCTAssertTrue(o.isClosed)
        XCTAssertEqual(abs(Polygon.signedArea(o.points)), 14, accuracy: 1e-9)
        XCTAssertEqual(Polygon.perimeter(o.points), 18, accuracy: 1e-9)
        // Un mur manque : la surface existe encore, mais elle est signalée comme approchée.
        XCTAssertFalse(FloorPlan.outline(Array(walls.dropLast())).isClosed)
        XCTAssertTrue(FloorPlan.outline(Array(walls.prefix(2))).points.isEmpty)
    }
    private func wall(_ a: V2, _ b: V2, _ room: UUID) -> FloorPlan.Wall { .init(id: UUID(), room: room, start: a, end: b, base: 0, height: 2.5, storey: 0, isSure: true, isCurved: false) }

    func testRoomNameStaysInsideAnLShapedRoom() {
        let c = [V2(0, 0), V2(6, 0), V2(6, 1), V2(1, 1), V2(1, 6), V2(0, 6)]
        XCTAssertFalse(Polygon.contains(c, Polygon.centroid(c)))
        let r = FloorPlan.Room(id: UUID(), name: "L", outline: c, base: 0, height: 2, storey: 0, isComplete: true, altitude: nil)
        XCTAssertTrue(Polygon.contains(c, r.center))
        XCTAssertEqual(r.area, 11, accuracy: 1e-9)
    }

    func testEmptyScanIsHarmless() {
        for p in [FloorPlan(scans: []), FloorPlan(scans: [RoomScan(name: nil, surfaces: [], objects: [])])] {
            XCTAssertEqual(p.area, 0)
            XCTAssertTrue(p.dxf.hasSuffix("0\nEOF\n"))
            XCTAssertFalse(p.csv.isEmpty)
            XCTAssertFalse(p.dxf.contains("nan"))
            XCTAssertTrue(Mesh(p).triangles.isEmpty)
        }
    }

    func testDetectedFloorIsTrustedUnlessItContradictsTheWalls() {
        let up = V3(0, 1, 0), x = V3(1, 0, 0), z = V3(0, 0, 1)
        func room(floor corners: [V3]) -> FloorPlan {
            let walls = [(V3(2, 1.2, 0), x, 4.0), (V3(4, 1.2, 1.5), z, 3), (V3(2, 1.2, 3), x, 4), (V3(0, 1.2, 1.5), z, 3)].map { RoomScan.Surface(kind: .wall, pose: Pose(x: $0.1, y: up, z: cross($0.1, up), center: $0.0), width: $0.2, height: 2.4) }
            return FloorPlan(scans: [RoomScan(name: "A", surfaces: walls + [.init(kind: .floor, pose: Pose(x: x, y: -z, z: up, center: V3(2, 0, 1.5)), width: 4, height: 3, corners: corners)], objects: [])])
        }
        XCTAssertEqual(room(floor: []).area, 12, accuracy: 1e-9)
        // Un angle coupé, que les murs n'ont pas vu.
        XCTAssertEqual(room(floor: [V3(-2, -1.5, 0), V3(2, -1.5, 0), V3(2, 0.5, 0), V3(1, 1.5, 0), V3(-2, 1.5, 0)]).area, 11.5, accuracy: 1e-9)
        // Contour aplati ou minuscule : les murs l'emportent.
        XCTAssertEqual(room(floor: [V3(-2, 0, -1.5), V3(2, 0, -1.5), V3(2, 0, 1.5)]).area, 12, accuracy: 1e-9)
        XCTAssertEqual(room(floor: [V3(0, 0, 0), V3(1, 0, 0), V3(1, 1, 0)]).area, 12, accuracy: 1e-9)
    }

    // MARK: Rangement

    func testArchiveKeepsRenamesAndDeletes() throws {
        let folder = URL.temporaryDirectory.appending(path: "plans-\(UUID())"), a = SurveyArchive(directory: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(try a.load(), [])
        var old = Building(name: "Ancien", createdAt: Date(timeIntervalSince1970: 1000), plan: .example), new = Building(name: "Neuf", createdAt: Date(timeIntervalSince1970: 2000), plan: .example)
        try a.save(old); try a.save(new)
        old.name = "Grange"; new.plan.rename(new.plan.rooms[0].id, to: "Atelier")
        try a.save(old); try a.save(new)
        XCTAssertEqual(try a.load(), [new, old])
        XCTAssertFalse(a.hasModel(new.id))
        try Data("usdz".utf8).write(to: a.model(new.id))
        XCTAssertTrue(a.hasModel(new.id))
        // Un fichier abîmé ne cache pas les autres plans.
        try Data("{".utf8).write(to: folder.appending(path: old.id.uuidString).appending(path: "plan.json"))
        XCTAssertEqual(try a.load(), [new])
        try a.delete(new.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.model(new.id).path))
        let kept = [KeptMeasure(name: "Porte", date: Date(timeIntervalSince1970: 5), measure: Measure(kind: .distance, value: 0.83, margin: 0.02))]
        XCTAssertEqual(try a.measures(), [])
        try a.save(kept)
        XCTAssertEqual(try a.measures(), kept)
        XCTAssertEqual(try a.load(), [])
    }

    // MARK: Vraies mesures

    func testOneRealLengthAdjustsTheWholePlan() throws {
        var p = FloorPlan.example
        let before = p, id = p.walls[0].id, other = p.walls[4].id
        try p.check(id, actual: 5.1)
        XCTAssertEqual(p.walls[0].length, 5.1, accuracy: 0.003)
        // L'erreur vient surtout de l'échelle : le reste du bâtiment suit, un peu moins.
        XCTAssertGreaterThan(p.bias.scale, 0.01)
        XCTAssertLessThan(p.bias.scale, 0.02)
        XCTAssertGreaterThan(p.rooms[1].area, 12 * 1.02)
        XCTAssertGreaterThan(p.rooms[0].height, 2.52)
        for r in p.rooms { for w in p.walls(of: r.id) { XCTAssertTrue(r.outline.contains { distance($0, w.start) < 1e-9 }, "un coin ouvert dans \(r.name)") } }
        // Tout devient plus sûr, le mur mesuré plus que les autres.
        XCTAssertLessThan(p.margin(wall: id), 0.01)
        XCTAssertLessThan(p.margin(wall: other), before.margin(wall: other))
        XCTAssertLessThan(p.areaMargin, before.areaMargin)
        let c = try XCTUnwrap(p.checks.first)
        XCTAssertEqual(c.measured, 5, accuracy: 1e-9)
        XCTAssertLessThan(abs(c.gap), 0.003)
        XCTAssertEqual(p.title(of: c.target), "Mur 1, Salon")
        XCTAssertEqual(p.title(of: p.rooms[1].id), "Hauteur, Chambre")
        // Remesurer le même mur remplace la mesure ; l'effacer rend le plan d'origine.
        try p.check(id, actual: 4.95)
        XCTAssertEqual(p.checks.count, 1)
        XCTAssertEqual(p.walls[0].length, 4.95, accuracy: 0.003)
        p.removeChecks()
        XCTAssertEqual(p, before)
    }
    func testHeightAndWallTogetherFixTheScale() throws {
        var one = FloorPlan.example, two = one
        try one.check(one.walls[0].id, actual: 5.05)
        try two.check(two.walls[0].id, actual: 5.05)
        try two.check(two.rooms[0].id, actual: 2.525)
        XCTAssertEqual(two.bias.scale, 0.01, accuracy: 0.002)
        XCTAssertLessThan(two.bias.sigma, one.bias.sigma)
    }
    func testWrongRealLengthIsReported() throws {
        var p = FloorPlan.example
        try p.check(p.walls[0].id, actual: 5.02)
        XCTAssertFalse(p.checks[0].isDoubtful)
        try p.check(p.walls[2].id, actual: 5.62)
        XCTAssertTrue(p.checks.contains { $0.isDoubtful })
    }
    func testAbsurdLengthIsRefusedAndChangesNothing() {
        var p = FloorPlan.example
        let before = p
        for bad in [500, 0, -5, 6.5, .nan, .infinity] {
            XCTAssertThrowsError(try p.check(p.walls[0].id, actual: bad)) { XCTAssertTrue($0.localizedDescription.contains("5,00 m"), $0.localizedDescription) }
        }
        XCTAssertEqual(p, before)
    }
    /// Plan enregistré par une version déjà installée : il s'ouvre, à l'échelle qu'il avait.
    func testPlansFromOlderVersionsStillOpen() throws {
        let p = try JSONDecoder().decode(FloorPlan.self, from: Data(Self.old.utf8))
        XCTAssertEqual(p.rooms.map(\.name), ["Bureau"])
        XCTAssertEqual(p.walls[0].length, 4.04, accuracy: 1e-4)
        XCTAssertEqual(p.area, 4.04 * 3.03, accuracy: 1e-3)
        // Déjà à l'échelle : plus sûr que le même plan sans vraie mesure.
        let raw = FloorPlan.example
        XCTAssertLessThan(p.margin(wall: p.walls[0].id), raw.margin(wall: raw.walls[0].id))
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p)), p)
    }
    private static let old = #"{"items":[],"openings":[],"reference":{"actual":4.04,"date":-978306200,"measured":4},"rooms":[{"base":0,"height":2.525,"id":"6E89FCC4-6AC8-4EB5-9458-A738FB0A82F7","isComplete":true,"name":"Bureau","outline":[[4.04,0.0],[4.04,3.03],[0.0,3.03],[0.0,0]],"storey":0}],"scale":1.01,"walls":[{"base":0,"end":[4.04,0.0],"height":2.525,"id":"67DD6E13-29CF-461B-8906-B21DC7DEACF9","isCurved":false,"isSure":true,"room":"6E89FCC4-6AC8-4EB5-9458-A738FB0A82F7","start":[0.0,0],"storey":0},{"base":0,"end":[4.04,3.03],"height":2.525,"id":"353EE9DE-252D-4B8C-AD0B-02078F01D11F","isCurved":false,"isSure":true,"room":"6E89FCC4-6AC8-4EB5-9458-A738FB0A82F7","start":[4.04,0.0],"storey":0},{"base":0,"end":[0,3.03],"height":2.525,"id":"E81409C9-3BE3-4AC6-97F3-B2A0EE84496D","isCurved":false,"isSure":true,"room":"6E89FCC4-6AC8-4EB5-9458-A738FB0A82F7","start":[4.04,3.03],"storey":0},{"base":0,"end":[0.0,0],"height":2.525,"id":"BDDA0442-99DE-4F1F-92A8-C77CD1F69A8C","isCurved":false,"isSure":true,"room":"6E89FCC4-6AC8-4EB5-9458-A738FB0A82F7","start":[0,3.03],"storey":0}]}"#
    func testPhoneLearnsItsScale() {
        XCTAssertEqual(Bias.learned([]), .unknown)
        let one = Bias.learned([Bias(scale: 0.008, sigma: 0.002)]), three = Bias.learned([0.007, 0.008, 0.009].map { Bias(scale: $0, sigma: 0.002) })
        XCTAssertEqual(one.scale, 0.008, accuracy: 1e-12)
        XCTAssertEqual(three.scale, 0.008, accuracy: 1e-12)
        XCTAssertLessThan(one.sigma, Bias.unknown.sigma)
        XCTAssertLessThan(three.sigma, one.sigma)
        XCTAssertGreaterThan(three.sigma, 0.004)
    }

    // MARK: Volume

    func testMeshCutsOpeningsOutOfWalls() throws {
        let p = FloorPlan.example, m = Mesh(p)
        func area(_ part: Mesh.Part) -> Double {
            let t = m.triangles[part] ?? []
            return stride(from: 0, to: t.count, by: 3).reduce(0) { $0 + norm(cross(t[$1 + 1] - t[$1], t[$1 + 2] - t[$1])) / 2 }
        }
        let doors = 0.9 * 2.04, windows = 1.4 * 1.2 + 1.2 * 1.2, passage = 1 * 2.1
        XCTAssertEqual(area(.floors), 44, accuracy: 1e-6)
        XCTAssertEqual(area(.walls), (18 + 14 + 14) * 2.5 - doors - windows - passage, accuracy: 1e-6)
        XCTAssertEqual(area(.doors), doors, accuracy: 1e-6)
        XCTAssertEqual(area(.windows), windows, accuracy: 1e-6)
        XCTAssertEqual(area(.items), 2 * (1.6 * 0.9 + 1.6 * 0.74 + 0.9 * 0.74), accuracy: 1e-6)
        XCTAssertLessThan(norm(m.bounds.min), 1e-6)
        XCTAssertLessThan(norm(m.bounds.max - V3(8.1, 5.3, 4)), 1e-6)
        XCTAssertEqual(try XCTUnwrap(Mesh(p, storey: 1).triangles[.floors]).count, 6)
    }
    func testObjFacesPointToExistingVertices() {
        let lines = Mesh(.example).obj.split(separator: "\n"), n = lines.count { $0.hasPrefix("v ") }, faces = lines.filter { $0.hasPrefix("f ") }
        XCTAssertEqual(faces.count * 3, n)
        XCTAssertEqual(faces.flatMap { $0.split(separator: " ").dropFirst().compactMap { Int($0) } }, Array(1...n))
        XCTAssertFalse(lines.contains { $0.contains("nan") || $0.contains(",0") })
    }

    // MARK: Exports

    func testDXFIsWellFormed() {
        var p = FloorPlan.example
        p.rename(p.rooms[0].id, to: "Séjour\n0\nEOF")
        let rows = p.dxf.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        // Une suite de paires « code, valeur » : un nom de pièce ne doit pas pouvoir en ajouter.
        XCTAssertEqual(rows.count % 2, 0)
        let pairs = stride(from: 0, to: rows.count, by: 2).map { (Int(rows[$0]), String(rows[$0 + 1])) }
        XCTAssertFalse(pairs.contains { $0.0 == nil })
        XCTAssertEqual(pairs.count { $0.0 == 0 && $0.1 == "SECTION" }, pairs.count { $0.0 == 0 && $0.1 == "ENDSEC" })
        XCTAssertEqual(pairs.last?.1, "EOF")
        XCTAssertEqual(pairs.count { $0.0 == 0 && $0.1 == "EOF" }, 1)
        XCTAssertEqual(pairs.count { $0.0 == 0 && $0.1 == "LINE" }, 12 + 4 + 4 + 4, "murs, ouvertures, table, épaisseur de la cloison")
        XCTAssertTrue(p.dxf.allSatisfy(\.isASCII))
        XCTAssertTrue(pairs.contains { $0.0 == 1 && $0.1.hasPrefix("Sejour") && $0.1.hasSuffix("20,0 m2") })
    }
    func testCSVIsReadableByAFrenchSpreadsheet() {
        var p = FloorPlan.example
        p.rename(p.rooms[0].id, to: "=1+1;\"x\"")
        XCTAssertTrue(p.csv.contains("1;\"'=1+1;\"\"x\"\"\";20,00;18,00;2,50;50,00;oui"), p.csv)
        XCTAssertTrue(p.csv.contains("Mur 1;5,000;2,500;0,147"))
    }
    func testLabelsAreInsideTheirRoomAndUpright() {
        let p = FloorPlan.example
        for w in p.walls {
            let l = p.label(for: w, offset: 0.3), room = p.rooms.first { $0.id == w.room }!
            XCTAssertTrue(Polygon.contains(room.outline, l.position))
            XCTAssertTrue(-Double.pi / 2 - 1e-6...Double.pi / 2 + 1e-6 ~= l.angle)
        }
    }
    func testPlanSurvivesStorage() throws {
        var p = FloorPlan.example
        try p.check(p.walls[2].id, actual: 5.05, at: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p)), p)
    }
    func testRenameIgnoresEmptyNames() {
        var p = FloorPlan.example
        p.rename(p.rooms[0].id, to: "  ")
        XCTAssertEqual(p.rooms[0].name, "Salon")
        p.rename(p.rooms[0].id, to: " Cuisine ")
        XCTAssertEqual(p.rooms[0].name, "Cuisine")
    }

    // MARK: Mètre

    private func shot(_ x: Double, _ y: Double, _ z: Double, spread: Double = 0, range: Double = 1) -> Shot { Shot(position: V3(x, y, z), spread: spread, range: range) }

    func testMeasuresOfKnownShapes() throws {
        XCTAssertEqual(try XCTUnwrap(Measure(.distance, [shot(0, 0, 0), shot(3, 4, 12)])).value, 13, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(Measure(.height, [shot(5, 2.4, 1), shot(0, 0, 0)])).value, 2.4, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(Measure(.angle, [shot(1, 0, 0), shot(0, 0, 0), shot(0, 0, 2)])).value, 90, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(Measure(.angle, [shot(1, 0, 0), shot(0, 0, 0), shot(-1, 0, 0)])).value, 180, accuracy: 1e-9)
        // Un L sur un mur vertical, puis sur un plan incliné à 45°.
        let l = [(0, 0), (4, 0), (4, 1), (1, 1), (1, 3), (0, 3)].map { (Double($0.0), Double($0.1)) }
        XCTAssertEqual(try XCTUnwrap(Measure(.area, l.map { shot($0.0, $0.1, 7) })).value, 6, accuracy: 1e-9)
        let k = 0.5.squareRoot()
        XCTAssertEqual(try XCTUnwrap(Measure(.area, l.map { shot($0.0, $0.1 * k, $0.1 * k) })).value, 6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(Measure(.volume, [shot(0, 0, 0), shot(2, 0, 0), shot(2, 0, 3), shot(0, 0, 3), shot(1, 0.5, 9)])).value, 3, accuracy: 1e-9)
        XCTAssertNil(Measure(.area, [shot(0, 0, 0), shot(1, 0, 0)]))
        XCTAssertNil(Measure(.volume, [shot(0, 0, 0), shot(1, 0, 0), shot(2, 0, 0), shot(0, 1, 0)]))
        // Quatre coins de la base, sans point du dessus : pas encore un volume.
        XCTAssertNil(Measure(.volume, [shot(0, 0, 0), shot(2, 0, 0), shot(2, 0, 3), shot(0, 0.001, 3)]))
        XCTAssertNil(Measure(.angle, [shot(0, 0, 0), shot(0, 0, 0), shot(1, 0, 0)]))
    }

    func testDiameterOfATrunk() throws {
        // Un tronc de 42 cm vu d'un seul côté, visé à la main : les points montent et descendent de quelques centimètres.
        let half = [-1.1, -0.4, 0.3, 1.0].enumerated().map { i, a in shot(2 + 0.21 * sin(a), 1.3 + [0.02, -0.03, 0.01, 0.0][i], -3 + 0.21 * cos(a)) }
        XCTAssertEqual(try XCTUnwrap(Measure(.diameter, half)).value, 0.42, accuracy: 1e-9)
        // L'ordre des points ne compte pas ; une roue contre un mur se mesure aussi.
        XCTAssertEqual(try XCTUnwrap(Measure(.diameter, [half[2], half[0], half[3], half[1]])).value, 0.42, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(Measure(.diameter, [shot(0.3, 1, 5), shot(0, 1.3, 5), shot(-0.3, 1, 5)])).value, 0.6, accuracy: 1e-9)
        XCTAssertNil(Measure(.diameter, [shot(0, 1, 0), shot(1, 1, 0), shot(2, 1, 0)]), "alignés")
        XCTAssertNil(Measure(.diameter, [shot(0, 1, 0), shot(1, 1, 0)]))
        // Vu d'un seul côté, la marge est bien plus grande que pour des points tout autour.
        let round = (0..<4).map { shot(0.21 * sin(Double($0) * 1.57), 1.3, 0.21 * cos(Double($0) * 1.57)) }
        XCTAssertGreaterThan(try XCTUnwrap(Measure(.diameter, half)).margin, try XCTUnwrap(Measure(.diameter, round)).margin * 1.5)
        XCTAssertEqual(MeasureKind.diameter.short, "Rond")
    }

    /// La marge annoncée est comparée à la dispersion réelle de mesures bruitées.
    func testMarginMatchesSimulatedNoise() throws {
        var g = SystemRandomNumberGenerator()
        func gauss() -> Double { (-2 * log(Double.random(in: 1e-12..<1, using: &g))).squareRoot() * cos(2 * .pi * Double.random(in: 0..<1, using: &g)) }
        let cases: [(MeasureKind, [V3])] = [
            (.distance, [V3(0, 0, 0), V3(3, 1, 0)]), (.height, [V3(0, 0, 0), V3(1, 2.5, 0)]), (.angle, [V3(2, 0, 0), V3(0, 0, 0), V3(1, 0, 2)]),
            (.area, [V3(0, 0, 0), V3(4, 0, 0), V3(4, 3, 0), V3(0, 3, 0)]), (.volume, [V3(0, 0, 0), V3(2, 0, 0), V3(2, 0, 1), V3(0, 0, 1), V3(1, 1, 0.5)]),
            (.diameter, (0..<5).map { V3(cos(Double($0) * 1.2) * 0.6, 1.3, sin(Double($0) * 1.2) * 0.6) }),
        ]
        for (kind, points) in cases {
            let range = 2.0, sigma = shot(0, 0, 0, range: range).error
            let exact = try XCTUnwrap(Measure(kind, points.map { Shot(position: $0, spread: 0, range: range) }))
            let runs = 4000, v = (0..<runs).compactMap { _ in Measure(kind, points.map { Shot(position: $0 + V3(gauss(), gauss(), gauss()) * sigma, spread: 0, range: range) })?.value }
            let mean = v.reduce(0, +) / Double(v.count), sd = (v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(v.count)).squareRoot()
            XCTAssertEqual(exact.margin / sd, 1, accuracy: 0.35, "\(kind) : annoncé \(exact.margin), observé \(sd)")
        }
    }

    func testShotIgnoresOutliersAndReportsSpread() throws {
        let samples = (0..<9).map { V3(1 + Double($0 % 3 - 1) * 0.002, 0, -2) } + [V3(1, 0, -9)], s = try XCTUnwrap(Shot(samples: samples, camera: .zero))
        XCTAssertEqual(s.position.z, -2, accuracy: 1e-12)
        XCTAssertEqual(s.position.x, 1, accuracy: 0.002)
        XCTAssertEqual(s.range, 5.0.squareRoot(), accuracy: 1e-3)
        XCTAssertGreaterThan(s.error, 0.01 * s.range)
        XCTAssertNil(Shot(samples: [V3(0, 0, 0)], camera: .zero))
    }
    func testDepthPixelBecomesWorldPoint() {
        let identity = Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: V3(0, 1.5, 0))
        let c = DepthCamera(fx: 200, fy: 200, cx: 128, cy: 96, pose: identity)
        XCTAssertEqual(c.point(u: 128, v: 96, depth: 2), V3(0, 1.5, -2))
        // À droite et en bas de l'image : x augmente, y diminue.
        XCTAssertEqual(c.point(u: 228, v: 196, depth: 2), V3(1, 0.5, -2))
    }
    func testTextIsFrenchAndMarginsRoundUp() {
        XCTAssertEqual(Measure(kind: .distance, value: 0.4567, margin: 0.0141).text, "45,7 cm")
        XCTAssertEqual(Measure(kind: .distance, value: 3.456, margin: 0.0141).marginText, "± 2 cm")
        XCTAssertEqual(Measure(kind: .area, value: 12.3, margin: 0.101).marginText, "± 0,11 m²")
        XCTAssertEqual(Measure(kind: .volume, value: 0.0123, margin: 0.001).text, "12,3 L")
        XCTAssertEqual(Units.centimetres(0.03), "3 cm")
        XCTAssertEqual(Units.centimetres(0.0301), "4 cm")
    }
}

final class SurveyRemoteTests: XCTestCase {
    func testCommandAndStatusCrossTheBridge() throws {
        let c = WatchMessage(.action(.survey(.finishRoom)))
        XCTAssertEqual(try WatchMessage(decoding: c.encoded()), c)
        let s = SurveyStatus(stage: .scanning, title: "Pièce 2", detail: "4 murs", advice: "Ralentissez", isUrgent: true, commands: [.finishRoom])
        let m = WatchMessage(.survey(s))
        XCTAssertEqual(try WatchMessage(decoding: m.encoded()), m)
    }
    func testWristIsTappedOnlyWhenSomethingNewMatters() {
        func scan(_ advice: String?, urgent: Bool) -> SurveyStatus { SurveyStatus(stage: .scanning, title: "", detail: "", advice: advice, isUrgent: urgent) }
        XCTAssertEqual(scan("Ralentissez", urgent: true).feel(after: scan(nil, urgent: false)), .warning)
        XCTAssertNil(scan("Ralentissez", urgent: true).feel(after: scan("Ralentissez", urgent: true)))
        XCTAssertNil(scan("Approchez-vous du mur", urgent: false).feel(after: scan(nil, urgent: false)))
        XCTAssertEqual(SurveyStatus(stage: .ready, title: "", detail: "").feel(after: SurveyStatus(stage: .working, title: "", detail: "")), .done)
        let empty = SurveyStatus(stage: .measuring, title: "", detail: "", commands: [.point])
        XCTAssertEqual(SurveyStatus(stage: .measuring, title: "", detail: "", commands: [.point, .undo]).feel(after: empty), .done)
        XCTAssertNil(empty.feel(after: nil))
    }
    func testEachCueHasItsOwnRhythm() {
        XCTAssertEqual(Set(SurveyCue.allCases.map { "\($0.beats)" }).count, SurveyCue.allCases.count, "deux consignes se confondraient au poignet")
        XCTAssertTrue(SurveyCue.allCases.allSatisfy { !$0.title.isEmpty && $0.rest >= 3 })
        func scan(_ c: SurveyCue?, notes: Int = 0) -> SurveyStatus { SurveyStatus(stage: .scanning, title: "", detail: "", advice: "x", isUrgent: c == .slow, cue: c, notes: notes) }
        XCTAssertEqual(scan(.gap).feel(after: scan(nil)), .cue(.gap)); XCTAssertEqual(scan(.slow).feel(after: scan(.far)), .cue(.slow))
        XCTAssertNil(scan(.gap).feel(after: scan(.gap))); XCTAssertNil(scan(nil).feel(after: scan(.gap)))
        XCTAssertEqual(scan(nil, notes: 2).feel(after: scan(nil, notes: 1)), .done, "la note est arrivée")
    }
    func testWatchOpensScreensAndSpokenWordsFollowTheScreen() throws {
        XCTAssertEqual(SurveyStatus.doors.commands, [.openScan, .openPlan, .openMeter]); XCTAssertTrue(SurveyStatus.doors.commands.allSatisfy(\.isOpening)); XCTAssertTrue(SurveyStatus.closed.commands.isEmpty)
        let scan = SurveyStatus(stage: .scanning, title: "", detail: "", commands: [.pause, .finish, .mark]), ready = SurveyStatus(stage: .ready, title: "", detail: "", commands: [.startRoom, .finishBuilding])
        XCTAssertEqual(scan.command(for: .finish), .finish); XCTAssertEqual(scan.command(for: .pause), .pause); XCTAssertNil(scan.command(for: .start))
        XCTAssertEqual(ready.command(for: .start), .startRoom); XCTAssertNil(ready.command(for: .finish), "« termine » ne ferme pas le plan entier")
        // Un double toucher parti tout seul ne finit jamais un scan.
        for c in [SurveyCommand.finish, .finishRoom, .finishBuilding] { XCTAssertFalse(c.isReversible) }
    }
    func testDictatedNoteCrossesTheBridge() throws {
        XCTAssertNil(SurveyNote("  \n ")); XCTAssertEqual(SurveyNote(" Fuite sous l'évier\n")?.text, "Fuite sous l'évier"); XCTAssertEqual(SurveyNote(String(repeating: "a", count: 900))?.text.count, SurveyNote.most)
        XCTAssertTrue(SurveyNote.usual.allSatisfy { SurveyNote($0)?.text == $0 })
        let m = WatchMessage(.action(.note(try XCTUnwrap(SurveyNote("À refaire")))))
        XCTAssertEqual(try WatchMessage(decoding: m.encoded()), m)
        let s = WatchMessage(.survey(SurveyStatus(stage: .scanning, title: "Scan", detail: "", cue: .gap, heading: -90, isMarked: true, notes: 3)))
        XCTAssertEqual(try WatchMessage(decoding: s.encoded()), s)
    }
}

/// Le plan envoyé à la montre pendant le scan.
final class WristPlanTests: XCTestCase {
    private let room = ExampleRoom()
    func testLivePlanShowsWallsFurnitureAndWhatIsMissing() throws {
        XCTAssertNil(WristPlan([])); XCTAssertNil(WristPlan([RoomScan(name: nil, surfaces: [], objects: [])]))
        let v = Volume(voxel: 0.04), eye = V3(1, 1.3, 1.3)
        for i in 0..<5 { v.add(room.frame(i)) }
        var c = Coverage()
        for u in v.updates() { c.set(u.region, u.skin) }
        let map = c.map(eye: eye), live = try XCTUnwrap(LiveRoom(room.scan, c, map: map, eye: eye)), p = try XCTUnwrap(WristPlan([room.scan], holes: live.holes, map: map))
        XCTAssertEqual(p.walls.count, room.scan.surfaces.filter(\.isWall).count); XCTAssertEqual(p.items.count, room.scan.objects.count)
        XCTAssertFalse(p.missing.isEmpty); XCTAssertLessThanOrEqual(p.missing.count, WristPlan.most)
        let size = room.size
        for (a, b) in p.walls + p.missing { for q in [a, b] { XCTAssertGreaterThan(q.x, -0.2); XCTAssertLessThan(q.x, size.x + 0.2); XCTAssertGreaterThan(q.y, -0.2); XCTAssertLessThan(q.y, size.z + 0.2) } }
        // Sans murs reconnus, le sol déjà vu se dessine quand même.
        if map != nil { XCTAssertFalse(try XCTUnwrap(WristPlan([], map: map)).floor.isEmpty) }
    }
    func testChartCrossesTheBridgeAndStaysSmall() throws {
        let line = SurveyChart.Line(-1234, 567, 890, -1)
        let c = SurveyChart(walls: .init(repeating: line, count: 40), openings: .init(repeating: line, count: 20), missing: .init(repeating: line, count: 300), items: .init(repeating: [1, 2, 3, 4, 5, 6, 7, 8], count: 40),
                            floor: .init(repeating: -1234, count: 2400), gaps: .init(repeating: 1234, count: 600), x: 10, y: -20, aim: -175, share: 64)
        let m = WatchMessage(.survey(SurveyStatus(stage: .scanning, title: "Scan 3D", detail: "", chart: c))), d = try m.encoded()
        XCTAssertEqual(try WatchMessage(decoding: d), m); XCTAssertLessThan(d.count, 40_000, "un message vers la montre est limité à 64 ko")
        let r = SurveyChart(walls: [.init(0, 0, 400, 0), .init(0, 300, 400, 300)], x: 100, y: 100).circle
        XCTAssertEqual(r.x, 200); XCTAssertEqual(r.y, 150); XCTAssertEqual(r.radius, 270, accuracy: 0.1); XCTAssertEqual(SurveyChart().circle.radius, 150)
    }
}

/// Visite de photo en photo.
final class VisitTests: XCTestCase {
    /// Une photo prise en `at`, tournée de `a` radians vers la gauche depuis -z, iPhone debout.
    private func view(_ at: V3, _ a: Double) -> Viewpoint {
        // Debout, l'axe x de la photo descend.
        let back = V3(sin(a), 0, cos(a)), right = V3(cos(a), 0, -sin(a))
        return Viewpoint(camera: DepthCamera(fx: 1300, fy: 1300, cx: 960, cy: 720, pose: Pose(x: V3(0, -1, 0), y: right, z: back, center: at)), width: 1920, height: 1440)
    }
    func testVisitTurnsAdvancesAndLooksCloser() throws {
        XCTAssertNil(Visit([], middle: .zero))
        // Devant -z ; à gauche ; à droite ; un pas devant ; et une photo de près du mur du fond.
        let views = [view(V3(0, 1.5, 0), 0), view(V3(0.1, 1.5, 0), 0.6), view(V3(0, 1.5, 0.1), -0.6), view(V3(0, 1.5, -0.7), 0.05), view(V3(1, 1.5, -2), 0)]
        var v = try XCTUnwrap(Visit(views, middle: V3(0, 1.2, -2)))
        v.go(to: 0)
        XCTAssertEqual(v.beside(isLeft: true), 1); XCTAssertEqual(v.beside(isLeft: false), 2); XCTAssertEqual(v.ahead, 3)
        XCTAssertEqual(v.best(showing: V3(1, 1.5, -3.5)), 4)
        XCTAssertNotEqual(v.best(showing: V3(1, 1.5, -3.5)) { $0.x < 0.5 }, 4, "cachée depuis là")
        XCTAssertNil(v.best(showing: V3(0, 1.5, 9)), "aucune photo ne montre ce qui est derrière")
        XCTAssertTrue(v.isUpright(0)); XCTAssertGreaterThan(v.up(0).y, 0.99)
        v.go(to: 99); XCTAssertEqual(v.at, 0)
    }
}
private func distance(_ a: V2, _ b: V2) -> Double { norm(a - b) }
