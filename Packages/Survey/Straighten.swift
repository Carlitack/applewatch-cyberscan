import Foundation

/// Redresse le trajet d'un scan. En marchant, l'iPhone se décale peu à peu : un mur vu au début et à la fin se dédouble.
///
/// Les endroits plats vus à plusieurs moments servent de repères : on cherche les petites corrections, lisses le long du trajet,
/// qui les remettent d'accord. Une seule surface par endroit, un seul calcul pour tout le trajet.
///
/// Contre un laser, sur 30 vraies pièces : les gros écarts tombent de 31 à 20 mm, mais l'écart médian ne baisse que si une longueur
/// au mètre ruban règle aussi la taille du scan (7,6 → 5,8 mm). Le scan redressé ne sert donc qu'avec elle.
public struct Straightener: Sendable {
    /// Ce qu'on sait d'avance : dérive entre deux repères du trajet, verticale, et bruit d'un petit bout de surface.
    public struct Trust: Sendable {
        public var drift = 0.0015, turn = 0.03 * Double.pi / 180, tilt = 0.1 * Double.pi / 180, patch = 0.004, pixel = 0.015
        /// Grandes surfaces : bruit, pente permise et taille des morceaux.
        public var slab = 0.01, lean = 0.05, wide = 0.7
        /// Longueur totale du trajet, que l'iPhone mesure bien.
        public var pace = 0.0003
        /// Après une coupure, l'iPhone se repère à nouveau.
        public var freshDrift = 0.03, freshTurn = 1 * Double.pi / 180
        public init() {}
    }
    /// Un bout de surface plat vu pendant un court moment.
    private struct Patch { var step: Int, share: Double, p: V3, n: V3, count: Double }
    private struct Spot: Hashable { var x: Int32, y: Int32, z: Int32, side: Int8 }

    /// Correction de chaque image, à appliquer à sa pose. `before` et `after` : écart médian entre les passages, en mètres.
    public struct Outcome: Sendable { public var nudges: [Nudge], before: Double, after: Double }

    private let trust: Trust
    /// Repères le long du trajet : l'image et sa place.
    private var marks: [Int] = [], spots: [V3] = [], centres: [V3] = [], patches: [Patch] = []
    /// Tronçons au bout desquels le trajet reprend après une coupure.
    private var gaps: Set<Int> = []

    /// `fresh` : images où le trajet reprend après une coupure.
    public init?(_ frames: [Keyframe], fresh: Set<Int> = [], trust: Trust = Trust(), most: Int = 240) {
        self.trust = trust
        guard frames.count > 20 else { return nil }
        // Un repère tous les 25 cm ou 12 degrés ; plus espacés si le trajet est long.
        var spacing = 1.0
        repeat {
            marks = [0]
            var way = 0.0
            for i in 1..<frames.count {
                // Un repère de chaque côté d'une coupure : rien ne passe de l'un à l'autre.
                if fresh.contains(i) { if marks.last! < i - 1 { marks.append(i - 1) }; marks.append(i); way = 0; continue }
                let a = frames[i - 1].pose, b = frames[i].pose, c = (dot(a.x, b.x) + dot(a.y, b.y) + dot(a.z, b.z) - 1) / 2
                way += norm(a.center - b.center) / 0.25 + acos(max(-1, min(1, c))) / 0.21
                if way > spacing { marks.append(i); way = 0 }
            }
            if marks.last! < frames.count - 1 { marks.append(frames.count - 1) }
            spacing *= 1.3
        } while marks.count > most
        guard marks.count > 3 else { return nil }
        gaps = Set((1..<marks.count).filter { fresh.contains(marks[$0]) })
        centres = frames.map(\.pose.center); spots = marks.map { frames[$0].pose.center }
        for s in 0..<(marks.count - 1) { gather(frames, s) }
    }

