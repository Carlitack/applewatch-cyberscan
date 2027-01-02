import Foundation

/// Réunit deux scans qui ont une partie en commun. L'iPhone connaît la verticale : il ne manque qu'un angle et une place.
/// Deux points montrés sur chaque scan donnent le départ, puis les surfaces communes s'ajustent l'une sur l'autre.
public struct Joiner: Sendable {
    /// Rotation autour de la verticale, comme `Skin.turned`, puis déplacement.
    public struct Motion: Sendable, Equatable {
        public var yaw = 0.0, shift = V3.zero
        public init(yaw: Double = 0, shift: V3 = .zero) { self.yaw = yaw; self.shift = shift }
        public func applied(to p: V3) -> V3 { turned(p) + shift }
        func turned(_ p: V3) -> V3 { let c = cos(yaw), s = sin(yaw); return V3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) }
        public func applied(to v: Viewpoint) -> Viewpoint { var o = v.turned(Float(yaw)); o.camera.pose.center += shift; o.moment = nil; return o }
    }
    public struct Match: Sendable, Equatable {
        public var motion: Motion
        /// Écart habituel entre les deux surfaces là où elles se recouvrent, et surface commune, en mètres.
        public var gap: Double, common: Double
        /// Rien n'empêche de glisser dans un sens : la partie commune n'a pas de murs dans deux directions.
        public var isLoose: Bool
    }
    public enum Problem: LocalizedError, Equatable {
        case close, different(Double), apart, rough(Double)
        public var errorDescription: String? {
            switch self {
            case .close: "Choisissez deux points plus éloignés l'un de l'autre, à plus de 50 cm."
            case .different(let d): "Ces points ne se correspondent pas : leur distance change de \(Units.centimetres(d)) d'un scan à l'autre. Remontrez les mêmes endroits, dans le même ordre."
            case .apart: "Les deux scans n'ont pas assez de surface en commun près de ces points. Il faut au moins 1 m² vu dans les deux."
            case .rough(let g): "Les surfaces communes ne se superposent pas : \(Units.centimetres(g)) d'écart. Vérifiez les points, ou refaites l'un des deux scans."
            }
        }
    }

    let base: Skin, other: Skin, fine: Cells, coarse: Cells
    /// `base` ne bouge pas.
    public init(_ base: Skin, _ other: Skin) {
        self.base = base; self.other = other
        fine = Cells(base, side: 0.05)
        coarse = Cells(base, side: 0.15, thin: 0.05)
    }

    /// Départ d'après les points montrés, dans le même ordre sur les deux scans.
    public static func start(_ a: [V3], _ b: [V3]) throws -> Motion {
        guard a.count == 2, b.count == 2 else { throw Problem.close }
        let u = a[1] - a[0], v = b[1] - b[0], lu = (u.x * u.x + u.z * u.z).squareRoot(), lv = (v.x * v.x + v.z * v.z).squareRoot()
        guard lu > 0.5, lv > 0.5 else { throw Problem.close }
        let gap = max(abs(lu - lv), abs(u.y - v.y))
        guard gap < 0.12 + 0.05 * lu else { throw Problem.different(gap) }
        var m = Motion(yaw: atan2(u.z, u.x) - atan2(v.z, v.x))
        m.shift = (a[0] + a[1]) / 2 - m.turned((b[0] + b[1]) / 2)
        return m
    }

    /// Ajuste les surfaces communes. Les points montrés gardent un peu de poids : ils retiennent ce que les surfaces ne disent pas.
    public func refined(_ start: Motion) throws -> Match {
        let n = other.positions.count
        guard n > 0, !base.isEmpty else { throw Problem.apart }
        // Toujours le même tirage : deux essais donnent le même résultat.
        func sample(_ most: Int) -> [Int] { let k = max(1, n / most); return stride(from: 0, to: n, by: k).map { min(n - 1, $0 + Int((UInt64($0) &* 0x9E37_79B9_7F4A_7C15) >> 32) % k) } }
        let few = sample(6000), many = sample(24_000)
        var m = start
        for (reach, points, grid, rounds) in [(Float(0.3), few, coarse, 8), (0.15, few, coarse, 8), (0.08, many, fine, 8), (0.05, many, fine, 10)] {
            for _ in 0..<rounds {
                let move = step(m, start, points, grid, reach)
                guard let move else { throw Problem.apart }
                m = move.motion
                if move.size < 1e-5 { break }
            }
        }
        // Constat final, sur les points les plus proches.
        var gaps: [Double] = [], look = [0.0, 0, 0, 0]
        for i in many {
            guard let h = near(m, i, fine, 0.06) else { continue }
            gaps.append(abs(h.gap))
            look[0] += h.normal.x * h.normal.x; look[1] += h.normal.z * h.normal.z; look[2] += h.normal.x * h.normal.z; look[3] += h.normal.y * h.normal.y
        }
        let common = other.area * Double(gaps.count) / Double(many.count)
        guard gaps.count > 100, common >= 1 else { throw Problem.apart }
        gaps.sort()
        let gap = gaps[gaps.count / 2], k = Double(gaps.count), half = (look[0] + look[1]) / 2 / k, spread = (pow((look[0] - look[1]) / 2 / k, 2) + pow(look[2] / k, 2)).squareRoot()
        guard gap <= 0.03 else { throw Problem.rough(gap) }
        return Match(motion: m, gap: gap, common: common, isLoose: half - spread < 0.03 || look[3] / k < 0.03)
    }

    private func moved(_ m: Motion, _ i: Int) -> (V3, V3) {
        let p = other.positions[i], q = other.normals[i]
        return (m.applied(to: V3(Double(p.x), Double(p.y), Double(p.z))), m.turned(V3(Double(q.x), Double(q.y), Double(q.z))))
    }
    /// Écart au plan de l'autre surface, à l'endroit le plus proche tourné du même côté.
    private func near(_ m: Motion, _ i: Int, _ grid: Cells, _ reach: Float) -> (gap: Double, normal: V3, at: V3)? {
        let (p, q) = moved(m, i)
        guard let k = grid.nearest(F3(Float(p.x), Float(p.y), Float(p.z)), F3(Float(q.x), Float(q.y), Float(q.z)), within: reach) else { return nil }
        let a = base.positions[k], b = base.normals[k], n = V3(Double(b.x), Double(b.y), Double(b.z))
        return (dot(n, p - V3(Double(a.x), Double(a.y), Double(a.z))), n, p)
    }
    private func step(_ m: Motion, _ start: Motion, _ points: [Int], _ grid: Cells, _ reach: Float) -> (motion: Motion, size: Double)? {
        var hits: [(gap: Double, normal: V3, at: V3)] = []
        for i in points { if let h = near(m, i, grid, reach) { hits.append(h) } }
        guard hits.count > 60 else { return nil }
        let c = hits.reduce(V3.zero) { $0 + $1.at } / Double(hits.count), width = max(0.005, hits.map { abs($0.gap) }.sorted()[hits.count / 2] * 3)
        var a = [Double](repeating: 0, count: 16), b = [Double](repeating: 0, count: 4), weight = 0.0
        for h in hits {
            // Un meuble déplacé entre les deux scans ne tire pas.
            let r = h.gap / width, w = r * r < 1 ? pow(1 - r * r, 2) : 0
            guard w > 0 else { continue }
            let e = h.at - c, j = [h.normal.z * e.x - h.normal.x * e.z, h.normal.x, h.normal.y, h.normal.z]
            for x in 0..<4 { b[x] -= w * j[x] * h.gap; for y in 0..<4 { a[x * 4 + y] += w * j[x] * j[y] } }
            weight += w
        }
        guard weight > 20 else { return nil }
        // Les surfaces, à 1 cm près, pèsent comme 200 points ; le départ, à 10 cm et 3° près, comme un seul.
        for x in 0..<16 { a[x] *= 200 / weight }
        for x in 0..<4 { b[x] *= 200 / weight }
        let hold = 0.01, turn = 0.0001 / 0.0027, back = start.applied(to: Self.inverse(m, c)) - c
        a[0] += turn; b[0] += turn * (start.yaw - m.yaw)
        for x in 0..<3 { a[(x + 1) * 5] += hold; b[x + 1] += hold * back[x] }
        guard let d = Painter.solve(a, b) else { return nil }
        let spin = Motion(yaw: d[0]), to = V3(d[1], d[2], d[3])
        var out = Motion(yaw: m.yaw + d[0])
        out.shift = spin.turned(m.shift - c) + c + to
        return (out, abs(d[0]) + norm(to))
    }
    /// Le point de l'autre scan qui se trouve en `p`.
    private static func inverse(_ m: Motion, _ p: V3) -> V3 { Motion(yaw: -m.yaw).turned(p - m.shift) }

    /// Une seule surface : le premier scan entier, et du second ce que le premier n'a pas.
    public func merged(_ m: Match) -> Skin {
        let reach = Float(min(0.05, max(0.02, m.gap * 3))), n = other.positions.count
        var out = base, place = [Int32](repeating: -1, count: n), isCovered = [Bool](repeating: false, count: n)
        let moved = (0..<n).map { i -> (F3, F3) in
            let (p, q) = self.moved(m.motion, i)
            return (F3(Float(p.x), Float(p.y), Float(p.z)), F3(Float(q.x), Float(q.y), Float(q.z)))
        }
        for i in 0..<n { isCovered[i] = fine.nearest(moved[i].0, moved[i].1, within: reach, facing: 0.3) != nil }
        for i in stride(from: 0, to: other.triangles.count, by: 3) {
            let t = [Int(other.triangles[i]), Int(other.triangles[i + 1]), Int(other.triangles[i + 2])]
            if t.allSatisfy({ isCovered[$0] }) { continue }
            for k in t {
                if place[k] < 0 { place[k] = Int32(out.positions.count); out.positions.append(moved[k].0); out.normals.append(moved[k].1); out.colours.append(other.colours[k]) }
                out.triangles.append(UInt32(place[k]))
            }
        }
        return out
    }
}

