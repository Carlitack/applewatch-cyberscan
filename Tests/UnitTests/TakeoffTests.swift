import Foundation
@testable import Survey
import XCTest

final class TakeoffTests: XCTestCase {
    /// Salon de 5 × 4 m, 2,50 m sous plafond, une porte de 0,90 m et une fenêtre de 1,40 × 1,20 m.
    func testQuantitiesOfAKnownRoom() throws {
        let p = FloorPlan.example, t = try XCTUnwrap(p.takeoffs.first), s = p.rooms[0].perimeter / 18
        XCTAssertEqual(t.name, "Salon"); XCTAssertEqual(t.floor, p.rooms[0].area); XCTAssertEqual(t.ceiling, t.floor)
        XCTAssertEqual(t.gross, 45 * s * s, accuracy: 0.05); XCTAssertEqual(t.holes, (0.9 * 2.04 + 1.4 * 1.2) * s * s, accuracy: 0.02)
        XCTAssertEqual(t.walls, t.gross - t.holes); XCTAssertEqual(t.skirting, p.rooms[0].perimeter - 0.9 * s, accuracy: 0.01); XCTAssertEqual(t.coving, p.rooms[0].perimeter)
        // La fenêtre à 0,90 m du sol n'interrompt pas la plinthe.
        XCTAssertEqual(p.takeoffs[1].skirting, p.rooms[1].perimeter)
        XCTAssertEqual(p.takeoffs.count, p.rooms.count)
    }
    func testSuppliesAreRoundedUp() {
        var w = Works()
        let t = Takeoff(id: UUID(), name: "Salon", storey: 0, floor: 20, ceiling: 20, gross: 45, holes: 5, skirting: 17, coving: 18, height: 2.5, volume: 50, isComplete: true)
        XCTAssertEqual(w.supplies([t]).map(\.value), ["8 L", "4 L", "11 paquets", "8 barres"])
        w.coats = 1; w.waste = 0
        XCTAssertEqual(w.supplies([t]).map(\.value), ["4 L", "2 L", "10 paquets", "8 barres"])
        XCTAssertEqual(w.supplies([]).map(\.value), ["0 L", "0 L", "0 paquet", "0 barre"])
    }
    /// Une porte entre deux pièces est vue deux fois par le scan, mais ne compte qu'une fois.
    func testSharedDoorIsListedOnce() throws {
        var p = FloorPlan.example
        XCTAssertEqual(p.holeRows.map(\.mark), ["P1", "F1", "F2", "O1"])
        let door = try XCTUnwrap(p.holeRows.first)
        XCTAssertEqual(door.rooms, ["Salon"]); XCTAssertEqual(door.width, 0.9, accuracy: 0.03); XCTAssertEqual(door.sill, 0, accuracy: 0.01)
        XCTAssertEqual(p.holeRows[1].sill, 0.9, accuracy: 0.03)
        // La même porte, posée depuis la chambre : elle existe alors des deux côtés du mur.
        let o = try XCTUnwrap(p.openings.first { $0.id == door.id })
        let back = try XCTUnwrap(p.walls(of: p.rooms[1].id).first { p.faces(of: try! XCTUnwrap(o.wall)).contains($0.id) }), u = (back.end - back.start) / back.length
        p.remove(o.id)
        try p.place(FloorPlan.Hole(wall: back.id, kind: .door, along: min(dotted(o.start - back.start, u), dotted(o.end - back.start, u)), width: o.width, sill: 0, height: o.height))
        let rows = p.holeRows
        XCTAssertEqual(p.openings.count { $0.kind == .door }, 2); XCTAssertEqual(rows.map(\.mark), ["P1", "F1", "F2", "O1"]); XCTAssertEqual(rows[0].rooms, ["Salon", "Chambre"])
    }
    /// De face, la gauche est la gauche : la fenêtre du salon est à 1 m du milieu, du côté du début du mur.
    func testWallSeenFromTheRoom() throws {
        let p = FloorPlan.example, window = try XCTUnwrap(p.openings.first { $0.kind == .window }), f = try XCTUnwrap(p.front(of: try XCTUnwrap(window.wall)))
        let w = try XCTUnwrap(p.walls.first { $0.id == window.wall }), out = try XCTUnwrap(p.outward(of: w.id))
        XCTAssertEqual(f.size, V2(w.length, w.height)); XCTAssertEqual(f.holes.count, 1)
        XCTAssertEqual(f.holes[0].low.y, 0.9, accuracy: 0.03); XCTAssertEqual(f.holes[0].high.x - f.holes[0].low.x, window.width, accuracy: 1e-9)
        // Un observateur dans la pièce, face au mur : sa droite est l'avant tourné d'un quart de tour, y vers le bas du plan.
        let ahead = out, right = V2(-ahead.y, ahead.x), left = w.start.x * right.x + w.start.y * right.y < w.end.x * right.x + w.end.y * right.y ? w.start : w.end
        XCTAssertEqual(f.holes[0].low.x, min(norm(window.start - left), norm(window.end - left)), accuracy: 1e-6)
        XCTAssertEqual(f.columns.count, 4); XCTAssertEqual(f.columns.first, 0); XCTAssertEqual(f.columns.last ?? 0, w.length, accuracy: 1e-9)
    }

    // MARK: Fichiers

