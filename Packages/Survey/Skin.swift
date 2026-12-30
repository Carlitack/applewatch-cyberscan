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

    /// Premier point touché par un rayon, du côté visible et sous la hauteur `below`.
    public func hit(from o: F3, towards d: F3, below: Float = .infinity) -> F3? {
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
                if k > 0, k < best, o.y + d.y * k <= below { best = k }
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