/// Points rangés par cases, pour trouver le plus proche sans les parcourir tous.
struct Cells: Sendable {
    let side: Float, low: F3, count: SIMD3<Int>
    private let starts: [Int32], order: [Int32], positions: [F3], normals: [F3]
    /// `thin` : un seul point par petit cube de cette taille.
    init(_ s: Skin, side want: Float, thin: Float? = nil) {
        let b = s.bounds, extent = b.max - b.min
        var side = want
        while Double(extent.x / side + 1) * Double(extent.y / side + 1) * Double(extent.z / side + 1) > 6_000_000 { side *= 1.5 }
        self.side = side; low = b.min; positions = s.positions; normals = s.normals
        let count = SIMD3(Int(extent.x / side) + 1, Int(extent.y / side) + 1, Int(extent.z / side) + 1)
        self.count = count
        var kept = Array(s.positions.indices)
        if let thin {
            var seen: Set<SIMD3<Int32>> = []
            kept = kept.filter { let p = (s.positions[$0] - b.min) / thin; return seen.insert(SIMD3(Int32(p.x), Int32(p.y), Int32(p.z))).inserted }
        }
        func cell(_ i: Int) -> Int { let p = (s.positions[i] - b.min) / side; return (min(count.z - 1, Int(p.z)) * count.y + min(count.y - 1, Int(p.y))) * count.x + min(count.x - 1, Int(p.x)) }
        var starts = [Int32](repeating: 0, count: count.x * count.y * count.z + 1)
        let cells = kept.map(cell)
        for c in cells { starts[c + 1] += 1 }
        for c in 1..<starts.count { starts[c] += starts[c - 1] }
        var next = starts, order = [Int32](repeating: 0, count: kept.count)
        for (k, c) in zip(kept, cells) { order[Int(next[c])] = Int32(k); next[c] += 1 }
        self.starts = starts; self.order = order
    }
    /// Le point le plus proche dont la surface regarde du même côté.
    func nearest(_ p: F3, _ n: F3, within reach: Float, facing: Float = 0.7) -> Int? {
        let q = p - low, r = F3(repeating: reach), a = (q - r) / side, b = (q + r) / side
        let from = SIMD3(max(0, Int(a.x.rounded(.down))), max(0, Int(a.y.rounded(.down))), max(0, Int(a.z.rounded(.down)))), to = SIMD3(min(count.x - 1, Int(b.x.rounded(.down))), min(count.y - 1, Int(b.y.rounded(.down))), min(count.z - 1, Int(b.z.rounded(.down))))
        guard from.x <= to.x, from.y <= to.y, from.z <= to.z else { return nil }
        var best = reach * reach, found: Int?
        for z in from.z...to.z { for y in from.y...to.y {
            // Les cases d'une même ligne se suivent.
            let row = (z * count.y + y) * count.x
            for k in Int(starts[row + from.x])..<Int(starts[row + to.x + 1]) {
                let i = Int(order[k]), e = positions[i] - p, d = dotted(e, e)
                if d < best, dotted(normals[i], n) > facing { best = d; found = i }
            }
        } }
        return found
    }
    /// Tous les points à moins de `reach` de cet endroit.
    @inline(__always) func each(around p: F3, within reach: Float, _ body: (Int, F3) -> Void) {
        let q = p - low, r = F3(repeating: reach), a = (q - r) / side, b = (q + r) / side
        guard all(b .>= 0), all(a .<= F3(Float(count.x), Float(count.y), Float(count.z))) else { return }
        let from = SIMD3(max(0, Int(a.x)), max(0, Int(a.y)), max(0, Int(a.z))), to = SIMD3(min(count.x - 1, Int(b.x)), min(count.y - 1, Int(b.y)), min(count.z - 1, Int(b.z)))
        guard from.x <= to.x, from.y <= to.y, from.z <= to.z else { return }
        for z in from.z...to.z { for y in from.y...to.y {
            let row = (z * count.y + y) * count.x
            for k in Int(starts[row + from.x])..<Int(starts[row + to.x + 1]) {
                let i = Int(order[k]), e = positions[i] - p
                if dotted(e, e) < reach * reach { body(i, e) }
            }
        } }
    }
}