    /// Valeurs de référence publiées : CRC-32C de « 123456789 », et l'identifiant IFC d'un UUID connu.
    func testReferenceValues() {
        XCTAssertEqual(Array("123456789".utf8).withUnsafeBytes { E57.checksum($0) }, 0xE306_9283)
        XCTAssertEqual(Ifc.guid(UUID(uuidString: "00000000-0000-0000-0000-000000000000")!), "0000000000000000000000")
        XCTAssertEqual(Ifc.guid(UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!), "3$$$$$$$$$$$$$$$$$$$$$")
        XCTAssertEqual(Ifc.text("Été d'ici"), "'\\X2\\00C9\\X0\\t\\X2\\00E9\\X0\\ d''ici'")
    }
    func testPointCloudPagesAreWhole() {
        var s = Skin()
        for i in 0..<9001 { let v = Float(i) / 100; s.positions.append(F3(v, sin(v), cos(v))); s.normals.append(F3(0, 1, 0)); s.colours.append(SIMD4(UInt8(i % 256), 20, 30, 255)) }
        let d = s.data(.e57)
        XCTAssertEqual(d.count % 1024, 0); XCTAssertEqual(d.prefix(8), Data("ASTM-E57".utf8))
        for p in 0..<(d.count / 1024) {
            let page = d[(p * 1024)..<(p * 1024 + 1024)], own = page.prefix(1020).withUnsafeBytes { E57.checksum($0) }
            XCTAssertEqual(page.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, own)
        }
        keep(d, "nuage.e57")
        XCTAssertEqual(Skin().data(.e57).count % 1024, 0)
    }
    /// Trois paquets : marche régulière, sauts jusqu'aux bornes, gris puis couleurs. Le fichier a été relu à l'identique par lazrs ; son empreinte garantit qu'il n'a pas changé.
    func testCompressedCloudIsTheOneReadElsewhere() {
        var points: [SIMD3<Int32>] = [], colours: [SIMD4<UInt8>] = [], n: UInt32 = 7
        func dice() -> UInt32 { n = n &* 1_664_525 &+ 1_013_904_223; return n >> 8 }
        for i in 0..<120_001 {
            let far = i % 997 == 0, last = points.last ?? .zero
            points.append(far ? SIMD3(Int32(bitPattern: dice() << 8), Int32(bitPattern: dice() << 7), Int32(dice() % 9000)) : last &+ SIMD3(Int32(dice() % 21) - 10, Int32(dice() % 300) - 150, Int32(dice() % 5)))
            let g = UInt8(dice() % 256)
            colours.append(i % 3000 < 700 ? SIMD4(g, g, g, 255) : i % 5 == 0 ? colours.last! : SIMD4(g, UInt8(dice() % 256), UInt8(clamping: Int(g) + Int(dice() % 9)), 255))
        }
        var plain = Skin().data(.las)
        XCTAssertEqual(plain.count, 227)
        plain.replaceSubrange(107..<115, with: [UInt32(points.count), UInt32(points.count)].flatMap { v in (0..<4).map { UInt8(v >> ($0 * 8) & 255) } })
        let packed = Laz.data(points, colours, head: plain)
        for i in points.indices { Laz.plain(points[i], colours[i], into: &plain) }
        XCTAssertLessThan(packed.count, plain.count * 3 / 5)
        keep(plain, "nuage.las"); keep(packed, "nuage.laz"); keep(Skin().data(.laz), "vide.laz")
        let seen = Array(packed).withUnsafeBytes { E57.checksum($0) }
        XCTAssertEqual(seen, 0xED49_B6A1, String(seen, radix: 16))
    }
    func testBuildingModelReferencesExist() throws {
        var p = FloorPlan.example
        let w = p.walls[0]
        try p.setOuterThickness(0.2)
        XCTAssertNotNil(p.add(.socket, at: (w.start + w.end) / 2, storey: w.storey)); XCTAssertNotNil(p.add(.smoke, at: p.rooms[0].center, storey: 0))
        let d = Building(name: "Maison d'été", plan: p).ifc, s = try XCTUnwrap(String(data: d, encoding: .ascii))
        keep(d, "maison.ifc")
        let rows = s.split(separator: "\n").filter { $0.hasPrefix("#") }
        for (i, r) in rows.enumerated() {
            XCTAssertTrue(r.hasPrefix("#\(i + 1)=IFC"))
            for m in r.dropFirst().matches(of: /#(\d+)/) { XCTAssertLessThanOrEqual(Int(m.1)!, i, String(r)) }
        }
        for (type, n) in [("IFCWALL(", p.walls.count), ("IFCSPACE(", 3), ("IFCDOOR(", 1), ("IFCWINDOW(", 2), ("IFCOPENINGELEMENT(", 4), ("IFCOUTLET(", 1), ("IFCBUILDINGSTOREY(", 2)] { XCTAssertEqual(rows.count { $0.contains("=" + type) }, n, type) }
        let ids = rows.compactMap { $0.firstMatch(of: /=IFC\w+\('([0-9A-Za-z_$]{22})'/).map { String($0.1) } }
        XCTAssertEqual(Set(ids).count, ids.count, "deux objets ont le même identifiant")
    }
    /// Garde les fichiers pour les relire avec d'autres logiciels : `CYBER_FICHIERS=/dossier swift test`.
    private func keep(_ d: Data, _ name: String) { if let f = ProcessInfo.processInfo.environment["CYBER_FICHIERS"] { try? d.write(to: URL(fileURLWithPath: f).appending(path: name)) } }
}
