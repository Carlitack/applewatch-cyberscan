import Foundation

/// Remesure un bâtiment à partir des points du LiDAR.
///
/// Le trajet donné par ARKit dérive et chaque image est un peu bruitée. Ici, les murs et la correction de chaque image se règlent **ensemble**,
/// par moindres carrés : un mur vu dix fois est un seul mur, ce qui oblige le trajet à rester cohérent.
/// Essayé sur les scans ARKitScenes, comparés au scanner laser des mêmes pièces.
public struct Refiner: Sendable {
    /// Écarts types supposés : profondeur d'une image sur un mur, dérive du trajet entre deux images espacées de 0,2 s.
    public struct Noise: Sendable { public var offset = 0.006, angle = 0.35 * Double.pi / 180, drift = 0.0015, turn = 0.02 * Double.pi / 180; public init() {} }
    public var noise = Noise()
    /// Trajets plus longs : les images se regroupent.
    public var limit = 1500
    public init() {}

    /// Mur tel que mesuré : normale tournée vers la pièce, décalages par rapport au mur de départ, repérés en son milieu.
    struct Wall { var id: UUID, middle: V2, angle: Double, offset = 0.0, half: Double, low: Double, high: Double, holes: [(ClosedRange<Double>, ClosedRange<Double>)], views = 0, rival: Double? = nil
        /// Sur le mur, hors de ses portes et fenêtres.
        func sees(_ along: Double, _ y: Double) -> Bool { abs(along) < half && y > low && y < high && !holes.contains { $0.0.contains(along) && $0.1.contains(y) } }
    }
    struct Result { var walls: [Wall], covariance: [Double], drift: Double }

    public struct Outcome: Sendable {
        public var scans: [RoomScan], precision: Precision
        /// Défauts des murs, et des sols sous l'identifiant de leur pièce. Un sol est repéré dans le plan redressé.
        public var reliefs: [UUID: Relief]
        /// Hauteur sous plafond de chaque pièce, repérée de même.
        public var ceilings: [UUID: Ceiling] = [:]
    }

