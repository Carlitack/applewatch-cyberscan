import Foundation

/// Formes simples aux arêtes adoucies, posées dans le repère d'un meuble : x sa largeur, y vers le haut, z vers sa face avant.
struct Shaper {
    struct Part { var positions: [F3] = [], normals: [F3] = [], uvs: [SIMD2<Float>] = [], triangles: [UInt32] = [] }
    private(set) var parts: [Dollhouse.Matter: Part] = [:]
    var origin = V3.zero, angle = 0.0

    private func world(_ p: V3) -> V3 { origin + spun(p) }
    private func spun(_ v: V3) -> V3 { V3(v.x * cos(angle) - v.z * sin(angle), v.y, v.x * sin(angle) + v.z * cos(angle)) }
    private mutating func add(_ m: Dollhouse.Matter, _ p: [V3], _ n: [V3], _ uv: [V2], _ t: [Int]) {
        var q = parts[m] ?? Part()
        let first = UInt32(q.positions.count)
        q.positions += p.map { F3(world($0)) }; q.normals += n.map { F3(spun($0)) }
        q.uvs += uv.map { SIMD2(Float($0.x), Float($0.y)) }; q.triangles += t.map { first + UInt32($0) }
        parts[m] = q
    }

    /// Quatre points dans le sens inverse des aiguilles d'une montre, vus de devant.
    mutating func quad(_ m: Dollhouse.Matter, _ a: V3, _ b: V3, _ c: V3, _ d: V3) {
        let u = b - a, v = d - a, n = cross(u, c - a), l = norm(n), w = norm(u), h = norm(v)
        guard l > 1e-9, w > 1e-6, h > 1e-6 else { return }
        // Les motifs se raccordent d'un panneau au voisin : ils suivent la place dans le bâtiment, pas le coin du panneau.
        let e = u / w, f = cross(n / l, e), p = [a, b, c, d]
        add(m, p, [V3](repeating: n / l, count: 4), p.map { V2(dot($0, e), dot($0, f)) }, [0, 1, 2, 0, 2, 3])
    }
    mutating func triangle(_ m: Dollhouse.Matter, _ a: V3, _ b: V3, _ c: V3) {
        let n = cross(b - a, c - a), l = norm(n)
        guard l > 1e-9 else { return }
        add(m, [a, b, c], [V3](repeating: n / l, count: 3), [a, b, c].map { V2($0.x, $0.z) }, [0, 1, 2])
    }
    /// Bout d'ombre : de 0, tout contre, à 1, où elle a disparu.
    mutating func shade(_ p: [V3], _ uv: [V2]) {
        let n = cross(p[1] - p[0], p[2] - p[0]), l = norm(n)
        add(.shade, p, [V3](repeating: l > 1e-9 ? n / l : V3(0, 1, 0), count: 4), uv, [0, 1, 2, 0, 2, 3])
    }
    /// Contour à plat, vu du dessus ou du dessous.
    mutating func sheet(_ m: Dollhouse.Matter, _ outline: [V2], y: Double, up: Bool = true) {
        for (a, b, c) in Polygon.triangles(outline) {
            let isUp = cross(b - a, c - a) < 0, t = isUp == up ? [a, b, c] : [a, c, b]
            add(m, t.map { V3($0.x, y, $0.y) }, [V3](repeating: V3(0, up ? 1 : -1, 0), count: 3), t, [0, 1, 2])
        }
    }
    /// Contour monté en volume.
    mutating func prism(_ m: Dollhouse.Matter, _ outline: [V2], _ y0: Double, _ y1: Double) {
        let o = Polygon.signedArea(outline) > 0 ? outline : outline.reversed()
        sheet(m, o, y: y1); sheet(m, o, y: y0, up: false)
        for i in o.indices { let a = o[i], b = o[(i + 1) % o.count]; quad(m, V3(b.x, y0, b.y), V3(a.x, y0, a.y), V3(a.x, y1, a.y), V3(b.x, y1, b.y)) }
    }

