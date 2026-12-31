import Foundation

/// Surface plane vue par l'iPhone pendant le scan : un rectangle posé sur un mur, un sol, une table.
public struct Panel: Sendable, Equatable {
    public enum Kind: Sendable { case wall, floor, ceiling, other }
    /// `x` et `z` : directions des deux côtés, de longueur 1.
    public var kind: Kind, center: V3, x: V3, z: V3, width: Double, depth: Double
    public init(_ kind: Kind, center: V3, x: V3, z: V3, width: Double, depth: Double) { self.kind = kind; self.center = center; self.x = x; self.z = z; self.width = width; self.depth = depth }
    var normal: V3 { cross(z, x) }
    var corners: [V3] { let a = x * (width / 2), b = z * (depth / 2); return [center - a - b, center + a - b, center + a + b, center - a + b] }
}

/// Traits blancs dessinés sur l'image pendant le scan : arêtes de la pièce, et quadrillage de ce qui est bien relevé.
public enum Tracing {
    public struct Edge: Sendable, Equatable {
        public var a: V3, b: V3
        public init(_ a: V3, _ b: V3) { self.a = a; self.b = b }
        public var length: Double { norm(b - a) }
    }

    /// Arêtes : là où deux surfaces d'équerre se touchent. Les bords d'un mur encore incomplet ne sont pas tracés : ils ne veulent rien dire.
    public static func edges(_ all: [Panel]) -> [Edge] {
        let panels = all.filter { $0.kind == .other ? $0.width * $0.depth > 0.2 : min($0.width, $0.depth) > 0.3 }
        var found: [Edge] = []
        for i in panels.indices where panels[i].kind == .wall {
            for j in panels.indices where panels[j].kind != .other && (panels[j].kind != .wall || j > i) { if let e = meet(panels[i], panels[j]) { found.append(e) } }
        }
        var out = merged(found)
        for p in panels where p.kind == .other { let c = p.corners; out += c.indices.map { Edge(c[$0], c[($0 + 1) % 4]) } }
        return out
    }
    private static func meet(_ p: Panel, _ q: Panel) -> Edge? {
        let n = p.normal, m = q.normal, c = cross(n, m), l = norm(c)
        guard l > 0.9 else { return nil }
        let d = c / l, h = dot(n, p.center), k = dot(m, q.center)
        // Point commun aux deux plans, le plus près du milieu.
        let middle = (p.center + q.center) / 2, s = dot(n, m), e = h - dot(n, middle), f = k - dot(m, middle), det = 1 - s * s
        let o = middle + n * ((e - f * s) / det) + m * ((f - e * s) / det)
        func span(_ r: Panel) -> (low: Double, high: Double, gap: Double) {
            let v = r.corners.map { $0 - o }, t = v.map { dot($0, d) }
            return (t.min()!, t.max()!, v.map { norm($0 - d * dot($0, d)) }.min()!)
        }
        let a = span(p), b = span(q)
        // Un pan vu à moitié n'arrive pas tout à fait au coin.
        guard a.gap < 0.4, b.gap < 0.4 else { return nil }
        let low = max(a.low, b.low), high = min(a.high, b.high)
        return high - low > 0.3 ? Edge(o + d * low, o + d * high) : nil
    }
    /// L'iPhone voit souvent un même mur en plusieurs morceaux : une seule ligne en sort.
    private static func merged(_ e: [Edge]) -> [Edge] {
        var out: [Edge] = []
        for x in e.sorted(by: { $0.length > $1.length }) {
            if let i = out.firstIndex(where: { o in
                let d = (o.b - o.a) / o.length, v = (x.b - x.a) / x.length, m = (x.a + x.b) / 2 - o.a, t = dot(m, d)
                return abs(dot(d, v)) > 0.985 && norm(m - d * t) < 0.12 && t > -x.length && t < o.length + x.length
            }) {
                let o = out[i], d = (o.b - o.a) / o.length, t = [dot(x.a - o.a, d), dot(x.b - o.a, d), 0, o.length]
                out[i] = Edge(o.a + d * t.min()!, o.a + d * t.max()!)
            } else { out.append(x) }
        }
        return out
    }

    /// Quadrillage : deux points par trait, là où la surface coupe des plans espacés de `step`. Seulement ce qui est relevé avec précision.
    public static func grid(_ s: Skin, step: Float = 0.1, least: UInt8 = 120, lift: Float = 0.003) -> [F3] {
        var out: [F3] = []
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let k = (0..<3).map { Int(s.triangles[i + $0]) }
            if !s.colours.isEmpty, k.contains(where: { s.colours[$0].w < least }) { continue }
            let p = k.map { s.positions[$0] }, c = crossed(p[1] - p[0], p[2] - p[0]), l = length(c)
            guard l > 1e-9 else { continue }
            let n = c / l, size = F3(abs(n.x), abs(n.y), abs(n.z)), most = size.max()
            for axis in 0..<3 where size[axis] < most {
                let v = p.map { $0[axis] / step }, low = v.min()!, high = v.max()!
                var t = low.rounded(.up)
                while t <= high {
                    var ends: [F3] = []
                    for e in 0..<3 {
                        let a = v[e], b = v[(e + 1) % 3]
                        if (a < t) != (b < t) { ends.append(p[e] + (p[(e + 1) % 3] - p[e]) * ((t - a) / (b - a)) + n * lift) }
                    }
                    if ends.count == 2, ends[0] != ends[1] { out += ends }
                    t += 1
                }
            }
        }
        return out
    }
}
