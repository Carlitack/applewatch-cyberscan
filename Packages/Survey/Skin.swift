import Foundation

public typealias F3 = SIMD3<Float>

/// Surface en couleurs : des sommets et des triangles, en mètres, y vers le haut.
public struct Skin: Sendable, Equatable {
    public var positions: [F3] = [], normals: [F3] = []
    /// Rouge, vert, bleu, puis qualité du relevé : 255 quand l'endroit a été vu de près et plusieurs fois.
    public var colours: [SIMD4<UInt8>] = []
    public var triangles: [UInt32] = []
    public init() {}
    public var isEmpty: Bool { triangles.isEmpty }
    public var bounds: (min: F3, max: F3) {
        guard let f = positions.first else { return (.zero, .zero) }
        return positions.reduce((f, f)) { (pointwiseMin($0.0, $1), pointwiseMax($0.1, $1)) }
    }
    /// Surface totale, en mètres carrés.
    public var area: Double {
        stride(from: 0, to: triangles.count, by: 3).reduce(0.0) { sum, i in
            let a = positions[Int(triangles[i])], u = positions[Int(triangles[i + 1])] - a, v = positions[Int(triangles[i + 2])] - a
            return sum + Double(length(crossed(u, v))) / 2
        }
    }

    /// Retire les morceaux qui flottent : moins de `share` du plus grand, et moins de `least` mètres.
    /// `faint` : retire aussi ceux de moins de 40 cm dont la qualité moyenne est sous ce seuil, à peine entrevus.
    public func cleaned(share: Double = 0.01, faint: Int = 0, least: Float = 0.2) -> Skin {
        var parent = Array(0..<Int32(positions.count))
        func root(_ i: Int32) -> Int32 {
            var i = i
            while parent[Int(i)] != i { parent[Int(i)] = parent[Int(parent[Int(i)])]; i = parent[Int(i)] }
            return i
        }
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let a = root(Int32(triangles[i]))
            for k in 1...2 { let b = root(Int32(triangles[i + k])); if a != b { parent[Int(b)] = a } }
        }
        var size = [Int](repeating: 0, count: positions.count), low = positions, high = positions
        for i in stride(from: 0, to: triangles.count, by: 3) { size[Int(root(Int32(triangles[i])))] += 1 }
        for i in positions.indices { let r = Int(root(Int32(i))); low[r] = pointwiseMin(low[r], positions[i]); high[r] = pointwiseMax(high[r], positions[i]) }
        let most = size.max() ?? 0
        var trust = [Int](repeating: 0, count: faint > 0 ? positions.count : 0), number = trust
        if faint > 0 { for i in positions.indices { let r = Int(root(Int32(i))); trust[r] += Int(colours[i].w); number[r] += 1 } }
        return kept { i in
            let r = Int(root(Int32(i))), span = (high[r] - low[r]).max()
            if faint > 0, span < 0.4, size[r] < most, trust[r] < faint * number[r] { return false }
            return Double(size[r]) >= share * Double(most) || span >= least
        }
    }

    /// Angle des murs avec les axes, en radians, de -45° à 45°. Nul si aucune direction ne domine.
    public var wallAngle: Float {
        // Surface tournée vers chaque degré, à 90° près : les murs d'une pièce tombent au même endroit.
        var bins = [Double](repeating: 0, count: 90), sides: [(at: Int, turn: Int, angle: Double, area: Double)] = []
        let quarter = Double.pi / 2
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let a = positions[Int(triangles[i])], n = crossed(positions[Int(triangles[i + 1])] - a, positions[Int(triangles[i + 2])] - a), l = length(n)
            guard l > 0, abs(n.y) < 0.2 * l else { continue }
            let t = atan2(Double(n.z), Double(n.x)), q = (t / quarter).rounded(.down), m = t - q * quarter
            bins[min(89, Int(m / quarter * 90))] += Double(l); sides.append((i, Int(q) + 4, m, Double(l)))
        }
        // Fenêtre large : au centimètre près, le bruit étale les triangles d'un même mur sur une vingtaine de degrés.
        func around(_ i: Int) -> Double { (-6...6).reduce(0.0) { $0 + bins[(i + $1 + 90) % 90] * Double(7 - abs($1)) } }
        let total = bins.reduce(0, +), peak = (0..<90).max { around($0) < around($1) } ?? 0
        guard total > 0 else { return 0 }
        let middle = (Double(peak) + 0.5) / 90 * quarter
        // Un petit triangle penche au gré du bruit. Un morceau de mur de 50 cm, lui, a une direction sûre : celle de la ligne qu'il trace au sol.
        struct Piece: Hashable { var x: Int32, y: Int32, z: Int32, side: Int }
        var pieces: [Piece: (w: Double, x: Double, z: Double, xx: Double, zz: Double, xz: Double)] = [:]
        for t in sides {
            let q = ((t.angle - middle) / quarter).rounded(), i = t.at
            guard abs(t.angle - middle - q * quarter) < 0.35 else { continue }
            let p = (positions[Int(triangles[i])] + positions[Int(triangles[i + 1])] + positions[Int(triangles[i + 2])]) / 3, x = Double(p.x), z = Double(p.z)
            func cell(_ v: Float) -> Int32 { Int32((v / 0.5).rounded(.down)) }
            let key = Piece(x: cell(p.x), y: cell(p.y), z: cell(p.z), side: (t.turn + Int(q) + 4) % 4)
            var e = pieces[key] ?? (0, 0, 0, 0, 0, 0)
            e.w += t.area; e.x += t.area * x; e.z += t.area * z; e.xx += t.area * x * x; e.zz += t.area * z * z; e.xz += t.area * x * z
            pieces[key] = e
        }
        var turns: [(e: Double, w: Double)] = []
        for e in pieces.values {
            let x = e.x / e.w, z = e.z / e.w, xx = e.xx / e.w - x * x, zz = e.zz / e.w - z * z, xz = e.xz / e.w - x * z, half = (xx + zz) / 2, spread = ((xx - zz) * (xx - zz) / 4 + xz * xz).squareRoot()
            // Assez long, et assez mince : ni un bord, ni deux surfaces l'une devant l'autre.
            guard half + spread > 0.005, half - spread < 0.000_15 else { continue }
            let a = atan2(2 * xz, xx - zz) / 2 - middle
            turns.append((a - (a / quarter).rounded() * quarter, e.w))
        }
        guard !turns.isEmpty else { return 0 }
        turns.sort { $0.e < $1.e }
        var left = turns.reduce(0) { $0 + $1.w } / 2, best = turns[0].e
        for t in turns { best = t.e; left -= t.w; if left <= 0 { break } }
        for _ in 0..<3 {
            var sum = 0.0, weight = 1e-12
            for t in turns where abs(t.e - best) < 0.02 { sum += t.e * t.w; weight += t.w }
            if sum != 0 { best = sum / weight }
        }
        // Un objet rond ou un rocher n'a pas de mur : mieux vaut alors ne rien tourner.
        let flat = turns.reduce(0) { $0 + $1.w }, agreed = turns.reduce(0) { $0 + (abs($1.e - best) < 0.035 ? $1.w : 0) }
        guard flat > 0.1 * total, agreed > 0.3 * flat else { return 0 }
        let t = middle + best
        return Float(t > quarter / 2 ? t - quarter : t)
    }
    /// Tourne autour de la verticale, de l'axe x vers l'axe z.
    public func turned(_ angle: Float) -> Skin {
        guard angle != 0 else { return self }
        let c = Float(cos(Double(angle))), s = Float(sin(Double(angle)))
        func turn(_ p: F3) -> F3 { F3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) }
        var out = self
        for i in positions.indices { out.positions[i] = turn(positions[i]); out.normals[i] = turn(normals[i]) }
        return out
    }
    /// Agrandit ou réduit, pour suivre une longueur prise au mètre ruban.
    public func scaled(_ k: Double) -> Skin {
        guard k != 1 else { return self }
        var out = self
        let f = Float(k)
        for i in positions.indices { out.positions[i] = positions[i] * f }
        return out
    }
    /// Le même endroit sur une autre version du scan : le point le plus proche, à moins de 30 cm, sur une surface tournée du même côté.
    func counterpart(of p: V3, on other: Skin) -> V3? {
        let o = F3(Float(p.x), Float(p.y), Float(p.z))
        func nearest(_ s: Skin, _ limit: Float, _ isFine: (F3) -> Bool) -> Int? {
            var best = limit * limit, found: Int?
            for i in s.positions.indices { let e = s.positions[i] - o, d = dotted(e, e); if d < best, isFine(s.normals[i]) { best = d; found = i } }
            return found
        }
        guard let k = nearest(other, 0.1, { _ in true }) else { return nil }
        let n = other.normals[k]
        return nearest(self, 0.3) { dotted($0, n) > 0.9 }.map { let q = positions[$0]; return V3(Double(q.x), Double(q.y), Double(q.z)) }
    }
    /// Distance d'un mur à celui d'en face, comme un mètre ruban tendu bien droit, même si les points touchés ne sont pas exactement face à face.
    /// Vide si les deux endroits ne sont pas plats et face à face.
    public func span(_ a: V3, _ b: V3) -> Double? {
        func f(_ v: V3) -> F3 { F3(Float(v.x), Float(v.y), Float(v.z)) }
        let ends = [f(a), f(b)]
        var place = [V3.zero, .zero], look = [V3.zero, .zero], n = [0.0, 0]
        for i in positions.indices { for k in 0..<2 {
            let e = positions[i] - ends[k]
            // Une partie reconstituée n'a pas été mesurée.
            guard dotted(e, e) < 0.01, colours.isEmpty || colours[i].w != Self.rebuiltMark else { continue }
            let p = positions[i], q = normals[i]
            place[k] += V3(Double(p.x), Double(p.y), Double(p.z)); look[k] += V3(Double(q.x), Double(q.y), Double(q.z)); n[k] += 1
        } }
        guard n[0] >= 12, n[1] >= 12 else { return nil }
        let u = look[0] / n[0], v = look[1] / n[1], lu = norm(u), lv = norm(v)
        // Autour d'un bord ou d'un objet, les directions se contredisent. Face à face : moins de 6 degrés d'écart.
        guard lu > 0.98, lv > 0.98, dot(u, v) / (lu * lv) < -0.995 else { return nil }
        let axis = u / lu - v / lv, way = place[1] / n[1] - place[0] / n[0], d = dot(way, axis) / norm(axis)
        // Les faces se regardent, et les deux points sont presque l'un devant l'autre.
        return d > 0 && d > norm(way) * 0.94 ? d : nil
    }
    /// Vrai s'il y a de la surface tout près de ce point.
    public func isNear(_ p: V3, within r: Double) -> Bool {
        let o = F3(Float(p.x), Float(p.y), Float(p.z)), most = Float(r * r)
        return positions.contains { let e = $0 - o; return dotted(e, e) < most }
    }
    /// Ne garde que ce qui est dans la boîte.
    public func cropped(low: F3, high: F3) -> Skin { kept { let p = positions[$0]; return all(low .<= p) && all(p .<= high) } }
    /// Efface tout autour d'un point.
    public func erased(around c: F3, radius: Float) -> Skin { kept { let e = positions[$0] - c; return dotted(e, e) > radius * radius } }

    /// Premier point touché par un rayon, du côté visible et dans la boîte.
    public func hit(from o: F3, towards d: F3, low: F3 = F3(repeating: -.infinity), high: F3 = F3(repeating: .infinity)) -> F3? {
        var best = Float.infinity
        positions.withUnsafeBufferPointer { p in triangles.withUnsafeBufferPointer { t in
            for i in stride(from: 0, to: t.count, by: 3) {
                let a = p[Int(t[i])], u = p[Int(t[i + 1])] - a, v = p[Int(t[i + 2])] - a, q = crossed(d, v), det = dotted(u, q)
                // Négatif : la face tourne le dos, elle n'est pas dessinée.
                guard det > 1e-12 else { continue }
                let s = o - a, x = dotted(s, q)
                guard x >= 0, x <= det else { continue }
                let r = crossed(s, u), y = dotted(d, r)
                guard y >= 0, x + y <= det else { continue }
                let k = dotted(v, r) / det
                guard k > 0, k < best else { continue }
                let p = o + d * k
                if all(low .<= p), all(p .<= high) { best = k }
            }
        } }
        return best < .infinity ? o + d * best : nil
    }

    /// Ne garde que les triangles dont les trois sommets passent.
    public func kept(_ keep: (Int) -> Bool) -> Skin {
        var out = Skin(), place = [Int32](repeating: -1, count: positions.count), good = [Bool](repeating: false, count: positions.count)
        for i in positions.indices { good[i] = keep(i) }
        out.triangles.reserveCapacity(triangles.count)
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let t = (Int(triangles[i]), Int(triangles[i + 1]), Int(triangles[i + 2]))
            guard good[t.0], good[t.1], good[t.2] else { continue }
            for k in [t.0, t.1, t.2] {
                if place[k] < 0 { place[k] = Int32(out.positions.count); out.positions.append(positions[k]); out.normals.append(normals[k]); out.colours.append(colours[k]) }
                out.triangles.append(UInt32(place[k]))
            }
        }
        return out
    }
}

