@testable import Survey
import XCTest

final class FitTests: XCTestCase {
    /// Pièce de contour connu. `doors` : mur, distance depuis son début, largeur, hauteur. `items` : sorte, centre, taille au sol, hauteur.
    private func box(_ name: String, _ p: [V2], height: Double = 2.5, doors: [(wall: Int, at: Double, width: Double, height: Double)] = [], items: [(FloorPlan.Item.Kind, V2, V2, Double)] = []) -> RoomScan {
        var s: [RoomScan.Surface] = []
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count], l = norm(b - a), u = (b - a) / l, m = (a + b) / 2
            s.append(.init(kind: .wall, pose: Pose(x: V3(u.x, 0, u.y), y: V3(0, 1, 0), z: V3(-u.y, 0, u.x), center: V3(m.x, height / 2, m.y)), width: l, height: height))
        }
        for d in doors {
            var q = s[d.wall].pose
            q.center += q.x * (d.at + d.width / 2 - s[d.wall].width / 2) + V3(0, d.height / 2 - height / 2, 0)
            s.append(.init(kind: .opening(.door), pose: q, width: d.width, height: d.height, parent: s[d.wall].id))
        }
        return RoomScan(name: name, surfaces: s, objects: items.map { .init(kind: $0.0, pose: Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: V3($0.1.x, $0.3 / 2, $0.1.y)), size: V3($0.2.x, $0.3, $0.2.y)) })
    }
    private func rectangle(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [V2] { [V2(x, y), V2(x + w, y), V2(x + w, y + h), V2(x, y + h)] }
    /// Deux pièces : une porte d'entrée, et une porte de 0,90 m dans un mur de 10 cm.
    private func flat(height: Double = 2.5, items: [(FloorPlan.Item.Kind, V2, V2, Double)] = [], inside: [(FloorPlan.Item.Kind, V2, V2, Double)] = []) -> (plan: FloorPlan, entrance: FloorPlan.Origin, a: UUID, b: UUID) {
        let p = FloorPlan(scans: [box("Salon", rectangle(0, 0, 5, 4), height: height, doors: [(1, 1.5, 0.9, 2.04), (3, 1, 0.9, 2.04)], items: items), box("Chambre", rectangle(5.1, 0, 3, 4), height: height, items: inside)])
        return (p, .door(p.entrances(storey: 0)[0].id), p.rooms.first { $0.name == "Salon" }!.id, p.rooms.first { $0.name == "Chambre" }!.id)
    }

    func testEntrancesAndGates() {
        let (p, _, a, b) = flat()
        XCTAssertEqual(p.entrances(storey: 0).count, 1)
        let g = p.openings.compactMap { p.gate($0) }.first { !$0.isOutside }!
        XCTAssertEqual([g.room, g.other], [a, b]); XCTAssertEqual(g.depth, 0.1, accuracy: 0.03); XCTAssertEqual(norm(g.b - g.a), 0.9, accuracy: 0.001)
    }

    func testAStraightDoorIsJudgedWithinTheScanError() {
        let (p, _, a, b) = flat()
        func judge(_ w: Double) -> Fit { p.fit(Load(width: w, depth: w, height: 1.9, staysUpright: true), from: .room(a), to: b, cell: 0.03)! }
        // 0,90 m moins 4 cm de porte ouverte, moins 5 cm de doute.
        let easy = judge(0.7)
        XCTAssertEqual(easy.verdict, .passes); XCTAssertGreaterThanOrEqual(easy.spare!, 0.1); XCTAssertLessThanOrEqual(easy.spare!, 0.2)
        XCTAssertEqual(judge(0.85).verdict, .tight)
        let no = judge(0.97)
        XCTAssertEqual(no.verdict, .blocked)
        XCTAssertEqual(no.advice(in: p), "La porte de 0,90 m entre Salon et Chambre l'arrête.")
    }

    /// Dans un couloir en L large de 1 m, la longueur limite d'un meuble de largeur l est 2√2 − 2l.
    func testCornerMatchesTheKnownFormula() {
        let p = FloorPlan(scans: [box("Couloir", [V2(0, 0), V2(4, 0), V2(4, 4), V2(3, 4), V2(3, 1), V2(0, 1)], doors: [(5, 0, 1, 2.1), (2, 0, 1, 2.1)]),
                                  box("Départ", rectangle(-4, -1, 3.9, 4)), box("Arrivée", rectangle(1, 4.1, 4, 3.9))])
        func id(_ n: String) -> UUID { p.rooms.first { $0.name == n }!.id }
        let f = Field(p, storey: 0, reach: 3, cell: 0.04), limit = 2 * 2.0.squareRoot() - 2 * 0.5
        XCTAssertTrue(f.way(V2(limit - 0.1, 0.5), 1, from: .room(id("Départ")), to: id("Arrivée"), empty: false, leaf: false).isOpen)
        let long = f.way(V2(limit + 0.1, 0.5), 1, from: .room(id("Départ")), to: id("Arrivée"), empty: false, leaf: false)
        XCTAssertFalse(long.isOpen); XCTAssertNotNil(long.gate)
    }

    func testAWardrobeGoesLyingDownAndStandsUpAgain() {
        let wardrobe = Load(width: 1.5, depth: 0.6, height: 2.2)
        var (p, e, _, b) = flat()
        let f = p.fit(wardrobe, from: e, to: b, cell: 0.03)!
        XCTAssertEqual(f.verdict, .passes); XCTAssertNotEqual(f.carry, .upright); XCTAssertEqual(f.posture, "couché sur le côté"); XCTAssertLessThan(f.tall, 2.04)
        // Le chemin part de dehors, finit dans la chambre, sans saut.
        XCTAssertLessThan(f.path[0].center.x, 0); XCTAssertGreaterThan(f.path.last!.center.x, 5.1)
        for (s, t) in zip(f.path, f.path.dropFirst()) { XCTAssertLessThan(norm(t.center - s.center), 0.3); XCTAssertLessThan(abs(t.angle - s.angle), 0.5) }
        // Posée contre un mur, entière dans la pièce.
        for c in Fit.corners(f.spot!, V2(1.5, 0.6)) { XCTAssertTrue(5.1...8.1 ~= c.x && 0...4 ~= c.y) }
        // Sous 2,24 m, sa diagonale de 2,28 m ne passe plus.
        (p, e, _, b) = flat(height: 2.24)
        XCTAssertEqual(p.fit(wardrobe, from: e, to: b, cell: 0.03)!.obstacle, .standing)
        // Plafond plus bas que l'armoire.
        (p, e, _, b) = flat(height: 2.15)
        XCTAssertEqual(p.fit(wardrobe, from: e, to: b, cell: 0.03)!.obstacle, .room)
    }

    func testFurnitureInTheWayIsNamed() {
        let fridge = Load(width: 0.7, depth: 0.7, height: 1.8, staysUpright: true)
        // Un canapé devant la porte de la chambre ; une chaise au même endroit ne compte pas.
        var (p, e, _, b) = flat(items: [(.sofa, V2(4.4, 2), V2(0.9, 2.4), 0.8)])
        let f = p.fit(fridge, from: e, to: b, cell: 0.03)!
        XCTAssertEqual(f.obstacle, .way); XCTAssertTrue(f.advice(in: p).contains("poussés"))
        (p, e, _, b) = flat(items: [(.chair, V2(4.4, 2), V2(0.9, 2.4), 0.8)])
        XCTAssertEqual(p.fit(fridge, from: e, to: b, cell: 0.03)!.verdict, .passes)
        // La chambre pleine.
        (p, e, _, b) = flat(inside: [(.bed, V2(6.6, 2), V2(2.7, 3.7), 0.5)])
        XCTAssertEqual(p.fit(fridge, from: e, to: b, cell: 0.03)!.obstacle, .roomIsFull)
    }

    /// Le bâtiment d'essai des écrans : une porte relevée d'un seul côté.
    func testExampleBuilding() {
        let p = FloorPlan.example, salon = p.rooms.first { $0.name == "Salon" }!, chambre = p.rooms.first { $0.name == "Chambre" }!
        XCTAssertTrue(p.entrances(storey: 0).isEmpty)
        let sofa = p.fit(Load(width: 2, depth: 0.9, height: 0.85), from: .room(chambre.id), to: salon.id, cell: 0.03)!
        XCTAssertEqual(sofa.verdict, .tight); XCTAssertTrue(sofa.advice(in: p).contains("mètre ruban"), sofa.advice(in: p))
        XCTAssertEqual(p.fit(Load(width: 0.6, depth: 0.6, height: 0.85, staysUpright: true), from: .room(chambre.id), to: salon.id, cell: 0.03)!.verdict, .passes)
        // Sous les combles, une armoire de 2,20 m n'a de place que du côté haut.
        let attic = p.rooms.first { $0.storey == 1 }!, tall = p.fit(Load(width: 1.5, depth: 0.6, height: 2.2), from: .room(attic.id), to: attic.id)!
        let h = p.headroomReader(of: attic)!
        for c in Fit.corners(tall.spot!, V2(1.5, 0.6)) { XCTAssertGreaterThan(h(c), 2.19) }
    }

    func testRefusesImpossibleNumbers() {
        let (p, e, a, b) = flat()
        XCTAssertNil(p.fit(Load(width: 0, depth: 1, height: 1), from: e, to: b)); XCTAssertNil(p.fit(Load(width: 1, depth: .nan, height: 1), from: e, to: b)); XCTAssertNil(p.fit(Load(width: 1, depth: 1, height: 1), from: e, to: UUID()))
        XCTAssertEqual(p.fit(Load(width: 0.5, depth: 0.5, height: 1), from: .room(a), to: a, cell: 0.04)!.verdict, .passes)
        XCTAssertEqual(p.fit(Load(width: 4, depth: 3.9, height: 1), from: e, to: b, cell: 0.04)!.obstacle, .room)
    }
}