    /// Points d'un tronçon réunis par petits cubes de 8 cm, face par face.
    private mutating func gather(_ frames: [Keyframe], _ s: Int) {
        var sums: [Spot: (n: Double, p: V3, normal: V3, share: Double)] = [:]
        let first = marks[s], last = marks[s + 1]
        for i in first..<(s == marks.count - 2 ? last + 1 : last) {
            let f = frames[i], share = Double(i - first) / Double(last - first)
            for q in f.points {
                let p = f.pose.world(q.position), n = f.pose.world(q.normal) - f.pose.center, k = Self.spot(p, n, 0.08, .zero)
                var e = sums[k] ?? (0, .zero, .zero, 0)
                e.n += 1; e.p += p; e.normal += n; e.share += share
                sums[k] = e
            }
        }
        for e in sums.values where e.n >= 5 {
            let l = norm(e.normal)
            if l > 0.96 * e.n { patches.append(Patch(step: s, share: e.share / e.n, p: e.p / e.n, n: e.normal / l, count: e.n)) }
        }
    }
    private static func spot(_ p: V3, _ n: V3, _ size: Double, _ shift: V3) -> Spot {
        let q = (p + shift) / size, a = V3(abs(n.x), abs(n.y), abs(n.z)), axis = a.x >= a.y && a.x >= a.z ? 0 : a.y >= a.z ? 1 : 2
        return Spot(x: Int32(q.x.rounded(.down)), y: Int32(q.y.rounded(.down)), z: Int32(q.z.rounded(.down)), side: Int8(n[axis] > 0 ? axis : axis + 3))
    }

    /// Rotation et déplacement d'un moment du trajet, autour de `c`.
    private func motion(_ x: [Double], _ s: Int, _ share: Double, at c: V3) -> (turn: V3, move: V3) {
        func part(_ k: Int) -> (V3, V3) { let w = V3(x[k * 6], x[k * 6 + 1], x[k * 6 + 2]); return (w, V3(x[k * 6 + 3], x[k * 6 + 4], x[k * 6 + 5]) + cross(w, c - spots[k])) }
        let a = part(s), b = part(s + 1)
        return (a.0 * (1 - share) + b.0 * share, a.1 * (1 - share) + b.1 * share)
    }
    private func nudge(_ x: [Double], _ s: Int, _ share: Double, at c: V3) -> Nudge {
        let m = motion(x, s, share, at: c)
        var n = Nudge()
        n.add(turn: m.turn, move: m.move, around: c)
        return n
    }

    public func solve(rounds: Int = 14) -> Outcome? {
        let K = marks.count, size = K * 6
        var x = [Double](repeating: 0, count: size), first = 0.0, last = 0.0
        for round in 0..<rounds {
            let t = Double(round) / Double(rounds - 1), cell = 0.24 - 0.10 * t, loose = 0.05 * (1 - t) + 0.012 * t
            // La grille bouge à chaque tour : aucun bord de cube ne tombe toujours au même endroit.
            let shift = V3(Double(round * 7 % 11) / 11, Double(round * 5 % 11) / 11, Double(round * 3 % 11) / 11) * cell
            var H = [Double](repeating: 0, count: size * size), g = [Double](repeating: 0, count: size)
            prior(x, &H, &g)
            let gap = match(x, cell, shift, loose, sigma: trust.patch, lean: trust.lean, &H, &g)
            if trust.slab > 0 { _ = match(x, trust.wide, shift * (trust.wide / cell), loose, sigma: trust.slab, lean: 1, &H, &g) }
            if round == 0 { first = gap }
            last = gap
            guard let d = Self.solve(H, g, size) else { return nil }
            for i in 0..<size { x[i] -= d[i] }
        }
        var out: [Nudge] = []
        for s in 0..<(K - 1) { for i in marks[s]..<(s == K - 2 ? marks[s + 1] + 1 : marks[s + 1]) {
            out.append(nudge(x, s, Double(i - marks[s]) / Double(marks[s + 1] - marks[s]), at: centres[i]))
        } }
        return Outcome(nudges: out, before: first, after: last)
    }