@inline(__always) func dotted(_ a: F3, _ b: F3) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
@inline(__always) func length(_ a: F3) -> Float { dotted(a, a).squareRoot() }
@inline(__always) func crossed(_ a: F3, _ b: F3) -> F3 { F3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }

extension Skin {
    /// Directions de la surface adoucies de proche en proche, pour l'ombrage seul : le grain du LiDAR s'efface, un angle reste net.
    /// Les points ne bougent pas : aucune mesure ne change.
    public func calmed(_ passes: Int = 6) -> [F3] {
        var now = normals
        guard now.count == positions.count, !triangles.isEmpty else { return now }
        var next = now
        for _ in 0..<passes {
            triangles.withUnsafeBufferPointer { t in now.withUnsafeBufferPointer { n in next.withUnsafeMutableBufferPointer { s in
                func share(_ a: Int, _ b: Int) {
                    let w = (dotted(n[a], n[b]) - 0.75) * 4
                    guard w > 0 else { return }
                    s[a] += n[b] * w; s[b] += n[a] * w
                }
                for i in stride(from: 0, to: t.count - 2, by: 3) {
                    let a = Int(t[i]), b = Int(t[i + 1]), c = Int(t[i + 2])
                    share(a, b); share(b, c); share(c, a)
                }
                for i in s.indices { let l = length(s[i]); if l > 0 { s[i] /= l } }
            } } }
            now = next
        }
        return now
    }
}
