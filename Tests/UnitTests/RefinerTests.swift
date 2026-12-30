import Foundation
@testable import Survey
import XCTest

/// Pièce calculée au rayon près, scannée par un appareil dont on choisit le bruit, la dérive et l'échelle.
private struct Studio {
    /// Murs : début, fin, bas, haut. La face visible est à gauche.
    var walls: [(V2, V2, Double, Double)], floor = -1.4, ceiling = 1.1
    /// Bosse (positive) ou creux rond : numéro du mur, ou 4 pour le sol ; centre le long du mur et altitude, ou position au sol.
    var dents: [(on: Int, at: V2, radius: Double, depth: Double)] = []
    /// Inclinaison de chaque mur vers la pièce, en mètres par mètre.
    var tilts = [0.0, 0, 0, 0]
    static let room = Studio(walls: [(V2(5, 0), V2(0, 0), -1.4, 1.1), (V2(0, 0), V2(0, 4), -1.4, 1.1), (V2(0, 4), V2(5, 4), -1.4, 1.1), (V2(5, 4), V2(5, 0), -1.4, 1.1)])

    /// Distance le long de l'axe optique, comme ARKit.
    func depth(from o: V3, toward d: V3) -> Double {
        var best = Double.infinity
        if d.y < 0 {
            best = (floor - o.y) / d.y
            for x in dents where x.on == 4 && norm(V2(o.x + d.x * best, o.z + d.z * best) - x.at) < x.radius { best += x.depth / d.y; break }
        } else if d.y > 0 { best = (ceiling - o.y) / d.y }
        for (i, (a, b, low, high)) in walls.enumerated() {
            let e = b - a, k = d.x * e.y - d.z * e.x
            guard abs(k) > 1e-12 else { continue }
            let c = a - V2(o.x, o.z), t = (c.x * e.y - c.y * e.x) / k, s = (c.x * d.z - c.y * d.x) / k, y = o.y + d.y * t
            guard t > 0.05, 0...1 ~= s, low...high ~= y else { continue }
            var out = i < 4 ? tilts[i] * (y - (low + high) / 2) : 0
            for x in dents where x.on == i && norm(V2(s * norm(e), y) - x.at) < x.radius { out += x.depth }
            // Vers la pièce, donc plus près de l'appareil.
            best = min(best, t - out * norm(e) / abs(k))
        }
        return best
    }
    /// Soixante secondes, en `laps` tours. `drift` : dérive aléatoire à chaque image ; `scale` : tout est vu plus petit ou plus grand ; `tip` : l'appareil vise plus bas (négatif) ou plus haut.
    func scan(center: V2 = V2(2.5, 2), radius: Double = 0.9, noise: Double = 0.004, drift: Double = 0, scale: Double = 1, laps: Double = 1, tip: Double = 0, seed: UInt64 = 7) -> [Keyframe] {
        var g = Dice(state: seed), slip = V2.zero, turn = 0.0
        return (0..<300).map { i in
            let a: Double = Double(i) / 300 * 2 * Double.pi * laps, pitch: Double = tip + 0.45 * sin(a * 7)
            let x: Double = center.x + radius * cos(a), y: Double = 0.05 * sin(a * 3), z: Double = center.y + radius * sin(a), at = V3(x, y, z)
            func pose(_ yaw: Double, _ c: V3) -> Pose {
                let level: Double = cos(pitch), east: Double = cos(yaw) * level, south: Double = sin(yaw) * level
                let forward = V3(east, sin(pitch), south), right = V3(-sin(yaw), 0, cos(yaw))
                return Pose(x: right, y: cross(right, forward), z: -forward, center: c)
            }
            let real = pose(a + 0.6, at)
            slip += V2(g.normal(), g.normal()) * drift; turn += g.normal() * drift * 0.2
            let moved: V3 = at + V3(slip.x, 0, slip.y), told = pose(a + 0.6 + turn, moved * scale), lens = DepthCamera(fx: 79, fy: 79, cx: 48, cy: 36, pose: told)
            // Chaque pixel reçoit son bruit une fois pour toutes, plus une part commune à l'image.
            let common = g.normal() * noise / 2, values = (0..<(72 * 96)).map { k -> Double in
                let u: Double = (Double(k % 96) - 48) / 79, v: Double = (Double(k / 96) - 36) / 79
                let side: V3 = real.x * u, rise: V3 = real.y * v, ray: V3 = side - rise - real.z
                let seen: Double = depth(from: at, toward: ray) + g.normal() * noise
                return (seen + common) * scale
            }
            return Keyframe(time: Double(i) * 0.2, camera: lens, width: 96, height: 72, depth: { values[$1 * 96 + $0] }, confidence: { _, _ in 2 })
        }
    }
    /// Ce qu'Apple rendrait, avec une erreur connue sur chaque mur.
    func plan(shift: [Double], angle: [Double], height: Double = 0) -> RoomScan {
        RoomScan(name: "Salon", surfaces: walls.prefix(4).enumerated().map { i, w in
            let t: V2 = (w.1 - w.0) / norm(w.1 - w.0), n = V2(-t.y, t.x), a: Double = angle[i] * Double.pi / 180, co: Double = cos(a), si: Double = sin(a)
            let ux: Double = co * t.x - si * t.y, uy: Double = si * t.x + co * t.y, u = V2(ux, uy), middle: V2 = (w.0 + w.1) / 2, c: V2 = middle + n * shift[i]
            return RoomScan.Surface(kind: .wall, pose: Pose(x: V3(u.x, 0, u.y), y: V3(0, 1, 0), z: V3(-u.y, 0, u.x), center: V3(c.x, (floor + ceiling + height) / 2, c.y)), width: norm(w.1 - w.0), height: ceiling - floor + height)
        }, objects: [])
    }
}
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
    mutating func normal() -> Double { (-2 * log(Double.random(in: 1e-12..<1, using: &self))).squareRoot() * cos(2 * .pi * Double.random(in: 0..<1, using: &self)) }
}

