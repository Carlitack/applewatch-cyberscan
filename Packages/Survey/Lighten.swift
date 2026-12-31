import Foundation

/// Allège une surface : les triangles inutiles fusionnent, les arêtes et les détails restent.
extension Skin {
    /// Somme des carrés des distances à des plans (Garland et Heckbert, 1997).
    private struct Quadric {
        var a = 0.0, b = 0.0, c = 0.0, d = 0.0, e = 0.0, f = 0.0, g = 0.0, h = 0.0, i = 0.0, j = 0.0
        init() {}
        init(_ n: V3, _ w: Double) { a = n.x * n.x; b = n.x * n.y; c = n.x * n.z; d = n.x * w; e = n.y * n.y; f = n.y * n.z; g = n.y * w; h = n.z * n.z; i = n.z * w; j = w * w }
        static func + (l: Quadric, r: Quadric) -> Quadric {
            var o = l
            o.a += r.a; o.b += r.b; o.c += r.c; o.d += r.d; o.e += r.e; o.f += r.f; o.g += r.g; o.h += r.h; o.i += r.i; o.j += r.j
            return o
        }
        func at(_ p: V3) -> Double {
            let x = a * p.x * p.x + 2 * b * p.x * p.y + 2 * c * p.x * p.z + 2 * d * p.x
            let y = e * p.y * p.y + 2 * f * p.y * p.z + 2 * g * p.y
            return x + y + h * p.z * p.z + 2 * i * p.z + j
        }
        /// Point qui la rend la plus petite, s'il est bien défini.
        var best: V3? {
            let m0 = e * h - f * f, m1 = b * h - f * c, m2 = b * f - e * c, det = a * m0 - b * m1 + c * m2
            guard abs(det) > 1e-3 else { return nil }
            let x = -d * m0 + g * m1 - i * m2, y = d * m1 - g * (a * h - c * c) + i * (a * f - b * c), z = -d * m2 + g * (a * f - b * c) - i * (a * e - b * b)
            return V3(x, y, z) / det
        }
    }