    /// Le trajet d'ARKit est presque juste : d'un repère au suivant, il ne dérive que de quelques millimètres.
    private func prior(_ x: [Double], _ H: inout [Double], _ g: inout [Double]) {
        let size = x.count
        func add(_ row: [(Int, Double)], _ target: Double, _ sigma: Double) {
            let w = 1 / (sigma * sigma), r = row.reduce(-target) { $0 + $1.1 * x[$1.0] }
            for (i, a) in row { g[i] += w * a * r; for (j, b) in row { H[i * size + j] += w * a * b } }
        }
        // Le premier repère ne bouge pas : le scan reste où l'iPhone l'a placé.
        for i in 0..<3 { add([(i, 1)], 0, i == 1 ? 1e-5 : trust.tilt); add([(3 + i, 1)], 0, 1e-5) }
        // L'iPhone mesure bien les longueurs qu'il parcourt : redresser ne doit ni raccourcir ni allonger le trajet.
        let steps = (1..<marks.count).map { gaps.contains($0) ? .zero : spots[$0] - spots[$0 - 1] }, all = steps.reduce(1e-6) { $0 + dot($1, $1) }
        var walk = [Double](repeating: 0, count: size)
        for (k, d) in steps.enumerated() { for i in 0..<3 { walk[(k + 1) * 6 + 3 + i] += d[i] / all; walk[k * 6 + 3 + i] -= d[i] / all } }
        add(walk.enumerated().filter { $0.element != 0 }.map { ($0.offset, $0.element) }, 0, trust.pace)
        for k in 0..<marks.count {
            for i in 0..<3 { add([(k * 6 + i, 1)], 0, i == 1 ? 1 : trust.tilt) }
            guard k > 0 else { continue }
            let a = (k - 1) * 6, b = k * 6, d = spots[k] - spots[k - 1], turn = gaps.contains(k) ? trust.freshTurn : trust.turn, drift = gaps.contains(k) ? trust.freshDrift : trust.drift
            for i in 0..<3 { add([(b + i, 1), (a + i, -1)], 0, turn) }
            // Le déplacement du second repère, moins celui que la rotation du premier lui donnerait.
            add([(b + 3, 1), (a + 3, -1), (a + 1, -d.z), (a + 2, d.y)], 0, drift)
            add([(b + 4, 1), (a + 4, -1), (a + 2, -d.x), (a, d.z)], 0, drift)
            add([(b + 5, 1), (a + 5, -1), (a, -d.y), (a + 1, d.x)], 0, drift)
        }
    }

    /// Chaque endroit n'a qu'une surface plate : sa place et sa pente sont éliminées du calcul, seuls restent les écarts entre passages.
    private func match(_ x: [Double], _ cell: Double, _ shift: V3, _ loose: Double, sigma: Double, lean: Double, _ H: inout [Double], _ g: inout [Double]) -> Double {
        let size = x.count
        var groups: [Spot: [Int]] = [:]
        var moved: [(p: V3, n: V3)] = []
        moved.reserveCapacity(patches.count)
        for (i, q) in patches.enumerated() {
            let c = spots[q.step], n = nudge(x, q.step, q.share, at: c), p = n.turn(q.p) + n.move, m = n.turn(q.n)
            moved.append((p, m)); groups[Self.spot(p, m, cell, shift), default: []].append(i)
        }
        var gaps: [Double] = []
        for list in groups.values where list.count > 1 {
            var mean = V3.zero, low = Int.max, high = 0
            for i in list { mean += moved[i].n * patches[i].count; low = min(low, patches[i].step); high = max(high, patches[i].step) }
            guard high > low + 1 else { continue }
            mean /= norm(mean)
            let good = list.filter { dot(moved[$0].n, mean) > 0.94 }
            guard good.count > 1 else { continue }
            let centre = good.reduce(V3.zero) { $0 + moved[$1].p } / Double(good.count)
            var side = cross(mean, abs(mean.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)); side /= norm(side)
            let up = cross(mean, side), base = good.map { 1 / (sigma * sigma + trust.pixel * trust.pixel / patches[$0].count) }
            // Ce qui décrit la surface : sa hauteur, puis ses deux pentes.
            let shape = good.map { let d = moved[$0].p - centre; return V3(1, dot(d, side), dot(d, up)) }, r = good.map { dot(moved[$0].p - centre, mean) }
            // Place la plus partagée, puis chaque passage compte d'autant moins qu'il en est loin.
            var plane = V3(r.sorted()[r.count / 2], 0, 0), w = base, inverse = [V3](repeating: .zero, count: 3)
            for _ in 0..<4 {
                for i in r.indices { let e = (r[i] - dot(plane, shape[i])) / loose; w[i] = base[i] / ((1 + e * e) * (1 + e * e)) }
                var a = V3(1e-9, 0, 0), b = V3(0, 1 / (lean * lean), 0), c = V3(0, 0, 1 / (lean * lean)), y = V3.zero
                for i in r.indices { let f = shape[i] * w[i]; a += f * shape[i].x; b += f * shape[i].y; c += f * shape[i].z; y += f * r[i] }
                let bc = cross(b, c), ca = cross(c, a), ab = cross(a, b), det = dot(a, bc)
                guard det > 0 else { break }
                inverse = [bc / det, ca / det, ab / det]
                plane = V3(dot(V3(inverse[0].x, inverse[1].x, inverse[2].x), y), dot(V3(inverse[0].y, inverse[1].y, inverse[2].y), y), dot(V3(inverse[0].z, inverse[1].z, inverse[2].z), y))
            }
            var row: [Int: [V3]] = [:]
            for (j, i) in good.enumerated() {
                let q = patches[i], e = r[j] - dot(plane, shape[j])
                gaps.append(abs(e))
                var parts: [(k: Int, a: [Double])] = []
                for (s, k) in [(1 - q.share, q.step), (q.share, q.step + 1)] {
                    let turn = cross(moved[i].p - spots[k], mean) * s
                    parts.append((k, [turn.x, turn.y, turn.z, mean.x * s, mean.y * s, mean.z * s]))
                }
                for (k, a) in parts {
                    for u in 0..<6 where a[u] != 0 { g[k * 6 + u] += w[j] * a[u] * e; for (l, b) in parts { for v in 0..<6 { H[(k * 6 + u) * size + l * 6 + v] += w[j] * a[u] * b[v] } } }
                    var s = row[k] ?? [V3](repeating: .zero, count: 6)
                    for c in 0..<6 { s[c] += shape[j] * (w[j] * a[c]) }
                    row[k] = s
                }
            }
            for (k, a) in row {
                let f = a.map { v in V3(dot(inverse[0], v), dot(inverse[1], v), dot(inverse[2], v)) }
                for (l, b) in row { for u in 0..<6 { for v in 0..<6 { H[(k * 6 + u) * size + l * 6 + v] -= dot(f[u], b[v]) } } }
            }
        }
        gaps.sort()
        return gaps.isEmpty ? 0 : gaps[gaps.count / 2]
    }

