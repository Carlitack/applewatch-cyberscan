@testable import Survey
import XCTest
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Relit un fichier XML et compte ses balises.
private final class Reader: NSObject, XMLParserDelegate {
    var counts: [String: Int] = [:], text = "", groups: Set<String> = [], failure: String?
    init(_ d: Data) {
        super.init()
        let p = XMLParser(data: d)
        p.delegate = self
        if !p.parse() { failure = "ligne \(p.lineNumber) : \(p.parserError.map { "\($0)" } ?? "?")" }
    }
    func parser(_ parser: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) { counts[n, default: 0] += 1; if n == "g", let i = a["id"] { groups.insert(i) } }
    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
}

final class PremiumTests: XCTestCase {
    func testQuoteCountsWhatWasPricedAndNothingElse() throws {
        let plan = FloorPlan.home, all = plan.takeoffs, room = try XCTUnwrap(plan.rooms.first)
        var q = Quote()
        XCTAssertTrue(q.rows(plan).isEmpty, "sans prix, rien n'est chiffré")
        q.lines = [.init(title: "Murs", unit: .walls, price: 21.5), .init(title: "Sol", unit: .floor, price: 40, room: room.id), .init(title: "Portes", unit: .doors, price: 80), .init(title: "Déplacement", unit: .fixed, price: 45), .init(title: "Oublié", unit: .ceiling)]
        q.tax = 10
        let r = q.rows(plan), t = q.totals(plan)
        XCTAssertEqual(r.map(\.title), ["Murs", "Sol", "Portes", "Déplacement"])
        XCTAssertEqual(r[0].quantity, all.reduce(0) { $0 + $1.walls }, accuracy: 0.051)
        XCTAssertEqual(r[1].quantity, room.area, accuracy: 0.051); XCTAssertEqual(r[1].place, room.name)
        XCTAssertEqual(r[2].quantity, Double(plan.holeRows.filter { $0.kind == .door }.count))
        // Le total se refait à la calculette avec les nombres montrés.
        XCTAssertEqual(t.net, r.reduce(0) { $0 + ($1.quantity * $1.price * 100).rounded() / 100 }, accuracy: 0.001)
        XCTAssertEqual(t.all, t.net * 1.1, accuracy: 0.011)
        // La pièce effacée ne compte plus ; la même liste sert ailleurs sans pièce.
        q.lines[1].room = UUID()
        XCTAssertEqual(q.rows(plan).count, 3); XCTAssertTrue(q.asList.lines.allSatisfy { $0.room == nil })
        XCTAssertEqual(Units.euros(1_234_567.5), "1\u{202F}234\u{202F}567,50 €"); XCTAssertEqual(Units.euros(0.05), "0,05 €"); XCTAssertEqual(Units.euros(-12), "−12,00 €")
    }
    /// Rien n'est encore enregistré : la ligne qu'on ouvre doit être celle qu'on retrouve en écrivant son prix.
    func testFirstPriceFindsItsLine() throws {
        let shown = Quote(), opened = try XCTUnwrap(shown.lines.first)
        var written = Quote()
        written.lines[try XCTUnwrap(written.lines.firstIndex { $0.id == opened.id }, "la ligne a changé d'identité")].price = 25
        XCTAssertGreaterThan(written.totals(.home).all, 0)
        XCTAssertEqual(Set(Quote.start.map(\.id)).count, Quote.start.count)
    }
    /// Un prix se tape comme on veut ; ce qui n'est pas un nombre est refusé, jamais compté de travers.
    func testPriceIsReadAsTyped() {
        for (t, v) in [("25", 25.0), ("25,5", 25.5), ("25.50", 25.5), ("1 250,75 €", 1250.75), ("1\u{202F}250", 1250), (",5", 0.5), ("25,", 25), ("", 0), ("  ", 0)] { XCTAssertEqual(Units.amount(t), v, "« \(t) »") }
        for t in ["-3", "2,5,1", "1e5", "abc", "0x10", ",", "2000000", "inf", "nan"] { XCTAssertNil(Units.amount(t), "« \(t) »") }
    }
    /// Un bâtiment enregistré avant ces ajouts s'ouvre toujours, et le nouveau garde tout.
    func testBuildingKeepsQuoteAndRulers() throws {
        var b = Building(name: "Maison", plan: .home)
        XCTAssertFalse(try String(decoding: JSONEncoder().encode(b), as: UTF8.self).contains("rulers"))
        XCTAssertNil(try JSONDecoder().decode(Building.self, from: JSONEncoder().encode(b)).quote)
        let square = Ruler([V3(0, 0, 0), V3(2, 0, 0), V3(2, 0, 1.5), V3(0, 0, 1.5)], isClosed: true)
        b.rulers = [KeptRuler(name: "Tapis", ruler: square, storey: 0)]
        b.quote = Quote()
        let again = try JSONDecoder().decode(Building.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(again, b); XCTAssertEqual(again.rulers?.first?.value, "3,0 m²"); XCTAssertEqual(again.rulers?.first?.ruler.length ?? 0, 7, accuracy: 1e-9)
    }
    /// Un dégât dit sa taille et sa pièce, puis se chiffre ; une simple mesure n'est jamais comptée.
    func testDamageIsMeasuredPlacedAndPriced() throws {
        let plan = FloorPlan.home, room = plan.rooms[0], c = room.center, y = room.base
        let stain = Ruler([V3(c.x, y, c.y), V3(c.x + 0.5, y, c.y), V3(c.x + 0.5, y, c.y + 0.3), V3(c.x, y, c.y + 0.3)], isClosed: false)
        // Au mur, au bord du contour de la pièce.
        let w = try XCTUnwrap(plan.walls.first { $0.room == room.id }), a = w.start, b = w.start + (w.end - w.start) / w.length
        let crack = Ruler([V3(a.x, y + 1, a.y), V3(b.x, y + 1, b.y)], isClosed: false)
        XCTAssertEqual(KeptRuler.damages(for: crack), [.crack]); XCTAssertEqual(KeptRuler.damages(for: stain).count, Damage.allCases.count); XCTAssertTrue(KeptRuler.damages(for: Ruler()).isEmpty)
        var home = Building(name: "Maison", plan: plan)
        let first = KeptRuler(name: KeptRuler.name("Humidité", among: []), ruler: stain, storey: 0, damage: .damp)
        XCTAssertTrue(first.isClosed, "une tache se referme seule"); XCTAssertEqual(first.value, "0,15 m²"); XCTAssertEqual(KeptRuler.name("Humidité", among: [first]), "Humidité 2")
        home.rulers = [first, KeptRuler(name: "Fissure 1", ruler: crack, storey: nil, damage: .crack), KeptRuler(name: "Mesure 1", ruler: Ruler(stain.points, isClosed: true), storey: 0)]
        XCTAssertEqual(home.rulers?[1].value, "1,00 m"); XCTAssertEqual(home.rulers?.map { plan.room(of: $0)?.id }, [room.id, room.id, room.id])
        var q = Quote(lines: [.init(title: "Traitement", unit: .damaged, price: 100), .init(title: "Rebouchage", unit: .cracks, price: 20), .init(title: "Ailleurs", unit: .damaged, price: 100, room: plan.rooms[1].id)])
        XCTAssertEqual(q.rows(home).map(\.total), [15, 20], "la pièce sans dégât ne compte pas"); XCTAssertEqual(q.totals(home).all, 35)
        q.lines[2].room = room.id; XCTAssertEqual(q.rows(home).count, 3)
        XCTAssertTrue(q.rows(plan).isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(Building.self, from: JSONEncoder().encode(home)), home)
        // Un ancien fichier n'a pas le dégât.
        let old = #"{"id":"\#(UUID().uuidString)","name":"Tapis","points":[[0,0,0],[1,0,0]],"isClosed":false}"#
        XCTAssertNil(try JSONDecoder().decode(KeptRuler.self, from: Data(old.utf8)).damage)
    }
    /// La zone coloriée couvre exactement le contour, au sol, au mur et en L.
    func testDamageIsFilledExactly() {
        let l = [V2(0, 0), V2(2, 0), V2(2, 1), V2(1, 1), V2(1, 2), V2(0, 2)]
        for put in [{ V3($0.x, 0, $0.y) }, { V3($0.x, $0.y, 3) }, { V3(3, $0.x, $0.y) }, { V3($0.x * 0.6, $0.y, $0.x * 0.8) }] as [(V2) -> V3] {
            let r = Ruler(l.map(put), isClosed: true), t = r.triangles
            XCTAssertEqual(t.count, 12)
            let sum = stride(from: 0, to: t.count, by: 3).reduce(0.0) { $0 + (Ruler([t[$1], t[$1 + 1], t[$1 + 2]], isClosed: true).area ?? 0) }
            XCTAssertEqual(sum, 3, accuracy: 1e-9); XCTAssertEqual(r.area ?? 0, 3, accuracy: 1e-9)
        }
        XCTAssertTrue(Ruler([V3(0, 0, 0), V3(1, 0, 0), V3(2, 0, 0)], isClosed: true).triangles.isEmpty, "trois points alignés n'ont pas de surface")
    }
    func testVectorPlanIsWellFormedAndComplete() throws {
        var plan = FloorPlan.home
        plan.rename(plan.rooms[0].id, to: "Salon & <bar>")
        let r = Reader(Data(plan.svg(storey: 0, name: "Chez \"moi\"").utf8))
        XCTAssertNil(r.failure)
        for g in ["sols", "murs", "mobilier", "cotes", "pieces", "cotes-exterieures", "portes", "fenetres"] { XCTAssertTrue(r.groups.contains(g), g) }
        XCTAssertTrue(r.text.contains("Salon & <bar>")); XCTAssertTrue(r.text.contains(Units.squareMetres(plan.rooms[0].area)))
        XCTAssertNil(plan.svg(storey: 0, name: "").range(of: "[\" ,-]nan|[\" ,-]inf", options: .regularExpression))
        if let u = ProcessInfo.processInfo.environment["PLAN_SVG"] { try FloorPlan.home.svg(storey: 0, name: "Appartement").write(toFile: u, atomically: true, encoding: .utf8) }
        for s in FloorPlan.example.storeys { XCTAssertNil(Reader(Data(FloorPlan.example.svg(storey: s, name: "x").utf8)).failure) }
    }
    func testNewSurfaceFilesHoldEveryPoint() throws {
        var s = Skin()
        s.positions = [F3(0, 0, 0), F3(1, 0, 0), F3(0, 2, 0), F3(0, 0, -3)]; s.normals = Array(repeating: F3(0, 1, 0), count: 4)
        s.colours = [SIMD4(255, 0, 0, 255), SIMD4(0, 255, 0, 255), SIMD4(255, 255, 255, 255), SIMD4(0, 0, 0, 255)]; s.triangles = [0, 1, 2, 0, 2, 3]
        let r = Reader(s.data(.dae))
        XCTAssertNil(r.failure); XCTAssertEqual(r.counts["float_array"], 3); XCTAssertEqual(r.counts["triangles"], 1)
        XCTAssertTrue(r.text.contains("0 1 2 0 2 3")); XCTAssertTrue(r.text.contains("1.0000 0.0000 0.0000"))
        let lines = String(decoding: s.data(.pts), as: UTF8.self).split(separator: "\n")
        XCTAssertEqual(lines.count, 5); XCTAssertEqual(lines[0], "4"); XCTAssertEqual(lines[3].split(separator: " ").suffix(4).joined(separator: " "), "2032 255 255 255"); XCTAssertTrue(lines[4].contains(" -2048 0 0 0"))
    }

    // MARK: Vidéo

    /// Le point `p` vu par la caméra : sa place dans l'image, de -1 à 1.
    private func seen(_ p: F3, _ s: Film.Shot, _ ratio: Float) -> SIMD2<Float>? {
        let f = (s.target - s.eye) / length(s.target - s.eye), r = crossed(f, F3(0, 1, 0)), x = r / length(r), y = crossed(x, f), d = p - s.eye, z = dotted(d, f), half = tan(Film.field / 2 * .pi / 180)
        return z > 0 ? SIMD2(dotted(d, x) / z / half / ratio, dotted(d, y) / z / half) : nil
    }
    func testTurnKeepsEverythingInTheFrame() throws {
        let low = F3(-4, 0, -3), high = F3(5, 2.6, 6)
        for ratio in [Float(9) / 16, 1, Float(16) / 9] {
            let f = Film.around(low, high, ratio: ratio, seconds: 6)
            XCTAssertEqual(f.seconds, 6, accuracy: 0.01)
            for s in f.shots {
                for i in 0..<8 {
                    let p = try XCTUnwrap(seen(F3(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z), s, ratio))
                    XCTAssertLessThan(max(abs(p.x), abs(p.y)), 1.03)
                }
            }
            // La dernière image rejoint la première : la vidéo tourne en boucle.
            let step = length(f.shots[1].eye - f.shots[0].eye), back = length(f.shots[0].eye - f.shots[f.shots.count - 1].eye)
            XCTAssertEqual(back, step, accuracy: step * 0.2)
        }
    }
    func testVisitStandsInEachRoomOutOfTheFurniture() {
        for plan in [FloorPlan.home, .example] {
            let f = Film.rooms(plan, each: 1), rooms = plan.rooms.filter { $0.area > 0.8 }
            XCTAssertEqual(f.shots.count, rooms.count * 30)
            for (i, r) in rooms.enumerated() {
                let e = f.shots[i * 30].eye, p = V2(Double(e.x), Double(e.z))
                XCTAssertTrue(r.contains(p), r.name); XCTAssertGreaterThan(Double(e.y), r.base + 0.9); XCTAssertLessThan(Double(e.y), r.base + r.height)
                for t in plan.items where t.room == r.id && t.height > 0.9 {
                    let d = p - t.center, u = V2(cos(t.angle), sin(t.angle))
                    XCTAssertFalse(abs(dotted(d, u)) < t.size.x / 2 && abs(dotted(d, V2(-u.y, u.x))) < t.size.y / 2, "dans un meuble : \(r.name)")
                }
            }
        }
        XCTAssertTrue(Film.rooms(.home, storey: 7, each: 1).shots.isEmpty)
    }
    /// Une main qui tremble de deux centimètres donne un chemin lisse, sans s'écarter du vrai.
    func testScanPathIsSmooth() {
        var g = SystemRandomNumberGenerator()
        let views = (0..<60).map { i -> Viewpoint in
            let a = Double(i) * 0.05, c = V3(Double(i) * 0.08 + Double.random(in: -0.02...0.02, using: &g), 1.5 + Double.random(in: -0.02...0.02, using: &g), 0)
            return Viewpoint(camera: DepthCamera(fx: 500, fy: 500, cx: 320, cy: 240, pose: Pose(x: V3(cos(a), 0, -sin(a)), y: V3(0, 1, 0), z: V3(sin(a), 0, cos(a)), center: c)), width: 640, height: 480)
        }
        let f = Film.path(views)
        XCTAssertGreaterThan(f.seconds, 5.9); XCTAssertLessThan(f.seconds, 60.1)
        var worst: Float = 0
        for i in 1..<(f.shots.count - 1) { worst = max(worst, length(f.shots[i + 1].eye - f.shots[i].eye * 2 + f.shots[i - 1].eye)) }
        XCTAssertLessThan(worst, 0.004, "à-coups")
        XCTAssertLessThan(f.shots.map { abs($0.eye.y - 1.5) }.max() ?? 1, 0.02)
        XCTAssertTrue(Film.path(Array(views.prefix(2))).shots.isEmpty)
    }

    /// Un évier près d'une baignoire est un lavabo ; dans une cuisine, il reste un évier.
    func testASinkInABathroomIsAWashbasin() {
        let plan = FloorPlan.home, sinks = plan.items.filter { $0.kind == .sink }
        XCTAssertEqual(Set(sinks.map { plan.title(of: $0) }), ["Évier", "Lavabo"])
        for i in sinks { XCTAssertEqual(plan.title(of: i) == "Lavabo", plan.rooms.first { $0.id == i.room }?.name == "Salle de bains") }
    }

    /// Le sol et les murs choisis se voient dans la maquette et ses fichiers, se gardent, et s'annulent.
    func testChosenFloorAndWallsAreDrawnAndKept() throws {
        var plan = FloorPlan.home
        let before = plan.edits, r = try XCTUnwrap(plan.rooms.first { $0.name == "Salon" }), other = try XCTUnwrap(plan.rooms.first { $0.name == "Chambre" })
        XCTAssertEqual(plan.floor(of: r), .planks); XCTAssertEqual(plan.paint(of: r), .wall)
        XCTAssertTrue(Dollhouse(plan).matters.isDisjoint(with: [.chevron, .paintSand]))
        plan.decorate([r.id], floor: .chevron); plan.decorate([r.id], wall: .paintSand)
        XCTAssertEqual(plan.decor(of: r.id), FloorPlan.Decor(floor: .chevron, wall: .paintSand), "le second choix a effacé le premier")
        XCTAssertTrue(plan.decor(of: other.id).isEmpty)
        let house = Dollhouse(plan), under = house.pieces.filter { $0.matter == .chevron }, walls = house.pieces.filter { $0.matter == .paintSand }
        XCTAssertFalse(walls.isEmpty); XCTAssertTrue(walls.allSatisfy { $0.layer == .walls })
        let ground = under.reduce(Float(0)) { sum, p in stride(from: 0, to: p.triangles.count, by: 3).reduce(sum) { s, i in let a = p.positions[Int(p.triangles[i])], b = p.positions[Int(p.triangles[i + 1])], c = p.positions[Int(p.triangles[i + 2])]; return s + abs((b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)) / 2 } }
        XCTAssertEqual(Double(ground), r.area, accuracy: 1, "tout le sol de la pièce, et les seuils")
        // Aucun morceau peint ne sort de la pièce : le mur d'à côté garde sa couleur.
        for p in walls { for q in p.positions { XCTAssertTrue(r.contains(V2(Double(q.x), Double(q.z)) + (r.center - V2(Double(q.x), Double(q.z))) * 0.01), "peint hors de la pièce") } }
        XCTAssertTrue(house.obj([.chevron: Data([1])]).contains { $0.name == "chevron.jpg" })
        let kept = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(kept.decor(of: r.id), plan.decor(of: r.id))
        plan.undecorate([r.id]); XCTAssertEqual(plan.edits, before)
    }
    /// Un motif se répète sans raccord : ses bords opposés se ressemblent autant que deux rangées voisines.
    func testEveryPatternRepeatsWithoutSeam() throws {
        for m in Dollhouse.Matter.floors + Dollhouse.Matter.paints {
            let n = 256, p = try XCTUnwrap(Grain.pixels(m, side: n), "\(m)")
            func gap(_ a: Int, _ b: Int, _ isRow: Bool) -> Double { (0..<n).reduce(0.0) { s, i in s + abs(Double(p[(isRow ? a * n + i : i * n + a) * 4]) - Double(p[(isRow ? b * n + i : i * n + b) * 4])) } / Double(n) }
            for isRow in [true, false] {
                let inside = (0..<(n - 1)).map { gap($0, $0 + 1, isRow) }.max() ?? 0
                XCTAssertLessThanOrEqual(gap(n - 1, 0, isRow), inside * 1.1 + 1, "\(m) : raccord visible")
            }
        }
    }
}