    /// `tolerance` : écart permis avec la surface d'origine, en mètres. `edge` : côté maximal d'un triangle.
    public func lightened(tolerance: Double = 0.002, edge: Double = 0.15) -> Skin {
        guard triangles.count >= 12 else { return self }
        let n = positions.count
        var p = positions.map { V3(Double($0.x), Double($0.y), Double($0.z)) }, t = triangles.map { Int32(bitPattern: $0) }, tints = colours.map { SIMD4<Float>($0) }, share = [Float](repeating: 1, count: n)
        var q = [Quadric](repeating: Quadric(), count: n), isEdge = [Bool](repeating: false, count: n), start = [Int32](repeating: 0, count: n + 1), list: [Int32] = [], touched = [Bool](repeating: false, count: n)
        func normal(_ a: V3, _ b: V3, _ c: V3) -> V3? { let m = cross(b - a, c - a), l = norm(m); return l > 1e-14 ? m / l : nil }

        /// Triangles autour de chaque sommet.
        func link() {
            start = [Int32](repeating: 0, count: n + 1)
            for v in t { start[Int(v) + 1] += 1 }
            for i in 0..<n { start[i + 1] += start[i] }
            var next = start
            list = [Int32](repeating: 0, count: t.count)
            for (i, v) in t.enumerated() { list[Int(next[Int(v)])] = Int32(i / 3); next[Int(v)] += 1 }
        }
        link()
        // Le bord d'un trou garde sa forme : un plan debout sur chaque arête qui n'a qu'une face.
        for f in 0..<(t.count / 3) {
            let v = (Int(t[f * 3]), Int(t[f * 3 + 1]), Int(t[f * 3 + 2]))
            guard let m = normal(p[v.0], p[v.1], p[v.2]) else { continue }
            let own = Quadric(m, -dot(m, p[v.0]))
            for k in [v.0, v.1, v.2] { q[k] = q[k] + own }
            for (a, b) in [(v.0, v.1), (v.1, v.2), (v.2, v.0)] {
                let isShared = (start[a]..<start[a + 1]).contains { let o = Int(list[Int($0)]); return o != f && (Int(t[o * 3]) == b || Int(t[o * 3 + 1]) == b || Int(t[o * 3 + 2]) == b) }
                guard !isShared, let s = cross(m, p[b] - p[a]) as V3?, norm(s) > 1e-12 else { continue }
                let u = s / norm(s), side = Quadric(u, -dot(u, p[a]))
                q[a] = q[a] + side; q[b] = q[b] + side; isEdge[a] = true; isEdge[b] = true
            }
        }

        let limit = tolerance * tolerance, longest = edge * edge, passes = 14
        for pass in 0..<passes {
            // Les fusions sans effet d'abord, puis de plus en plus près de l'écart permis.
            let allowed = limit * pow(Double(min(pass, 9) + 1) / 10, 3)
            var merged = 0
            for i in 0..<n { touched[i] = false }
            for f in 0..<(t.count / 3) where t[f * 3] >= 0 {
                for k in 0..<3 {
                    let a = Int(t[f * 3 + k]), b = Int(t[f * 3 + (k + 1) % 3])
                    guard !touched[a], !touched[b], isEdge[a] == isEdge[b] else { continue }
                    let sum = q[a] + q[b], ends = [p[a], p[b], (p[a] + p[b]) / 2]
                    var place = ends[0], cost = Double.infinity
                    if !isEdge[a], let o = sum.best, normSquared(o - ends[2]) < normSquared(p[a] - p[b]) { place = o; cost = sum.at(o) }
                    else { for o in ends { let c = sum.at(o); if c < cost { cost = c; place = o } } }
                    guard cost <= allowed else { continue }
                    // Aucun triangle voisin ne doit se retourner, s'écraser ou trop grandir.
                    var isFine = true
                    for (c, other) in [(a, b), (b, a)] where isFine {
                        for s in start[c]..<start[c + 1] {
                            let o = Int(list[Int(s)]) * 3
                            guard t[o] >= 0 else { continue }
                            let v = (Int(t[o]), Int(t[o + 1]), Int(t[o + 2]))
                            if v.0 == other || v.1 == other || v.2 == other { continue }
                            let (x, y) = v.0 == c ? (v.1, v.2) : v.1 == c ? (v.2, v.0) : (v.0, v.1)
                            guard let was = normal(p[c], p[x], p[y]) else { continue }
                            let e = p[x] - place, g = p[y] - place, m = cross(e, g), l = norm(m)
                            if normSquared(e) > longest || normSquared(g) > longest || l < 0.03 * max(normSquared(e), normSquared(g)) || dot(m, was) < 0.6 * l { isFine = false; break }
                        }
                    }
                    guard isFine else { continue }
                    let w = share[a] + share[b]
                    tints[a] = (tints[a] * share[a] + tints[b] * share[b]) / w; share[a] = w
                    p[a] = place; q[a] = sum; merged += 1
                    // Les voisins attendent le tour suivant : leurs listes viennent de changer.
                    for c in [a, b] { for s in start[c]..<start[c + 1] {
                        let o = Int(list[Int(s)]) * 3
                        guard t[o] >= 0 else { continue }
                        for z in 0..<3 { touched[Int(t[o + z])] = true }
                        let has = (0..<3).filter { t[o + $0] == Int32(a) || t[o + $0] == Int32(b) }.count
                        if has == 2 { t[o] = -1 } else { for z in 0..<3 where t[o + z] == Int32(b) { t[o + z] = Int32(a) } }
                    } }
                    break
                }
            }
            var kept: [Int32] = []
            kept.reserveCapacity(t.count)
            for f in stride(from: 0, to: t.count, by: 3) where t[f] >= 0 { kept.append(t[f]); kept.append(t[f + 1]); kept.append(t[f + 2]) }
            t = kept
            link()
            if pass >= 9, merged * 200 < t.count { break }
        }

        var out = Skin(), place = [Int32](repeating: -1, count: n), sums = [V3](repeating: .zero, count: 0)
        out.triangles.reserveCapacity(t.count)
        for f in stride(from: 0, to: t.count, by: 3) {
            let v = (Int(t[f]), Int(t[f + 1]), Int(t[f + 2])), m = cross(p[v.1] - p[v.0], p[v.2] - p[v.0])
            for k in [v.0, v.1, v.2] {
                if place[k] < 0 {
                    place[k] = Int32(out.positions.count)
                    out.positions.append(F3(Float(p[k].x), Float(p[k].y), Float(p[k].z))); out.normals.append(normals[k]); sums.append(.zero)
                    let c = tints[k].rounded(.toNearestOrEven)
                    out.colours.append(SIMD4<UInt8>(UInt8(c.x), UInt8(c.y), UInt8(c.z), UInt8(c.w)))
                }
                sums[Int(place[k])] += m
                out.triangles.append(UInt32(place[k]))
            }
        }
        for (i, s) in sums.enumerated() { let l = norm(s); if l > 0 { out.normals[i] = F3(Float(s.x / l), Float(s.y / l), Float(s.z / l)) } }
        return out
    }
}

@inline(__always) private func normSquared(_ v: V3) -> Double { dot(v, v) }