    /// Boîte aux arêtes arrondies. `isHollow` : vue de l'intérieur et sans dessus, pour une cuve.
    mutating func box(_ m: Dollhouse.Matter, _ low: V3, _ high: V3, round: Double = 0.006, isHollow: Bool = false) {
        let a = pointwiseMin(low, high), b = pointwiseMax(low, high), c = (a + b) / 2, h = (b - a) / 2
        guard h.min() > 1e-5 else { return }
        let r = min(round, h.min() * 0.98), inner = h - V3(repeating: r), s = r < 0.002 ? 1 : r < 0.02 ? 2 : 5
        let steps = (0...s).map { (-1.0, -1 + Double($0) / Double(s)) } + (0...s).map { (1.0, Double($0) / Double(s)) }, n = steps.count
        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            for sign in [-1.0, 1] where !(isHollow && axis == 1 && sign > 0) {
                var p: [V3] = [], q: [V3] = [], uv: [V2] = [], t: [Int] = []
                for j in steps { for i in steps {
                    var d = V3.zero, k = V3.zero
                    d[axis] = sign; d[u] = i.1; d[v] = j.1
                    k[axis] = sign * inner[axis]; k[u] = i.0 * inner[u]; k[v] = j.0 * inner[v]
                    let e = d / norm(d), at = c + k + e * r
                    p.append(at); q.append(isHollow ? -e : e)
                    // Le fil du bois suit la plus grande longueur.
                    uv.append(h[u] >= h[v] ? V2(at[u], at[v]) : V2(at[v], at[u]))
                } }
                for j in 0..<(n - 1) { for i in 0..<(n - 1) {
                    let k = j * n + i
                    t += (sign > 0) != isHollow ? [k, k + 1, k + n + 1, k, k + n + 1, k + n] : [k, k + n + 1, k + 1, k, k + n, k + n + 1]
                } }
                add(m, p, q, uv, t)
            }
        }
    }

    /// Barre ronde, ou cône tronqué.
    mutating func bar(_ m: Dollhouse.Matter, _ a: V3, _ b: V3, _ r: Double, to r2: Double? = nil, sides: Int = 14) {
        let d = b - a, l = norm(d)
        guard l > 1e-6 else { return }
        let e = d / l, u0 = abs(e.y) < 0.9 ? cross(e, V3(0, 1, 0)) : cross(e, V3(1, 0, 0)), u = u0 / norm(u0), v = cross(e, u), end = r2 ?? r
        var p: [V3] = [], n: [V3] = [], uv: [V2] = [], t: [Int] = []
        for i in 0...sides {
            let w = Double(i) / Double(sides) * 2 * .pi, o = u * cos(w) + v * sin(w), slope = o + e * ((r - end) / l), k = slope / norm(slope)
            p += [a + o * r, b + o * end]; n += [k, k]; uv += [V2(0, w * r), V2(l, w * r)]
            if i < sides { let q = i * 2; t += [q, q + 3, q + 1, q, q + 2, q + 3] }
        }
        add(m, p, n, uv, t)
        for (c, o, r) in [(a, -e, r), (b, e, end)] where r > 1e-4 {
            let ring = (0..<sides).map { let w = Double($0) / Double(sides) * 2 * .pi; return c + (u * cos(w) + v * sin(w)) * r }
            add(m, [c] + ring, [V3](repeating: o, count: sides + 1), [V2](repeating: .zero, count: sides + 1), (0..<sides).flatMap { i in let j = (i + 1) % sides; return dot(o, e) > 0 ? [0, i + 1, j + 1] : [0, j + 1, i + 1] })
        }
    }

    /// Volume tourné autour d'un axe vertical : rayon et hauteur, de bas en haut. `stretch` l'ovalise.
    mutating func turned(_ m: Dollhouse.Matter, at c: V3, _ profile: [V2], stretch: V2 = V2(1, 1), sides: Int = 28) {
        guard profile.count > 1 else { return }
        var p: [V3] = [], n: [V3] = [], uv: [V2] = [], t: [Int] = []
        for (k, q) in profile.enumerated() {
            let a = profile[max(0, k - 1)], b = profile[min(profile.count - 1, k + 1)], d = b - a, out = V2(d.y, -d.x)
            for i in 0...sides {
                let w = Double(i) / Double(sides) * 2 * .pi, o = V3(cos(w) * stretch.x, 0, sin(w) * stretch.y)
                p.append(c + o * q.x + V3(0, q.y, 0))
                let g = V3(cos(w) / stretch.x * out.x, out.y, sin(w) / stretch.y * out.x)
                n.append(g / max(norm(g), 1e-9)); uv.append(abs(out.y) > abs(out.x) ? V2(cos(w) * stretch.x * q.x, sin(w) * stretch.y * q.x) : V2(w * q.x, q.y))
            }
        }
        let row = sides + 1
        for k in 0..<(profile.count - 1) { for i in 0..<sides { let q = k * row + i; t += [q, q + row, q + row + 1, q, q + row + 1, q + 1] } }
        add(m, p, n, uv, t)
    }
}