    /// Rend les mêmes pièces, murs et hauteurs corrigés. Un mur trop peu vu reste où il était.
    public func refine(_ scans: [RoomScan], frames all: [Keyframe]) -> Outcome? { refine(scans, frames: all, facing: Self.interiors(scans)) }
    func refine(_ scans: [RoomScan], frames all: [Keyframe], facing: [UUID: V2]) -> Outcome? {
        let frames = all.filter { !$0.points.isEmpty }.sorted { $0.time < $1.time }
        guard frames.count >= 5 else { return nil }
        let nodes = (0..<frames.count).map { $0 / max(1, (frames.count + limit - 1) / limit) }
        let samples = Self.samples(frames, nodes)
        let priors = Self.walls(scans, samples, facing)
        guard let flat = solve(priors, samples, frames, nodes) else { return nil }
        let (levels, rise) = heights(scans, samples, frames, nodes, flat.path)
        var out = scans
        let moved = Dictionary(uniqueKeysWithValues: zip(priors, flat.result.walls).map { ($0.id, ($0, $1)) })
        for r in out.indices {
            let level = levels[scans[r].id]
            for s in out[r].surfaces.indices {
                let old = scans[r].surfaces[s]
                var pose = old.pose, height = old.height
                // Une ouverture suit son mur.
                if let (before, after) = moved[old.isWall ? old.id : old.parent ?? old.id], after.views >= Self.minimum {
                    let turn = after.angle - before.angle, c = cos(turn), s = sin(turn), n = V2(cos(after.angle), sin(after.angle))
                    let from = V2(pose.center.x, pose.center.z) - before.middle, to = before.middle + n * after.offset + V2(c * from.x - s * from.y, s * from.x + c * from.y)
                    func rotate(_ v: V3) -> V3 { V3(c * v.x - s * v.z, v.y, s * v.x + c * v.z) }
                    pose = Pose(x: rotate(pose.x), y: pose.y, z: rotate(pose.z), center: V3(to.x, pose.center.y, to.y))
                }
                if let level {
                    switch old.kind {
                    case .wall:
                        var low = pose.center.y - height / 2, high = low + height
                        if let f = level.floor, abs(f - low) < Self.gate { low = f }
                        if let c = level.ceiling, abs(c - high) < Self.gate { high = c }
                        height = high - low; pose.center.y = (low + high) / 2
                    case .floor: if let f = level.floor, abs(f - pose.center.y) < Self.gate { pose.center.y = f }
                    case .opening: break
                    }
                }
                out[r].surfaces[s].pose = pose; out[r].surfaces[s].height = height
            }
        }
        // La normale regarde la pièce ; le plan, lui, compte vers la gauche du mur.
        let along = Dictionary(uniqueKeysWithValues: scans.flatMap(\.surfaces).filter(\.isWall).map { ($0.id, V2($0.pose.x.x, $0.pose.x.z)) })
        let signs = priors.map { p in dotted(V2(cos(p.angle), sin(p.angle)), V2(-along[p.id]!.y, along[p.id]!.x)) < 0 ? -1.0 : 1.0 }, n = priors.count * 2
        var covariance = flat.result.covariance
        for i in 0..<n { for j in 0..<n { covariance[i * n + j] *= (i % 2 == 1 ? signs[i / 2] : 1) * (j % 2 == 1 ? signs[j / 2] : 1) } }
        let walls = flat.result.walls.map { w in Precision.Wall(id: w.id, pivot: w.middle + V2(cos(w.angle), sin(w.angle)) * w.offset, views: w.views >= Self.minimum ? w.views : 0, rival: w.rival) }
        let shapes = reliefs(out, flat.result.walls, samples, flat.path, rise, levels)
        return Outcome(scans: out, precision: Precision(walls: walls, covariance: covariance, drift: flat.result.drift, frames: frames.count, heights: levels.filter { $0.value.floor != nil && $0.value.ceiling != nil }.mapValues(\.sigma)),
                       reliefs: shapes.reliefs, ceilings: shapes.ceilings)
    }

    /// `trust` : confiance dans le mur de départ, à 6 cm près.
    static let minimum = 5, gate = 0.15, trust = 2 * 0.06 * 0.06

    // MARK: Points

    /// Tous les points, à plat dans des tableaux : c'est ce que les boucles relisent des dizaines de fois.
    struct Samples {
        var node: [Int32] = [], camera: [V2] = [], cameraHeight: [Double] = []
        /// De l'appareil au point, dans le repère du monde ; et la normale.
        var ray: [V2] = [], rise: [Double] = [], normal: [V2] = [], up: [Double] = [], range: [Double] = []
    }
    static func samples(_ frames: [Keyframe], _ nodes: [Int]) -> Samples {
        var s = Samples()
        for (f, k) in zip(frames, nodes) {
            let o = f.pose
            for p in f.points {
                let v = p.position, n = p.normal, r = o.x * v.x + o.y * v.y + o.z * v.z, m = o.x * n.x + o.y * n.y + o.z * n.z
                s.node.append(Int32(k)); s.camera.append(V2(o.center.x, o.center.z)); s.cameraHeight.append(o.center.y)
                s.ray.append(V2(r.x, r.z)); s.rise.append(r.y); s.normal.append(V2(m.x, m.z)); s.up.append(m.y); s.range.append(norm(v))
            }
        }
        return s
    }

    /// De quel côté de chaque mur se trouve sa pièce, si ses murs en font le tour.
    static func interiors(_ scans: [RoomScan]) -> [UUID: V2] {
        var out: [UUID: V2] = [:]
        for scan in scans {
            let w = scan.surfaces.filter(\.isWall).map { s -> FloorPlan.Wall in
                let c = V2(s.pose.center.x, s.pose.center.z), h = V2(s.pose.x.x, s.pose.x.z) * (s.width / 2)
                return FloorPlan.Wall(id: s.id, room: scan.id, start: c - h, end: c + h, base: 0, height: 0, storey: 0, isSure: true, isCurved: false)
            }
            let o = FloorPlan.outline(w)
            guard o.isClosed else { continue }
            for x in w where x.length > 0 {
                let t = (x.end - x.start) / x.length, n = V2(-t.y, t.x), c = (x.start + x.end) / 2, front = Polygon.contains(o.points, c + n * 0.15), back = Polygon.contains(o.points, c - n * 0.15)
                if front != back { out[x.id] = front ? n : -n }
            }
        }
        return out
    }

