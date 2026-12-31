import Foundation

/// Volume du plan en triangles, pour la vue 3D et l'export. y vers le haut, x et z comme le plan.
public struct Mesh: Sendable {
    public enum Part: String, CaseIterable, Sendable { case floors = "Sols", walls = "Murs", doors = "Portes", windows = "Fenetres", items = "Mobilier" }
    /// Trois points par triangle.
    public private(set) var triangles: [Part: [V3]] = [:]

    /// `through` : une porte relevée d'un seul côté perce aussi le mur de la pièce voisine, pour qu'on puisse passer.
    public init(_ plan: FloorPlan, storey: Int? = nil, through: Bool = false) {
        for r in plan.rooms where storey == nil || r.storey == storey {
            for (a, b, c) in Polygon.triangles(r.outline) { triangles[.floors, default: []] += [a, b, c].map { V3($0.x, r.base, $0.y) } }
        }
        for w in plan.walls where storey == nil || w.storey == storey {
            let u = w.length > 0 ? (w.end - w.start) / w.length : .zero
            func quad(_ part: Part, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double) {
                guard x1 - x0 > 1e-6, y1 - y0 > 1e-6 else { return }
                let p = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)].map { let q = w.start + u * $0.0; return V3(q.x, w.base + $0.1, q.y) }
                triangles[part, default: []] += [p[0], p[1], p[2], p[0], p[2], p[3]]
            }
            // Chaque ouverture en coordonnées du mur : distance au début, hauteur au-dessus du pied.
            let holes = plan.openings.filter { $0.wall == w.id || ($0.wall == nil && $0.room == w.room && Self.lies($0, on: w, u)) }.map { o -> (kind: FloorPlan.Opening.Kind, x0: Double, x1: Double, y0: Double, y1: Double) in
                let a = ((o.start - w.start) * u).sum(), b = ((o.end - w.start) * u).sum(), y = o.base - w.base
                return (o.kind, max(0, min(a, b)), min(w.length, max(a, b)), max(0, y), min(w.height, y + o.height))
            }.filter { $0.x1 > $0.x0 && $0.y1 > $0.y0 } + (through ? Self.behind(plan, w, u) : [])
            let cuts = Set([0, w.length] + holes.flatMap { [$0.x0, $0.x1] }).sorted()
            for (x0, x1) in zip(cuts, cuts.dropFirst()) {
                var y = 0.0
                for h in holes.filter({ $0.x0 <= x0 + 1e-9 && $0.x1 >= x1 - 1e-9 }).sorted(by: { $0.y0 < $1.y0 }) { quad(.walls, x0, x1, y, h.y0); y = max(y, h.y1) }
                quad(.walls, x0, x1, y, w.height)
            }
            for h in holes where h.kind != .opening { quad(h.kind == .door ? .doors : .windows, h.x0, h.x1, h.y0, h.y1) }
        }
        for i in plan.items where storey == nil || i.storey == storey {
            let c = i.corners, low = c.map { V3($0.x, i.base, $0.y) }, high = c.map { V3($0.x, i.base + i.height, $0.y) }
            var faces = [[high[0], high[1], high[2], high[3]], [low[3], low[2], low[1], low[0]]]
            for k in 0..<4 { let n = (k + 1) % 4; faces.append([low[k], low[n], high[n], high[k]]) }
            for f in faces { triangles[.items, default: []] += [f[0], f[1], f[2], f[0], f[2], f[3]] }
        }
    }
    private static func behind(_ plan: FloorPlan, _ w: FloorPlan.Wall, _ u: V2) -> [(kind: FloorPlan.Opening.Kind, x0: Double, x1: Double, y0: Double, y1: Double)] {
        plan.openings.compactMap { o in
            guard o.kind != .window, o.room != w.room, o.storey == w.storey, o.width > 0, abs(cross(u, (o.end - o.start) / o.width)) < 0.2, abs(cross(u, (o.start + o.end) / 2 - w.start)) < 0.45 else { return nil }
            let a = ((o.start - w.start) * u).sum(), b = ((o.end - w.start) * u).sum(), x0 = max(0, min(a, b)), x1 = min(w.length, max(a, b)), y0 = max(0, o.base - w.base), y1 = min(w.height, o.base - w.base + o.height)
            return x1 - x0 > 0.1 && y1 - y0 > 0.1 ? (.opening, x0, x1, y0, y1) : nil
        }
    }
    private static func lies(_ o: FloorPlan.Opening, on w: FloorPlan.Wall, _ u: V2) -> Bool {
        let d = (o.start + o.end) / 2 - w.start, along = (d * u).sum()
        return abs(cross(u, d)) < 0.25 && along > 0 && along < w.length
    }

    /// Coins opposés de la boîte qui contient tout.
    public var bounds: (min: V3, max: V3) {
        let p = triangles.values.joined()
        guard let f = p.first else { return (.zero, V3(1, 1, 1)) }
        return p.reduce((f, f)) { (V3(min($0.0.x, $1.x), min($0.0.y, $1.y), min($0.0.z, $1.z)), V3(max($0.1.x, $1.x), max($0.1.y, $1.y), max($0.1.z, $1.z))) }
    }

    /// Format Wavefront, lu par la plupart des logiciels 3D. Unité : le mètre.
    public var obj: String {
        var out = "# CYBER WATCH, metres, y vers le haut\n", n = 1
        for part in Part.allCases {
            guard let t = triangles[part] else { continue }
            out += "o \(part.rawValue)\n"
            for p in t { out += "v " + [p.x, p.y, p.z].map { String(format: "%.4f", $0) }.joined(separator: " ") + "\n" }
            for i in stride(from: n, to: n + t.count, by: 3) { out += "f \(i) \(i + 1) \(i + 2)\n" }
            n += t.count
        }
        return out
    }
}