final class RefinerTests: XCTestCase {
    private let shift = [0.05, -0.04, 0.03, 0.05], angle = [1.0, -0.8, 0.6, -1]

    private func build(_ scan: RoomScan, _ frames: [Keyframe], line: UInt = #line) throws -> (plan: FloorPlan, precision: Precision) {
        let r = try XCTUnwrap(Refiner().refine([scan], frames: frames), line: line)
        return (FloorPlan(scans: r.scans, precision: r.precision), r.precision)
    }

    func testBumpsAndHollowsAreFoundWhereTheyAre() throws {
        var studio = Studio.room
        // Mur 0 : de (5, 0) à (0, 0), pièce à gauche en le parcourant ; vu de la pièce, son bord gauche est donc sa fin.
        studio.dents = [(0, V2(1.5, 0.2), 0.3, 0.02), (4, V2(4.1, 1.1), 0.35, -0.025)]
        let scan = studio.plan(shift: shift, angle: angle), r = try XCTUnwrap(Refiner().refine([scan], frames: studio.scan(noise: 0.003, drift: 0.0004, laps: 2, tip: -0.35)))
        let plan = FloorPlan(scans: r.scans, precision: r.precision, reliefs: r.reliefs)
        let wall = try XCTUnwrap(plan.reliefs[scan.surfaces[0].id]), bump = try XCTUnwrap(wall.defects().first)
        XCTAssertEqual(bump.depth, 0.02, accuracy: 0.006)
        XCTAssertEqual(bump.at.x, 3.5, accuracy: 0.35); XCTAssertEqual(bump.at.y, 1.6, accuracy: 0.35)
        for i in 1..<4 { XCTAssertEqual(plan.reliefs[scan.surfaces[i].id]?.defects().count ?? 0, 0, "mur \(i)") }

        // Le sol est repéré dans le plan : le même point que dans la pièce, une fois le plan redressé.
        let ground = try XCTUnwrap(plan.reliefs[scan.id]), hole = try XCTUnwrap(ground.defects().first)
        XCTAssertEqual(hole.depth, -0.025, accuracy: 0.007)
        let corner = plan.bounds(storey: 0).min
        XCTAssertEqual(hole.at.x - corner.x, 4.1, accuracy: 0.4); XCTAssertEqual(hole.at.y - corner.y, 1.1, accuracy: 0.4)

        // Tout survit à l'enregistrement ; un relief abîmé ne fait pas perdre le plan.
        let saved = try JSONEncoder().encode(plan)
        XCTAssertEqual(try JSONDecoder().decode(FloorPlan.self, from: saved).reliefs, plan.reliefs)
        var broken = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        broken["reliefs"] = "abîmé"
        let kept = try JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: broken))
        XCTAssertEqual(kept.walls.count, 4); XCTAssertTrue(kept.reliefs.isEmpty)
    }

    func testFloorNeverAimedAtHasNoRelief() throws {
        let scan = Studio.room.plan(shift: shift, angle: angle), r = try XCTUnwrap(Refiner().refine([scan], frames: Studio.room.scan(noise: 0.003)))
        XCTAssertNil(r.reliefs[scan.id])
        XCTAssertEqual(r.reliefs.count, 4)
    }

    func testOneLeaningWallStandsOutFromTheOthers() throws {
        var studio = Studio.room
        // Tous penchent de 8 mm par mètre, erreur du LiDAR ; un seul penche vraiment, de 3 cm par mètre en plus.
        studio.tilts = [0.008, 0.008, 0.038, 0.008]
        let scan = studio.plan(shift: shift, angle: angle), r = try XCTUnwrap(Refiner().refine([scan], frames: studio.scan(noise: 0.003, laps: 2)))
        let plan = FloorPlan(scans: r.scans, precision: r.precision, reliefs: r.reliefs)
        for (i, s) in scan.surfaces.enumerated() {
            let l = try XCTUnwrap(plan.lean(of: s.id), "mur \(i)")
            XCTAssertEqual(l.value, i == 2 ? 0.075 : 0, accuracy: 0.012, "mur \(i)")
            XCTAssertEqual(abs(l.value) > l.margin, i == 2, "mur \(i), marge \(l.margin)")
        }
    }

    func testTooFewWallsSayNothingAboutPlumb() {
        var two = [UUID(): Relief(columns: 1, rows: 1, origin: .zero, values: [0], slope: V2(0, 0.02), slopeSigma: 0.001, sigma: 0), UUID(): Relief(columns: 1, rows: 1, origin: .zero, values: [0], slope: .zero, slopeSigma: 0.001, sigma: 0)]
        Relief.level(&two)
        XCTAssertTrue(two.values.allSatisfy { $0.slopeSigma == nil })
    }

    func testDepthImageKeepsOnlyUsefulPoints() throws {
        let f = Studio.room.scan(noise: 0)[0]
        XCTAssertGreaterThan(f.points.count, 300)
        for p in f.points {
            let w = f.pose.world(p.position)
            let gaps: [Double] = [w.x, w.x - 5, w.z, w.z - 4, w.y + 1.4, w.y - 1.1], off = gaps.map { abs($0) }.min()!
            XCTAssertLessThan(off, 0.002)
            // La normale regarde l'appareil.
            XCTAssertLessThan(dot(p.normal, p.position), 0)
        }
        // Points peu sûrs, trop loin, ou illisibles : rien.
        let c = DepthCamera(fx: 105, fy: 105, cx: 64, cy: 48, pose: f.pose)
        for (d, sure) in [(2.0, 1), (6, 2), (.nan, 2), (0, 2)] { XCTAssertTrue(Keyframe(time: 0, camera: c, width: 128, height: 96, depth: { _, _ in d }, confidence: { _, _ in sure }).points.isEmpty) }
    }

    func testWallsAreFoundAgainDespiteNoiseAndDrift() throws {
        let start = Studio.room.plan(shift: shift, angle: angle, height: 0.05), before = FloorPlan(scans: [start]), (p, precision) = try build(start, Studio.room.scan(drift: 0.0015))
        XCTAssertEqual(precision.walls.map { $0.views >= 5 }, [true, true, true, true])
        // Départ faux de 5 à 9 cm ; après calcul, moins de 1,5 cm.
        XCTAssertGreaterThan(before.walls.enumerated().map { abs($1.length - [5, 4, 5, 4][$0]) }.max()!, 0.05)
        for (i, w) in p.walls.enumerated() {
            XCTAssertEqual(w.length, [5, 4, 5, 4][i], accuracy: 0.015, "mur \(i)")
            XCTAssertLessThan(abs(w.length - [5, 4, 5, 4][i]), p.margin(wall: w.id), "marge du mur \(i)")
            XCTAssertLessThan(p.margin(wall: w.id), before.margin(wall: w.id))
        }
        XCTAssertEqual(p.rooms[0].area, 20, accuracy: 0.12)
        XCTAssertEqual(p.rooms[0].height, 2.5, accuracy: 0.008)
    }

    /// La correction du trajet doit servir : sans elle, une forte dérive se voit dans le plan.
    /// Repasser devant les mêmes murs est ce qui la révèle.
    func testDriftIsCorrected() throws {
        let start = Studio.room.plan(shift: shift, angle: angle), frames = Studio.room.scan(drift: 0.004, laps: 3)
        var rigid = Refiner()
        rigid.noise.drift = 1e-7; rigid.noise.turn = 1e-8
        func worst(_ r: Refiner) throws -> Double {
            let o = try XCTUnwrap(r.refine([start], frames: frames))
            return FloorPlan(scans: o.scans, precision: o.precision).walls.enumerated().map { abs($1.length - [5, 4, 5, 4][$0]) }.max()!
        }
        let with = try worst(Refiner()), without = try worst(rigid)
        XCTAssertLessThan(with, 0.035)
        XCTAssertLessThan(with, 0.7 * without)
    }

    /// Un iPhone qui voit tout 1 % trop petit : une vraie longueur redresse le reste.
    func testOneRealLengthRemovesAScaleError() throws {
        var (p, _) = try build(Studio.room.plan(shift: shift, angle: angle), Studio.room.scan(scale: 0.99))
        XCTAssertLessThan(p.walls[1].length, 3.98)
        try p.check(p.walls[0].id, actual: 5)
        XCTAssertEqual(p.walls[1].length, 4, accuracy: 0.012)
        XCTAssertEqual(p.rooms[0].area, 20, accuracy: 0.1)
        XCTAssertEqual(p.bias.scale, 0.0101, accuracy: 0.003)
        // Le scan suivant du même iPhone part déjà corrigé, sans aucune mesure.
        let learned = Bias.learned([try XCTUnwrap(p.observedBias)]), again = try XCTUnwrap(Refiner().refine([Studio.room.plan(shift: shift, angle: angle)], frames: Studio.room.scan(scale: 0.99, seed: 21)))
        let next = FloorPlan(scans: again.scans, precision: again.precision, bias: learned), naive = FloorPlan(scans: again.scans, precision: again.precision)
        XCTAssertEqual(learned.scale, 0.0101, accuracy: 0.004)
        XCTAssertEqual(next.walls[0].length, 5, accuracy: 0.03)
        XCTAssertLessThan(abs(next.walls[0].length - 5), abs(naive.walls[0].length - 5))
        XCTAssertLessThan(next.margin(wall: next.walls[0].id), naive.margin(wall: naive.walls[0].id))
    }

    /// Cloison de 7 cm vue des deux côtés : la face de la pièce, pas celle du couloir.
    func testThinPartitionKeepsItsOwnFace() throws {
        var both = Studio.room
        both.walls.append((V2(5.07, 0), V2(5.07, 4), -1.4, 1.1))
        let inside = Studio.room.scan(), outside = both.scan(center: V2(6.5, 2), radius: 0.7, seed: 9).map { f in var g = f; g.time += 100; return g }
        let (p, _) = try build(Studio.room.plan(shift: [0, 0, 0, -0.045], angle: [0, 0, 0, 0]), inside + outside + outside.map { f in var g = f; g.time += 100; return g })
        XCTAssertEqual(p.walls[0].length, 5, accuracy: 0.015)
    }

    /// Placard en saillie de 12 cm sur un quart du mur : c'est le mur qui compte.
    func testLargestSurfaceWins() throws {
        var s = Studio.room
        s.walls.append((V2(4.88, 1.6), V2(4.88, 0.4), -1.4, 1.1))
        let (p, _) = try build(Studio.room.plan(shift: [0, 0, 0, 0.05], angle: [0, 0, 0, 0]), s.scan())
        XCTAssertEqual(p.walls[0].length, 5, accuracy: 0.015)
    }

    func testUnseenWallStaysWhereItWas() throws {
        // Un écran devant le mur du fond : le LiDAR ne le voit jamais.
        var s = Studio.room
        s.walls.append((V2(4.5, 4), V2(4.5, 0), -1.4, 1.1))
        let start = Studio.room.plan(shift: [0, 0, 0, 0], angle: [0, 0, 0, 0]), (p, precision) = try build(start, s.scan())
        XCTAssertEqual(precision.walls[3].views, 0)
        XCTAssertEqual(p.walls[0].length, 5, accuracy: 0.015)
        XCTAssertGreaterThan(p.margin(wall: p.walls[0].id), p.margin(wall: p.walls[1].id))
        XCTAssertNil(Refiner().refine([start], frames: []))
        XCTAssertEqual(p.survey(of: p.walls[3].id), .asScanned)
        XCTAssertEqual(p.survey(of: p.walls[1].id), .remeasured)
        // Sans aucun point, le plan d'Apple reste, avec ses marges plus larges.
        let bare = Recording(scans: [start], frames: []).plan(bias: Bias(scale: 0.01, sigma: 0.004))
        XCTAssertNil(bare.precision)
        XCTAssertEqual(bare.walls[1].length, 4, accuracy: 1e-9)
        XCTAssertGreaterThan(bare.margin(wall: bare.walls[1].id), p.margin(wall: p.walls[1].id))
    }

    func testRawRecordingSurvivesTheFileAndRejectsDamage() throws {
        let r = Recording(scans: [Studio.room.plan(shift: shift, angle: angle)], frames: Array(Studio.room.scan().prefix(12))), d = try r.data, back = try Recording(data: d)
        XCTAssertEqual(back.frames.map(\.time), r.frames.map(\.time))
        XCTAssertEqual(back.frames.map(\.pose), r.frames.map(\.pose))
        XCTAssertEqual(back.frames.map(\.points), r.frames.map(\.points))
        XCTAssertEqual(back.scans[0].surfaces.map(\.id), r.scans[0].surfaces.map(\.id))
        XCTAssertEqual(back.plan().walls.map(\.length), r.plan().walls.map(\.length))
        XCTAssertThrowsError(try Recording(data: Data()))
        for n in [7, 11, 200, d.count / 2, d.count - 1] { XCTAssertThrowsError(try Recording(data: d.prefix(n))) }
        XCTAssertThrowsError(try Recording(data: d + [0]))
    }
    func testLongScansStayBounded() {
        var r = Recorder(limit: 100)
        for i in 0..<5000 { let t = Double(i) * 0.1; if r.wants(t) { r.add(Keyframe(time: t, pose: Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: .zero), points: [])) } }
        XCTAssertLessThanOrEqual(r.frames.count, 100)
        XCTAssertGreaterThan(r.frames.count, 40)
        // Tout le parcours est encore là, à intervalles presque réguliers.
        XCTAssertEqual(r.frames[0].time, 0)
        XCTAssertGreaterThan(r.frames.last!.time, 480)
        XCTAssertLessThan(zip(r.frames.dropFirst(), r.frames).map { $0.time - $1.time }.max()!, 15)
        r.forget(after: 100)
        XCTAssertLessThanOrEqual(r.frames.last!.time, 100)
        XCTAssertFalse(r.frames.isEmpty)
    }

    /// Le solveur pas à pas donne le même résultat qu'une résolution complète.
    func testArrowMatchesADenseSolver() throws {
        var g = Dice(state: 3), a = Arrow(nodes: 6, block: 2, shared: 3)
        let n = 15
        var h = [Double](repeating: 0, count: n * n), r = [Double](repeating: 0, count: n)
        func add(_ row: [(Int, Double)], _ z: Double, _ w: Double) { for (i, u) in row { for (j, v) in row { h[i * n + j] += w * u * v }; r[i] += w * u * z } }
        for k in 0..<6 { for _ in 0..<4 {
            let c = [g.normal(), g.normal()], s = [(0, g.normal()), (2, g.normal())], z = g.normal()
            a.add(k, c, s, z, 2); add([(2 * k, c[0]), (2 * k + 1, c[1])] + s.map { (12 + $0.0, $0.1) }, z, 2)
        } }
        for k in 0..<5 { for i in 0..<2 { a.chain(k, i, 0.3, 1.5); add([(2 * k + i, -1), (2 * k + 2 + i, 1)], 0.3, 1.5) } }
        a.add([(1, 1)], 0.2, 1); add([(13, 1)], 0.2, 1)
        let inverse = try XCTUnwrap(Dense.inverse(h, n)), x = (0..<n).map { i in (0..<n).reduce(0) { $0 + inverse[i * n + $1] * r[$1] } }, y = try XCTUnwrap(a.solve())
        for (u, v) in zip(x, y.nodes + y.shared) { XCTAssertEqual(u, v, accuracy: 1e-9) }
        for i in 0..<3 { for j in 0..<3 { XCTAssertEqual(y.covariance[i * 3 + j], inverse[(12 + i) * n + 12 + j], accuracy: 1e-9) } }
        XCTAssertNil(Dense.inverse([1, 2, 2, 1], 2))
    }
}