    /// Murs de départ. Seule compte la face tournée vers la pièce : derrière une cloison fine, l'autre face est à moins de 10 cm.
    static func walls(_ scans: [RoomScan], _ s: Samples, _ facing: [UUID: V2]) -> [Wall] {
        var out: [Wall] = []
        for scan in scans {
            for w in scan.surfaces where w.isWall && !w.isCurved {
                let along = V2(w.pose.x.x, w.pose.x.z), c = V2(w.pose.center.x, w.pose.center.z)
                guard norm(along) > 0.5, w.width > 0.3 else { continue }
                let t = along / norm(along), n = V2(-t.y, t.x)
                var side = facing[w.id].map { dotted($0, n) > 0 ? 1 : -1 } ?? 0
                // Contour ouvert : le côté où le scan a vu le plus de points.
                if side == 0 { for i in s.node.indices where abs(s.up[i]) < 0.25 {
                    let d = s.camera[i] + s.ray[i] - c, facing = dotted(s.normal[i], n)
                    if abs(facing) > 0.97, abs(dotted(d, n)) < 0.12, abs(dotted(d, t)) < w.width / 2 { side += facing > 0 ? 1 : -1 }
                } }
                let toward = side < 0 ? -n : n, tangent = V2(-toward.y, toward.x), low = w.pose.center.y - w.height / 2
                let holes = scan.surfaces.filter { !$0.isWall && $0.parent == w.id }.map { o -> (ClosedRange<Double>, ClosedRange<Double>) in
                    let x = dotted(V2(o.pose.center.x, o.pose.center.z) - c, tangent), y = o.pose.center.y
                    return ((x - o.width / 2 - 0.06)...(x + o.width / 2 + 0.06), (y - o.height / 2 - 0.06)...(y + o.height / 2 + 0.06))
                }
                // Sans la plinthe, ni l'angle du plafond.
                out.append(Wall(id: w.id, middle: c, angle: atan2(toward.y, toward.x), half: w.width / 2 - 0.08, low: low + 0.12, high: low + w.height - 0.05, holes: holes))
            }
        }
        return out
    }

    // MARK: Murs et trajet

    struct Path { var correction: [Double], pivot: V2 }

    private struct Sum { var n = 0.0, r = 0.0, s = 0.0, ss = 0.0, rs = 0.0, range = 0.0 }

