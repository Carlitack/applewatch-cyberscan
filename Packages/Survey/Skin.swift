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

    /// Retire les morceaux qui flottent : moins de `share` du plus grand, et moins de 20 cm.
    public func cleaned(share: Double = 0.01) -> Skin {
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
        return kept { i in let r = Int(root(Int32(i))); return Double(size[r]) >= share * Double(most) || (high[r] - low[r]).max() >= 0.2 }
    }

    /// Angle des murs avec les axes, en radians, de -45° à 45°. Nul si aucune direction ne domine.
    public var wallAngle: Float {
        // Surface tournée vers chaque degré, à 90° près : les murs d'une pièce tombent au même endroit.
        var bins = [Double](repeating: 0, count: 90), sides: [(angle: Double, area: Double)] = []
        let quarter = Double.pi / 2
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let a = positions[Int(triangles[i])], n = crossed(positions[Int(triangles[i + 1])] - a, positions[Int(triangles[i + 2])] - a), l = length(n)
            guard l > 0, abs(n.y) < 0.2 * l else { continue }
            let t = atan2(Double(n.z), Double(n.x)), m = t - (t / quarter).rounded(.down) * quarter
            bins[min(89, Int(m / quarter * 90))] += Double(l); sides.append((m, Double(l)))
        }
        func around(_ i: Int) -> Double { (-2...2).reduce(0.0) { $0 + bins[(i + $1 + 90) % 90] } }
        let total = bins.reduce(0, +), peak = (0..<90).max { around($0) < around($1) } ?? 0
        guard total > 0, around(peak) > 0.15 * total else { return 0 }
        let middle = (Double(peak) + 0.5) / 90 * quarter
        var sum = 0.0, weight = 0.0
        for s in sides {
            var e = s.angle - middle
            if e > quarter / 2 { e -= quarter } else if e < -quarter / 2 { e += quarter }
            if abs(e) < 0.05 { sum += e * s.area; weight += s.area }
        }
        let t = middle + (weight > 0 ? sum / weight : 0)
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