extension SurveyArchive {
    /// Garde la réunion de deux scans comme un scan de plus, avec les photos et les notes des deux. Les originaux ne sont pas touchés.
    public func save(_ c: Capture, _ skin: Skin, joining a: Capture, _ b: Capture, _ m: Joiner.Motion, most: Int = 500) throws {
        try save(c, skin)
        let first = viewpoints(a.id, a.shape).map { $0.scaled(a.factor) }, second = viewpoints(b.id, b.shape).map { m.applied(to: $0.scaled(b.factor)) }
        let all = first.enumerated().map { (a.id, $0.offset, $0.element) } + second.enumerated().map { (b.id, $0.offset, $0.element) }
        // Trop de photos ne tiendraient pas en mémoire à la pose : on en garde à intervalles réguliers.
        let step = max(1, Double(all.count) / Double(most)), used = stride(from: 0.0, to: Double(all.count), by: step).map { all[min(all.count - 1, Int($0))] }
        for (i, u) in used.enumerated() { try FileManager.default.copyItem(at: photo(u.0, u.1), to: photo(c.id, i)); try keepLocal(photo(c.id, i)) }
        if !used.isEmpty { try save(used.map { var v = $0.2; v.moment = nil; return v }, for: c.id) }
        try copyPins(from: a.id, to: c.id) { $0 * a.factor }
        try copyPins(from: b.id, to: c.id) { m.applied(to: $0 * b.factor) }
    }
}