    /// Inconnues : pour chaque image, une rotation et deux translations ; pour chaque mur, un angle et un décalage.
    func solve(_ priors: [Wall], _ s: Samples, _ frames: [Keyframe], _ nodes: [Int]) -> (result: Result, path: Path)? {
        let count = nodes.last! + 1, pivot = s.camera.reduce(V2.zero, +) / Double(max(1, s.camera.count))
        var walls = priors, x = [Double](repeating: 0, count: count * 3), covariance: [Double] = []
        let upright = s.node.indices.filter { abs(s.up[$0]) < 0.2 }
        guard !walls.isEmpty, !upright.isEmpty else { return nil }
        let steps = Self.steps(frames, nodes), anchor = count / 2
        for (j, p) in Self.peaks(walls, s, upright).enumerated() { walls[j].offset = p.offset; walls[j].rival = p.rival }
        let start = walls
        for window in [0.07, 0.06, 0.05, 0.04, 0.035, 0.035] {
            // Résumé de ce que chaque image voit de chaque mur.
            var sums = [Sum](repeating: Sum(), count: count * walls.count)
            let normals = walls.map { V2(cos($0.angle), sin($0.angle)) }
            var spin: [V2] = []
            for k in 0..<count { spin.append(V2(cos(x[k * 3]), sin(x[k * 3]))) }
            for i in upright {
                let k = Int(s.node[i]), c = spin[k], b = s.camera[i] - pivot + s.ray[i], n = s.normal[i]
                let p = V2(c.x * b.x - c.y * b.y, c.y * b.x + c.x * b.y) + pivot + V2(x[k * 3 + 1], x[k * 3 + 2]), m = V2(c.x * n.x - c.y * n.y, c.y * n.x + c.x * n.y), y = s.cameraHeight[i] + s.rise[i]
                for j in walls.indices {
                    let u = normals[j]
                    guard dotted(m, u) > 0.97 else { continue }
                    let d = p - walls[j].middle, r = dotted(d, u) - walls[j].offset
                    guard abs(r) < window else { continue }
                    let along = d.y * u.x - d.x * u.y
                    guard walls[j].sees(along, y) else { continue }
                    let q = k * walls.count + j
                    sums[q].n += 1; sums[q].r += r; sums[q].s += along; sums[q].ss += along * along; sums[q].rs += r * along; sums[q].range += s.range[i]
                }
            }
            struct Row { var k: Int, j: Int, a: [Double], g: [(Int, Double)], z: Double, sigma: Double }
            var rows: [Row] = []
            for j in walls.indices { walls[j].views = 0 }
            for k in 0..<count { for j in walls.indices {
                let v = sums[k * walls.count + j]
                guard v.n >= 25 else { continue }
                walls[j].views += 1
                let r = v.r / v.n, along = v.s / v.n, spread = max(0, v.ss / v.n - along * along), slope = spread > 1e-4 ? (v.rs / v.n - r * along) / spread : 0
                let u = normals[j], t = V2(-u.y, u.x), p = walls[j].middle + u * (walls[j].offset + r) + t * along, lever = p - pivot - V2(x[k * 3 + 1], x[k * 3 + 2]), range = v.range / v.n
                rows.append(Row(k: k, j: j, a: [u.y * lever.x - u.x * lever.y, u.x, u.y], g: [(2 * j, along), (2 * j + 1, -1)], z: -r, sigma: noise.offset * ((1 + range * range / 9) * (1 + 100 / v.n)).squareRoot()))
                rows.append(Row(k: k, j: j, a: [1, 0, 0], g: [(2 * j, -1)], z: slope, sigma: max(noise.angle, noise.offset / max(spread, 1e-4).squareRoot())))
            } }
            guard !rows.isEmpty else { return nil }
            // Poids révisés : une image ou un saut du trajet qui contredit le reste pèse de moins en moins.
            var step = [Double](repeating: 0, count: count * 3), shared = [Double](repeating: 0, count: walls.count * 2)
            for _ in 0..<5 {
                var a = Arrow(nodes: count, block: 3, shared: walls.count * 2)
                for r in rows {
                    let e = (r.a[0] * step[r.k * 3] + r.a[1] * step[r.k * 3 + 1] + r.a[2] * step[r.k * 3 + 2] + r.g.reduce(0) { $0 + $1.1 * shared[$1.0] } - r.z) / r.sigma
                    a.add(r.k, r.a, r.g, r.z, 1 / ((1 + e * e / 4) * r.sigma * r.sigma))
                }
                for k in 0..<(count - 1) { for i in 0..<3 {
                    let sigma = (i == 0 ? noise.turn : noise.drift) * steps[k].squareRoot(), z = x[k * 3 + i] - x[k * 3 + 3 + i], e = (step[k * 3 + 3 + i] - step[k * 3 + i] - z) / sigma
                    a.chain(k, i, z, 1 / ((1 + e * e / 16) * sigma * sigma))
                } }
                // Une image sert d'origine. Un mur peu vu reste près de son départ : à 1,5° et 10 cm près.
                for i in 0..<3 { var e = [0.0, 0, 0]; e[i] = 1; a.add(anchor, e, [], -x[anchor * 3 + i], 1e8) }
                for j in walls.indices { a.add([(2 * j, 1)], start[j].angle - walls[j].angle, 1 / (0.026 * 0.026)); a.add([(2 * j + 1, 1)], start[j].offset - walls[j].offset, 100) }
                guard let y = a.solve() else { return nil }
                step = y.nodes; shared = y.shared; covariance = y.covariance
            }
            for i in x.indices { x[i] += step[i] }
            for j in walls.indices { walls[j].angle += shared[2 * j]; walls[j].offset += shared[2 * j + 1] }
        }
        let drift = stride(from: 0, to: x.count, by: 3).map { norm(V2(x[$0 + 1], x[$0 + 2])) }.max() ?? 0
        return (Result(walls: walls, covariance: covariance, drift: drift), Path(correction: x, pivot: pivot))
    }
    /// Deux surfaces proches (placard, porte en retrait) se disputent souvent un mur : on part de celle qui porte
    /// le plus de points, pas de leur moyenne, et on signale l'autre : `rival` est l'écart entre les deux.
    private static func peaks(_ walls: [Wall], _ s: Samples, _ upright: [Int]) -> [(offset: Double, rival: Double?)] {
        let bins = 30, normals = walls.map { V2(cos($0.angle), sin($0.angle)) }
        var counts = [Double](repeating: 0, count: walls.count * bins)
        for i in upright {
            let p = s.camera[i] + s.ray[i], y = s.cameraHeight[i] + s.rise[i]
            for j in walls.indices where dotted(s.normal[i], normals[j]) > 0.97 {
                let d = p - walls[j].middle, r = dotted(d, normals[j]), along = d.y * normals[j].x - d.x * normals[j].y
                if abs(r) < gate, walls[j].sees(along, y) { counts[j * bins + min(bins - 1, Int((r + gate) / 0.01))] += 1 }
            }
        }
        return walls.indices.map { j in
            // Largeur de 5 cm : l'angle de départ et la dérive étalent la surface.
            let sum = (0..<bins).map { b in (max(0, b - 2)...min(bins - 1, b + 2)).reduce(0) { $0 + counts[j * bins + $1] } }
            func place(_ b: Int) -> Double { (Double(b) + 0.5) * 0.01 - gate }
            let score = sum.indices.map { sum[$0] * exp(-place($0) * place($0) / trust) }, best = score.indices.max { score[$0] < score[$1] }!
            guard score[best] > 0 else { return (0, nil) }
            // Une autre bosse, séparée par un creux.
            let other = sum.indices.filter { abs($0 - best) >= 6 && sum[$0] > 0.25 * sum[best] }.max { sum[$0] < sum[$1] }
            return (place(best), other.map { abs(place($0) - place(best)) })
        }
    }
    /// Temps entre deux nœuds, en pas de 0,2 s.
    private static func steps(_ frames: [Keyframe], _ nodes: [Int]) -> [Double] {
        var sum = [Double](repeating: 0, count: nodes.last! + 1), n = sum
        for (f, k) in zip(frames, nodes) { sum[k] += f.time; n[k] += 1 }
        let mean = zip(sum, n).map { (total: Double, count: Double) -> Double in total / count }
        return zip(mean.dropFirst(), mean).map { (now: Double, before: Double) -> Double in max(1, (now - before) / 0.2) }
    }

