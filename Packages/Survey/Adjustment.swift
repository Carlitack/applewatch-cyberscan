import Foundation

/// Géométrie d'un plan, sans ses vérifications.
struct Shape: Codable, Sendable, Equatable {
    var walls: [FloorPlan.Wall] = [], openings: [FloorPlan.Opening] = [], items: [FloorPlan.Item] = [], rooms: [FloorPlan.Room] = []

    mutating func transform(points f: (V2) -> V2, heights h: (Double) -> Double, factor k: Double) {
        for i in walls.indices { walls[i].start = f(walls[i].start); walls[i].end = f(walls[i].end); walls[i].base = h(walls[i].base); walls[i].height *= k }
        for i in openings.indices { openings[i].start = f(openings[i].start); openings[i].end = f(openings[i].end); openings[i].base = h(openings[i].base); openings[i].height *= k }
        for i in items.indices { items[i].center = f(items[i].center); items[i].size *= k; items[i].base = h(items[i].base); items[i].height *= k }
        for i in rooms.indices { rooms[i].outline = rooms[i].outline.map(f); rooms[i].base = h(rooms[i].base); rooms[i].height *= k }
    }
}

/// Façon dont les murs se tiennent : quel mur ferme quel autre, et quel mur porte quel côté du contour.
struct Frame {
    typealias Line = (point: V2, along: V2)
    let base: Shape
    private(set) var corners: [(start: Int?, end: Int?)] = []
    private var sides: [[Int?]] = []
    /// +1 si la pièce est à gauche du mur, du début vers la fin ; -1 à droite ; 0 si on ne sait pas.
    private(set) var inward: [Double] = []
    /// Bouts de mur qui ne touchent aucun autre mur : leur position vient seulement du scan d'Apple.
    private(set) var loose: [Int] = []

    init(_ s: Shape) {
        base = s
        let w = s.walls
        func line(_ i: Int) -> Line { (w[i].start, (w[i].end - w[i].start) / max(1e-9, w[i].length)) }
        for i in w.indices {
            func closing(_ e: V2) -> Int? {
                guard !w[i].isCurved else { return nil }
                return w.indices.compactMap { j -> (Int, Double)? in
                    guard j != i, w[j].room == w[i].room, !w[j].isCurved, w[j].length > 0.05, let p = Self.meet(line(i), line(j), 0.3) else { return nil }
                    let d = norm(p - e), t = dotted(p - w[j].start, line(j).along)
                    return d < 0.25 && t > -0.35 && t < w[j].length + 0.35 ? (j, d) : nil
                }.min { $0.1 < $1.1 }?.0
            }
            let c = (closing(w[i].start), closing(w[i].end))
            corners.append(c); loose.append((c.0 == nil ? 1 : 0) + (c.1 == nil ? 1 : 0))
        }
        for r in s.rooms {
            sides.append(r.outline.indices.map { k in
                let a = r.outline[k], b = r.outline[(k + 1) % r.outline.count], l = norm(b - a)
                guard l > 0.05 else { return nil }
                let t = (b - a) / l
                return w.indices.compactMap { j -> (Int, Double)? in
                    let q = line(j)
                    guard w[j].room == r.id, !w[j].isCurved, abs(cross(t, q.along)) < 0.14 else { return nil }
                    let away = abs(cross((a + b) / 2 - q.point, q.along)), u = dotted(w[j].start - a, t), v = dotted(w[j].end - a, t)
                    return away < 0.2 && min(l, max(u, v)) - max(0, min(u, v)) > 0.3 * min(l, w[j].length) ? (j, away) : nil
                }.min { $0.1 < $1.1 }?.0
            })
        }
        inward = w.map { x in
            guard x.length > 0, let r = s.rooms.first(where: { $0.id == x.room }) else { return 0 }
            let t = (x.end - x.start) / x.length, n = V2(-t.y, t.x), m = (x.start + x.end) / 2
            let left = Polygon.contains(r.outline, m + n * 0.15), right = Polygon.contains(r.outline, m - n * 0.15)
            return left == right ? 0 : left ? 1 : -1
        }
    }

    /// Croisement de deux droites, si elles ne sont pas presque parallèles.
    private static func meet(_ a: Line, _ b: Line, _ least: Double) -> V2? {
        let k = cross(a.along, b.along)
        return abs(k) > least ? a.point + a.along * (cross(b.point - a.point, b.along) / k) : nil
    }

    /// Déplace chaque mur, puis referme les coins. `moves` : angle et décalage vers la gauche, autour du pivot. `inset` : recul de toutes les faces.
    func shape(_ moves: [(pivot: V2, angle: Double, offset: Double)], inset: Double = 0, scale: Double = 1) -> Shape {
        var out = base
        let w = base.walls
        let lines = w.indices.map { i -> Line in
            let t = (w[i].end - w[i].start) / max(1e-9, w[i].length), m = moves[i], c = cos(m.angle), s = sin(m.angle)
            let foot = w[i].start + t * dotted(m.pivot - w[i].start, t)
            return (foot + V2(-t.y, t.x) * (m.offset - inset * inward[i]), V2(c * t.x - s * t.y, s * t.x + c * t.y))
        }
        func onto(_ p: V2, _ l: Line) -> V2 { l.point + l.along * dotted(p - l.point, l.along) }
        for i in w.indices where !w[i].isCurved {
            out.walls[i].start = corners[i].start.flatMap { Self.meet(lines[i], lines[$0], 0.2) } ?? onto(w[i].start, lines[i])
            out.walls[i].end = corners[i].end.flatMap { Self.meet(lines[i], lines[$0], 0.2) } ?? onto(w[i].end, lines[i])
        }
        for i in base.openings.indices {
            guard let j = w.firstIndex(where: { $0.id == base.openings[i].wall }), !w[j].isCurved else { continue }
            let o = base.openings[i], half = lines[j].along * (dotted(o.end - o.start, w[j].end - w[j].start) < 0 ? -o.width : o.width) / 2, m = onto((o.start + o.end) / 2, lines[j])
            out.openings[i].start = m - half; out.openings[i].end = m + half
        }
        for r in base.rooms.indices {
            let p = base.rooms[r].outline, n = p.count
            guard n > 2 else { continue }
            let edges = p.indices.map { k -> Line in sides[r][k].map { lines[$0] } ?? (p[k], (p[(k + 1) % n] - p[k]) / max(1e-9, norm(p[(k + 1) % n] - p[k]))) }
            out.rooms[r].outline = p.indices.map { k in
                let before = edges[(k + n - 1) % n], after = edges[k]
                // Un mur déplacé emmène ses coins aussi loin que lui.
                let far = [sides[r][(k + n - 1) % n], sides[r][k]].reduce(0.6) { $0 + ($1.map { 2 * abs(moves[$0].offset) } ?? 0) }
                if let x = Self.meet(before, after, 0.2), norm(x - p[k]) < far { return x }
                return (onto(p[k], before) + onto(p[k], after)) / 2
            }
        }
        if scale != 1 { out.transform(points: { $0 * scale }, heights: { $0 * scale }, factor: scale) }
        return out
    }
}