    /// Cholesky, sur une matrice symétrique positive.
    private static func solve(_ A: [Double], _ b: [Double], _ n: Int) -> [Double]? {
        var L = A, y = b
        let isFine = L.withUnsafeMutableBufferPointer { L in
            for i in 0..<n {
                for j in 0...i {
                    var s = L[i * n + j]
                    let p = L.baseAddress! + i * n, q = L.baseAddress! + j * n
                    var k = 0
                    var sum = SIMD8<Double>.zero
                    while k + 8 <= j { sum += UnsafeRawPointer(p + k).loadUnaligned(as: SIMD8<Double>.self) * UnsafeRawPointer(q + k).loadUnaligned(as: SIMD8<Double>.self); k += 8 }
                    s -= sum.sum()
                    while k < j { s -= p[k] * q[k]; k += 1 }
                    if i == j { guard s > 0 else { return false }; L[i * n + i] = s.squareRoot() } else { L[i * n + j] = s / L[j * n + j] }
                }
            }
            return true
        }
        guard isFine else { return nil }
        for i in 0..<n { for k in 0..<i { y[i] -= L[i * n + k] * y[k] }; y[i] /= L[i * n + i] }
        for i in stride(from: n - 1, through: 0, by: -1) { y[i] /= L[i * n + i]; for k in 0..<i { y[k] -= L[i * n + k] * y[i] } }
        return y
    }
}

extension Keyframe {
    /// Points sûrs d'une image, un sur cinq, dans toutes les directions.
    public init(_ f: DepthFrame, time: Double) {
        self.init(time: time, pose: f.camera.pose, points: [])
        let slant = Volume.slants(f, reach: 4), c = f.camera
        func at(_ u: Int, _ v: Int) -> V3 { let d = Double(f.depth[v * f.width + u]); return V3((Double(u) - c.cx) / c.fx * d, -(Double(v) - c.cy) / c.fy * d, -d) }
        for v in stride(from: 4, to: f.height - 4, by: 5) { for u in stride(from: 4, to: f.width - 4, by: 5) {
            let i = v * f.width + u
            guard slant[i] > 0.35, f.confidence[i] >= 2 else { continue }
            let p = at(u, v), n = cross(at(u + 3, v) - at(u - 3, v), at(u, v + 3) - at(u, v - 3)), l = norm(n)
            if l > 1e-9 { points.append(Point(p, normal: n / (dot(n, p) > 0 ? -l : l))) }
        } }
    }
}