    // MARK: Sols et plafonds

    struct Level { var floor: Double?; var ceiling: Double?; var sigma: Double }

    /// Même principe en hauteur : sols et plafonds sont des plans, l'altitude de chaque image se corrige.
    func heights(_ scans: [RoomScan], _ s: Samples, _ frames: [Keyframe], _ nodes: [Int], _ path: Path) -> (levels: [UUID: Level], rise: [Double]) {
        struct Slab { var room: UUID, isCeiling: Bool, height: Double, low: V2, high: V2, views = 0 }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        var slabs: [Slab] = []
        for scan in scans {
            let w = scan.surfaces.filter(\.isWall)
            guard !w.isEmpty else { continue }
            let ends = w.flatMap { [V2($0.pose.center.x - $0.pose.x.x * $0.width / 2, $0.pose.center.z - $0.pose.x.z * $0.width / 2), V2($0.pose.center.x + $0.pose.x.x * $0.width / 2, $0.pose.center.z + $0.pose.x.z * $0.width / 2)] }
            let low = ends.reduce(ends[0], pointwiseMin), high = ends.reduce(ends[0], pointwiseMax)
            slabs.append(Slab(room: scan.id, isCeiling: false, height: median(w.map { $0.pose.center.y - $0.height / 2 }), low: low, high: high))
            slabs.append(Slab(room: scan.id, isCeiling: true, height: median(w.map { $0.pose.center.y + $0.height / 2 }), low: low, high: high))
        }
        let count = nodes.last! + 1, steps = Self.steps(frames, nodes), level = s.node.indices.filter { abs(s.up[$0]) > 0.97 }
        guard !slabs.isEmpty, !level.isEmpty else { return ([:], []) }
        var x = [Double](repeating: 0, count: count), covariance: [Double] = []
        for window in [Self.gate, 0.09, 0.06, 0.04, 0.03] {
            var sums = [Sum](repeating: Sum(), count: count * slabs.count)
            for i in level {
                let k = Int(s.node[i]), y = s.cameraHeight[i] + s.rise[i] + x[k], p = s.camera[i] + s.ray[i]
                for j in slabs.indices where slabs[j].isCeiling == (s.up[i] < 0) {
                    let r = y - slabs[j].height
                    guard abs(r) < window, p.x > slabs[j].low.x, p.y > slabs[j].low.y, p.x < slabs[j].high.x, p.y < slabs[j].high.y else { continue }
                    let q = k * slabs.count + j
                    sums[q].n += 1; sums[q].r += r; sums[q].range += s.range[i]
                }
            }
            var rows: [(k: Int, j: Int, r: Double, sigma: Double)] = []
            for j in slabs.indices { slabs[j].views = 0 }
            for k in 0..<count { for j in slabs.indices {
                let v = sums[k * slabs.count + j]
                guard v.n >= 25 else { continue }
                slabs[j].views += 1
                let range = v.range / v.n
                rows.append((k, j, v.r / v.n, noise.offset * ((1 + range * range / 9) * (1 + 100 / v.n)).squareRoot()))
            } }
            guard !rows.isEmpty else { return ([:], []) }
            var step = [Double](repeating: 0, count: count), shared = [Double](repeating: 0, count: slabs.count)
            for _ in 0..<5 {
                var a = Arrow(nodes: count, block: 1, shared: slabs.count)
                for r in rows { let e = (step[r.k] - shared[r.j] + r.r) / r.sigma; a.add(r.k, [1], [(r.j, -1)], -r.r, 1 / ((1 + e * e / 4) * r.sigma * r.sigma)) }
                for k in 0..<(count - 1) {
                    let sigma = noise.drift * steps[k].squareRoot(), z = x[k] - x[k + 1], e = (step[k + 1] - step[k] - z) / sigma
                    a.chain(k, 0, z, 1 / ((1 + e * e / 16) * sigma * sigma))
                }
                a.add(count / 2, [1], [], -x[count / 2], 1e8)
                for j in slabs.indices { a.add([(j, 1)], 0, 1) }
                guard let y = a.solve() else { return ([:], []) }
                step = y.nodes; shared = y.shared; covariance = y.covariance
            }
            for i in x.indices { x[i] += step[i] }
            for j in slabs.indices { slabs[j].height += shared[j] }
        }
        var out: [UUID: Level] = [:]
        for j in stride(from: 0, to: slabs.count, by: 2) {
            let n = slabs.count, v = covariance[j * n + j] + covariance[(j + 1) * n + j + 1] - 2 * covariance[j * n + j + 1]
            out[slabs[j].room] = Level(floor: slabs[j].views >= Self.minimum ? slabs[j].height : nil, ceiling: slabs[j + 1].views >= Self.minimum ? slabs[j + 1].height : nil, sigma: max(0, v).squareRoot())
        }
        return (out, x)
    }
}
extension RoomScan.Surface { var isWall: Bool { if case .wall = kind { true } else { false } } }
