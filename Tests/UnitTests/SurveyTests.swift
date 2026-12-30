import Foundation
@testable import Survey
import WatchBridge
import XCTest

final class SurveyTests: XCTestCase {
    // MARK: Plan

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

    // MARK: Échelle

    func testCalibrationScalesEverythingAndCanBeUndone() throws {
        var p = FloorPlan.example
        let before = p, id = p.walls[0].id
        try p.calibrate(wall: id, actual: 5.1)
        XCTAssertEqual(p.walls[0].length, 5.1, accuracy: 1e-9)
        XCTAssertEqual(p.rooms[0].area, 20 * 1.02 * 1.02, accuracy: 1e-6)
        XCTAssertEqual(p.rooms[0].height, 2.55, accuracy: 1e-9)
        XCTAssertEqual(p.openings[0].width, 0.918, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(p.reference).measured, 5, accuracy: 1e-9)
        XCTAssertLessThan(p.margin(length: 5), before.margin(length: 5))
        // Une deuxième correction repart de la mesure d'origine.
        try p.calibrate(wall: id, actual: 4.9)
        XCTAssertEqual(try XCTUnwrap(p.reference).measured, 5, accuracy: 1e-9)
        XCTAssertEqual(p.scale, 0.98, accuracy: 1e-9)
        p.removeCalibration()
        XCTAssertNil(p.reference)
        XCTAssertEqual(p.area, before.area, accuracy: 1e-9)
    }
    func testAbsurdCalibrationIsRefusedAndChangesNothing() {
        var p = FloorPlan.example
        let before = p
        for bad in [500, 0, -5, 6.5, .nan, .infinity] {
            XCTAssertThrowsError(try p.calibrate(wall: p.walls[0].id, actual: bad)) { XCTAssertTrue($0.localizedDescription.contains("5,00 m"), $0.localizedDescription) }
        }
        XCTAssertEqual(p, before)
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
        XCTAssertLessThan(norm(m.bounds.min - .zero), 1e-6)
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
        XCTAssertEqual(pairs.count { $0.0 == 0 && $0.1 == "LINE" }, 12 + 4 + 4)
        XCTAssertTrue(p.dxf.allSatisfy(\.isASCII))
        XCTAssertTrue(pairs.contains { $0.0 == 1 && $0.1.hasPrefix("Sejour") && $0.1.hasSuffix("20,0 m2") })
    }
    func testCSVIsReadableByAFrenchSpreadsheet() {
        var p = FloorPlan.example
        p.rename(p.rooms[0].id, to: "=1+1;\"x\"")
        XCTAssertTrue(p.csv.contains("1;\"'=1+1;\"\"x\"\"\";20,00;18,00;2,50;50,00;oui"), p.csv)
        XCTAssertTrue(p.csv.contains("Mur 1;5,000;2,500;0,125"))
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
        try p.calibrate(wall: p.walls[2].id, actual: 5.05, at: Date(timeIntervalSince1970: 1000))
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

    /// La marge annoncée est comparée à la dispersion réelle de mesures bruitées.
    func testMarginMatchesSimulatedNoise() throws {
        var g = SystemRandomNumberGenerator()
        func gauss() -> Double { (-2 * log(Double.random(in: 1e-12..<1, using: &g))).squareRoot() * cos(2 * .pi * Double.random(in: 0..<1, using: &g)) }
        let cases: [(MeasureKind, [V3])] = [
            (.distance, [V3(0, 0, 0), V3(3, 1, 0)]), (.height, [V3(0, 0, 0), V3(1, 2.5, 0)]), (.angle, [V3(2, 0, 0), V3(0, 0, 0), V3(1, 0, 2)]),
            (.area, [V3(0, 0, 0), V3(4, 0, 0), V3(4, 3, 0), V3(0, 3, 0)]), (.volume, [V3(0, 0, 0), V3(2, 0, 0), V3(2, 0, 1), V3(0, 0, 1), V3(1, 1, 0.5)]),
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
        let c = WatchMessage.command(.survey(.finishRoom))
        XCTAssertEqual(try WatchMessage(decoding: c.encoded()), c)
        XCTAssertEqual(c.type, .command)
        let s = SurveyStatus(stage: .scanning, title: "Pièce 2", detail: "4 murs", advice: "Ralentissez", isUrgent: true, commands: [.finishRoom])
        let m = WatchMessage(module: .securityCenter, payload: .survey(s))
        XCTAssertEqual(try WatchMessage(decoding: m.encoded()), m)
        XCTAssertEqual(m.type, .synchronization)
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
}
