import Foundation

/// Le plan en maquette : murs épais, portes, fenêtres, sols et meubles à leur vraie place et à leurs vraies dimensions.
/// Le modèle d'un meuble est choisi d'après son type : son dessin est une image, ses dimensions sont relevées.
public struct Dollhouse: Sendable {
    public enum Layer: String, CaseIterable, Sendable { case floors, walls, frames, leaves, furniture, ceilings, shades }
    public enum Matter: String, CaseIterable, Codable, Sendable {
        case planks, planksDark, chevron, tiles, tilesGrey, concrete, carpet
        case wall, paintWhite, paintSand, paintClay, paintBlue, paintGrey
        case crown, ceiling, trim, door, glass, metal, steel, dark, screen
        case oak, walnut, lacquer, worktop, ceramic, fabric, cushion, linen, duvet, stone, soot, plain
        /// Ombre douce au pied des murs et sous les meubles, pour l'écran seulement : les fichiers n'en ont pas.
        case shade
    }
    public struct Piece: Sendable, Identifiable {
        public var id: String { "\(layer.rawValue) \(matter.rawValue) \(storey) \(owner?.uuidString ?? "")" }
        public var layer: Layer, matter: Matter, storey: Int
        /// Meuble, ou mur extérieur.
        public var owner: UUID?
        /// Vers le dehors, pour un mur extérieur : il s'efface quand on regarde la maquette à travers lui.
        public var outward: V3?
        /// Pan de mur dont ce morceau fait partie : il s'efface quand il cache le meuble choisi.
        public var screen: Screen?
        /// Trois points par triangle, en mètres. `uvs` : en mètres aussi, le long de la surface.
        public var positions: [F3], normals: [F3], uvs: [SIMD2<Float>], triangles: [UInt32]
        /// Vraie couleur, vue pendant le scan. Vide : celle de la matière.
        public var hue: V3? = nil
    }
    public private(set) var pieces: [Piece] = []
    /// Épaisseur dessinée pour un mur dont l'autre côté n'a pas été scanné.
    static let usual = 0.14

    public init(_ plan: FloorPlan, storey: Int? = nil) {
        for s in plan.storeys where storey == nil || s == storey {
            var floors = Shaper(), ceilings = Shaper(), shades = Shaper()
            for r in plan.rooms where r.storey == s {
                // Un sol choisi à la main l'emporte sur celui du scan.
                if let hue = plan.hues?.floors[r.id], plan.decor(of: r.id).floor == nil {
                    var own = Shaper()
                    own.sheet(plan.floor(of: r), r.outline, y: r.base)
                    Rampart(plan, r).build(into: &self, &own, &shades)
                    take(own, .floors, s, owner: r.id) { _ in hue }
                } else {
                    floors.sheet(plan.floor(of: r), r.outline, y: r.base)
                    Rampart(plan, r).build(into: &self, &floors, &shades)
                }
            }
            take(floors, .floors, s); take(shades, .shades, s)
            let t = plan.ceilingTriangles(storey: s)
            for i in stride(from: 0, to: t.count, by: 3) { ceilings.triangle(.ceiling, t[i], t[i + 1], t[i + 2]) }
            take(ceilings, .ceilings, s)
            let items = plan.items.filter { $0.storey == s }
            for i in items { take(Furniture(i, plan, among: items).shape(), .furniture, s, owner: i.id) { m in plan.hues?.items[i.id].flatMap { m.hue($0, i.kind) } } }
        }
    }
    init(empty: Void) {}
    mutating func take(_ s: Shaper, _ l: Layer, _ storey: Int, owner: UUID? = nil, outward: V3? = nil, screen: Screen? = nil, hue: (Matter) -> V3? = { _ in nil }) {
        for m in Matter.allCases { if let p = s.parts[m], !p.triangles.isEmpty { pieces.append(Piece(layer: l, matter: m, storey: storey, owner: owner, outward: outward, screen: screen, positions: p.positions, normals: p.normals, uvs: p.uvs, triangles: p.triangles, hue: hue(m))) } }
    }

    /// Carrelage là où il y a de l'eau, parquet ailleurs : le scan ne dit pas la nature du sol.
    static func isWet(_ r: FloorPlan.Room, _ plan: FloorPlan) -> Bool {
        let wet: Set<FloorPlan.Item.Kind> = [.sink, .stove, .oven, .dishwasher, .toilet, .bathtub, .washer]
        let n = r.name.lowercased()
        return ["cuisine", "bain", "wc", "toilette", "douche", "buanderie"].contains(where: n.contains) || (!["salon", "chambre", "séjour"].contains(where: n.contains) && plan.items.contains { $0.room == r.id && wet.contains($0.kind) })
    }

    /// Matières employées.
    public var matters: Set<Matter> { Set(pieces.map(\.matter)) }
    /// Coins opposés de tout ce qui est montré.
    public var bounds: (min: F3, max: F3) {
        var low = F3(repeating: .infinity), high = -low
        for p in pieces where p.layer != .ceilings { for q in p.positions { low = pointwiseMin(low, q); high = pointwiseMax(high, q) } }
        return low.x <= high.x ? (low, high) : (.zero, F3(1, 1, 1))
    }
}

/// Les murs d'une pièce, vus comme un rempart autour de son contour : jusqu'au milieu du mur quand la pièce voisine est connue.
private struct Rampart {
    struct Stretch { var from: Double, to: Double, depth: Double, isOuter: Bool, wall: FloorPlan.Wall }
    struct Hole { var kind: FloorPlan.Opening.Kind, isMine: Bool, x0: Double, x1: Double, y0: Double, y1: Double }
    struct Side { var start: V2, way: V2, out: V2, length: Double, stretches: [Stretch], holes: [Hole] }
    let plan: FloorPlan, room: FloorPlan.Room
    private var sides: [Side] = []

    init(_ p: FloorPlan, _ r: FloorPlan.Room) {
        plan = p; room = r
        let o = r.outline, sign = Polygon.signedArea(o) > 0 ? 1.0 : -1, walls = p.walls(of: r.id).filter { $0.length > 0.02 }
        guard o.count > 2 else { return }
        for k in o.indices {
            let a = o[k], b = o[(k + 1) % o.count], l = norm(b - a)
            guard l > 1e-4 else { continue }
            let u = (b - a) / l, n = V2(u.y, -u.x) * sign
            var side = Side(start: a, way: u, out: n, length: l, stretches: [], holes: [])
            for w in walls {
                let v = (w.end - w.start) / w.length
                guard abs(cross(u, v)) < 0.12, abs(cross(u, (w.start + w.end) / 2 - a)) < 0.2 else { continue }
                func x(_ p: V2) -> Double { dotted(p - a, u) }
                var from = max(0, min(x(w.start), x(w.end))), to = min(l, max(x(w.start), x(w.end)))
                guard to - from > 0.02 else { continue }
                if from < 0.35 { from = 0 }; if l - to < 0.35 { to = l }
                side.stretches += Self.split(p, w, from, to) { x(w.start + v * $0) }
                side.holes += Self.holes(p, w, v).map { h in
                    let q = [x(w.start + v * h.x0), x(w.start + v * h.x1)].sorted()
                    return Hole(kind: h.kind, isMine: h.isMine, x0: max(0.01, q[0]), x1: min(l - 0.01, q[1]), y0: h.y0, y1: h.y1)
                }.filter { $0.x1 - $0.x0 > 0.05 }
            }
            side.stretches.sort { $0.from < $1.from }
            // Deux murs qui se chevauchent : le premier garde la place.
            var kept: [Stretch] = []
            for var s in side.stretches { s.from = max(s.from, kept.last?.to ?? 0); if s.to - s.from > 0.005 { kept.append(s) } }
            side.stretches = kept; side.holes = Self.united(side.holes)
            sides.append(side)
        }
    }
    /// Épaisseur le long d'un mur : la moitié là où une pièce lui tourne le dos, l'épaisseur connue ou habituelle ailleurs.
    private static func split(_ p: FloorPlan, _ w: FloorPlan.Wall, _ from: Double, _ to: Double, _ x: (Double) -> Double) -> [Stretch] {
        let known = (p.backs[w.id] ?? []).map { b in (from: max(from, min(x(b.from), x(b.to))), to: min(to, max(x(b.from), x(b.to))), depth: b.thickness / 2) }.filter { $0.to - $0.from > 0.05 }.sorted { $0.from < $1.from }
        let own = p.work(of: w.id)?.partition.map { $0.thickness / 2 }
        let outer = own ?? p.edits.thickness[p.root(w.id)] ?? Dollhouse.usual, isOuter = own == nil
        var out: [Stretch] = [], at = from
        for k in known {
            guard k.to > at + 0.01 else { continue }
            let start = max(at, k.from)
            // Un petit reste entre deux pièces est le bout de la cloison qui les sépare.
            if start - at > 0.3 { out.append(Stretch(from: at, to: start, depth: outer, isOuter: isOuter, wall: w)) } else if start > at { out.append(Stretch(from: at, to: start, depth: k.depth, isOuter: false, wall: w)) }
            out.append(Stretch(from: start, to: k.to, depth: k.depth, isOuter: false, wall: w))
            at = k.to
        }
        if to - at > (known.isEmpty ? 0.005 : 0.3) { out.append(Stretch(from: at, to: to, depth: outer, isOuter: isOuter, wall: w)) } else if to > at, let l = known.last { out.append(Stretch(from: at, to: to, depth: l.depth, isOuter: false, wall: w)) }
        return out
    }
    private static func holes(_ p: FloorPlan, _ w: FloorPlan.Wall, _ v: V2) -> [Hole] {
        p.openings.compactMap { o in
            guard o.storey == w.storey, o.width > 0.05 else { return nil }
            let isOwn = o.wall == w.id, middle = (o.start + o.end) / 2 - w.start, away = abs(cross(v, middle)), along = dotted(middle, v)
            guard isOwn || (abs(cross(v, (o.end - o.start) / o.width)) < 0.2 && along > 0 && along < w.length && away < (o.room == w.room ? 0.25 : 0.55) && !(o.room == w.room && o.wall != nil)) else { return nil }
            // Une fenêtre vue de l'autre pièce ne perce ce mur que s'il lui tourne vraiment le dos.
            if !isOwn, o.room != w.room, !(p.backs[w.id] ?? []).contains(where: { $0.wall == o.wall }) && o.wall != nil { return nil }
            let a = dotted(o.start - w.start, v), b = dotted(o.end - w.start, v)
            return Hole(kind: o.kind, isMine: isOwn || o.room == w.room, x0: max(0, min(a, b)), x1: min(w.length, max(a, b)), y0: max(0, o.base - w.base), y1: min(w.height - 0.02, o.base - w.base + o.height))
        }.filter { $0.x1 - $0.x0 > 0.05 && $0.y1 - $0.y0 > 0.05 }
    }
    /// La même porte vue des deux pièces donne un seul trou.
    private static func united(_ all: [Hole]) -> [Hole] {
        var out: [Hole] = []
        for h in all.sorted(by: { $0.isMine && !$1.isMine }) {
            if let i = out.firstIndex(where: { min($0.x1, h.x1) - max($0.x0, h.x0) > 0.3 * min($0.x1 - $0.x0, h.x1 - h.x0) && min($0.y1, h.y1) > max($0.y0, h.y0) }) {
                out[i].x0 = min(out[i].x0, h.x0); out[i].x1 = max(out[i].x1, h.x1); out[i].y0 = min(out[i].y0, h.y0); out[i].y1 = max(out[i].y1, h.y1)
                if out[i].kind == .opening { out[i].kind = h.kind }
            } else { out.append(h) }
        }
        return out.sorted { $0.x0 < $1.x0 }
    }

    func build(into house: inout Dollhouse, _ floors: inout Shaper, _ ground: inout Shaper) {
        // Largeur de l'ombre au sol, plus fine dans un couloir.
        let reach = min(0.42, room.area / max(room.perimeter, 0.1) * 0.8), paint = plan.paint(of: room)
        for (k, s) in sides.enumerated() {
            let before = sides[(k + sides.count - 1) % sides.count], after = sides[(k + 1) % sides.count]
            for (i, t) in s.stretches.enumerated() {
                let isFirst = i == 0 && t.from < 1e-6, isLast = i == s.stretches.count - 1 && s.length - t.to < 1e-6
                let head = isFirst ? Self.corner(before, s, before.stretches.last { before.length - $0.to < 1e-6 }?.depth, t.depth, atStart: true) : nil
                let tail = isLast ? Self.corner(s, after, t.depth, after.stretches.first { $0.from < 1e-6 }?.depth, atStart: false) : nil
                var body = Shaper(), frames = Shaper(), leaves = Shaper()
                let w = t.wall, base = w.base, top = max(w.height, 0.1)
                func at(_ x: Double, _ y: Double, _ d: Double) -> V3 { let p = s.start + s.way * x + s.out * d; return V3(p.x, base + y, p.y) }
                // Vu de la pièce, x va vers la gauche ou la droite selon le sens du contour.
                let flips = cross(s.way, s.out) > 0
                func face(_ m: Dollhouse.Matter, _ a: V3, _ b: V3, _ c: V3, _ d: V3, _ mirrored: Bool) { if mirrored { body.quad(m, d, c, b, a) } else { body.quad(m, a, b, c, d) } }
                let holes = s.holes.compactMap { h -> Hole? in var h = h; h.x0 = max(h.x0, t.from); h.x1 = min(h.x1, t.to); return h.x1 - h.x0 > 0.02 ? h : nil }
                let cuts = Set([t.from, t.to] + holes.flatMap { [$0.x0, $0.x1] }).sorted(), outerStart = head ?? t.from, outerEnd = tail ?? t.to
                for (x0, x1) in zip(cuts, cuts.dropFirst()) where x1 - x0 > 1e-6 {
                    var y = 0.0
                    let spans = holes.filter { $0.x0 <= x0 + 1e-9 && $0.x1 >= x1 - 1e-9 }.sorted { $0.y0 < $1.y0 }.map { ($0.y0, $0.y1) } + [(top, top)]
                    for (low, high) in spans {
                        if low - y > 1e-6 {
                            face(paint, at(x0, y, 0), at(x1, y, 0), at(x1, low, 0), at(x0, low, 0), flips)
                            if t.isOuter {
                                let a = x0 <= t.from + 1e-9 ? outerStart : x0, b = x1 >= t.to - 1e-9 ? outerEnd : x1, foot = y < 1e-9 ? -0.12 : y
                                face(.wall, at(b, foot, t.depth), at(a, foot, t.depth), at(a, low, t.depth), at(b, low, t.depth), flips)
                            }
                        }
                        y = max(y, high)
                    }
                }
                face(.crown, at(t.from, top, 0), at(t.to, top, 0), at(outerEnd, top, t.depth), at(outerStart, top, t.depth), flips)
                // Un bout de mur se ferme s'il ne continue pas : ni au coin, ni par un morceau aussi épais.
                func goes(on n: Int, _ x: Double, _ end: (Stretch) -> Double) -> Bool { s.stretches.indices.contains(n) && abs(end(s.stretches[n]) - x) < 1e-6 && s.stretches[n].depth >= t.depth - 1e-6 }
                if head == nil, !goes(on: i - 1, t.from, { $0.to }) { face(.wall, at(t.from, -0.12, t.depth), at(t.from, -0.12, 0), at(t.from, top, 0), at(t.from, top, t.depth), flips) }
                if tail == nil, !goes(on: i + 1, t.to, { $0.from }) { face(.wall, at(t.to, -0.12, 0), at(t.to, -0.12, t.depth), at(t.to, top, t.depth), at(t.to, top, 0), flips) }
                for h in holes {
                    face(.wall, at(h.x0, h.y0, 0), at(h.x0, h.y0, t.depth), at(h.x0, h.y1, t.depth), at(h.x0, h.y1, 0), flips)
                    face(.wall, at(h.x1, h.y0, t.depth), at(h.x1, h.y0, 0), at(h.x1, h.y1, 0), at(h.x1, h.y1, t.depth), flips)
                    face(.wall, at(h.x0, h.y1, t.depth), at(h.x1, h.y1, t.depth), at(h.x1, h.y1, 0), at(h.x0, h.y1, 0), flips)
                    if h.y0 > 0.02 { face(.wall, at(h.x0, h.y0, 0), at(h.x1, h.y0, 0), at(h.x1, h.y0, t.depth), at(h.x0, h.y0, t.depth), flips) }
                    else {
                        let p = [(h.x0, 0.0), (h.x1, 0.0), (h.x1, t.depth), (h.x0, t.depth)].map { s.start + s.way * $0.0 + s.out * $0.1 }
                        floors.sheet(plan.floor(of: room), p, y: room.base)
                    }
                    fit(h, t, s, base, &frames, &leaves)
                }
                // Plinthes, sauf devant les portes et les passages.
                var x = t.from
                for h in holes.filter({ $0.y0 < 0.1 }) + [Hole(kind: .opening, isMine: true, x0: t.to, x1: t.to, y0: 0, y1: 0)] {
                    let end = h.kind == .door ? h.x0 - 0.06 : h.x0
                    if end - x > 0.03 { put(&frames, .trim, s, base, x, end, 0, 0.075, -0.012, 0) }
                    x = h.kind == .door ? h.x1 + 0.06 : h.x1
                }
                var dusk = Shaper()
                shade(s, before, after, t, holes, base, reach, &ground, &dusk)
                let out = t.isOuter ? V3(s.out.x, 0, s.out.y) : nil, owner = t.isOuter ? w.id : nil
                let screen = Dollhouse.Screen(at: F3(Float(s.start.x), Float(base), Float(s.start.y)), out: F3(Float(s.out.x), 0, Float(s.out.y)), along: F3(Float(s.way.x), 0, Float(s.way.y)),
                                              from: Float(t.from), to: Float(t.to), low: Float(base), high: Float(base + top))
                house.take(dusk, .shades, room.storey, owner: owner, outward: out, screen: screen)
                house.take(body, .walls, room.storey, owner: owner, outward: out, screen: screen)
                house.take(frames, .frames, room.storey, owner: owner, outward: out, screen: screen)
                house.take(leaves, .leaves, room.storey, owner: owner, outward: out, screen: screen)
            }
        }
    }
    /// Ombres douces : au sol le long du mur, au pied du mur, et dans ses angles.
    private func shade(_ s: Side, _ before: Side, _ after: Side, _ t: Stretch, _ holes: [Hole], _ base: Double, _ reach: Double, _ ground: inout Shaper, _ dusk: inout Shaper) {
        func at(_ x: Double, _ y: Double, _ d: Double) -> V3 { let p = s.start + s.way * x + s.out * d; return V3(p.x, y, p.y) }
        // Bord intérieur de l'ombre au coin : les deux murs s'y rejoignent.
        func mitre(_ o: V2) -> Double { let k = 1 + dotted(o, s.out); return k > 0.15 ? dotted(o + s.out, s.way) / k * -reach : 0 }
        let isFirst = t.from < 1e-6, isLast = s.length - t.to < 1e-6, y = room.base + 0.003
        var x = t.from
        for h in holes.filter({ $0.kind == .opening && $0.y0 < 0.1 }) + [Hole(kind: .opening, isMine: true, x0: t.to, x1: t.to, y0: 0, y1: 0)] {
            if h.x0 - x > 0.02 {
                var a = x < 1e-6 ? mitre(before.out) : x, b = s.length - h.x0 < 1e-6 ? s.length + mitre(after.out) : h.x0
                if a > b { a = (a + b) / 2; b = a }
                ground.shade([at(x, y, 0), at(h.x0, y, 0), at(b, y, -reach), at(a, y, -reach)], [V2(0, 0), V2(0, 0), V2(1, 0), V2(1, 0)])
            }
            x = h.x1
        }
        let low = 0.34, top = max(t.wall.height, 0.1), d = -0.003
        x = t.from
        for h in holes.filter({ $0.y0 < low }) + [Hole(kind: .opening, isMine: true, x0: t.to, x1: t.to, y0: 0, y1: 0)] {
            if h.x0 - x > 0.02 { dusk.shade([at(x, base, d), at(h.x0, base, d), at(h.x0, base + min(low, top), d), at(x, base + min(low, top), d)], [V2(0, 0), V2(0, 0), V2(1, 0), V2(1, 0)]) }
            x = h.x1
        }
        // Un angle rentrant seulement : sur un angle sortant, la lumière passe.
        func isInner(_ a: Side, _ b: Side) -> Bool { dotted(a.out, b.way) > 0.25 }
        if isFirst, !before.stretches.isEmpty, isInner(before, s) {
            let e = min(0.34, t.to - t.from, (holes.first?.x0 ?? .infinity) - 0.07)
            if e > 0.08 { dusk.shade([at(0, base, d), at(0, base + top, d), at(e, base + top, d), at(e, base, d)], [V2(0, 0), V2(0, 0), V2(1, 0), V2(1, 0)]) }
        }
        if isLast, !after.stretches.isEmpty, isInner(s, after) {
            let e = min(0.34, t.to - t.from, s.length - (holes.map(\.x1).max() ?? -.infinity) - 0.07)
            if e > 0.08 { let l = s.length; dusk.shade([at(l, base, d), at(l, base + top, d), at(l - e, base + top, d), at(l - e, base, d)], [V2(0, 0), V2(0, 0), V2(1, 0), V2(1, 0)]) }
        }
    }
    /// Où finit la face extérieure au coin, comptée le long de ce côté. `nil` : pas de mur voisin, le bout se ferme.
    private static func corner(_ a: Side, _ b: Side, _ da: Double?, _ db: Double?, atStart: Bool) -> Double? {
        guard let da, let db else { return nil }
        let c = cross(a.way, b.way)
        guard abs(c) > 0.05 else { return atStart ? 0 : a.length }
        // a.out·da + a.way·α = b.out·db + b.way·β, depuis le coin.
        let d = b.out * db - a.out * da
        let x = atStart ? cross(d, a.way) / c : cross(d, b.way) / c
        return atStart ? min(0.8, max(-0.8, x)) : a.length + min(0.8, max(-0.8, x))
    }
    /// Boîte posée le long du mur : x sur sa longueur, y depuis son pied, d vers le dehors.
    private func put(_ q: inout Shaper, _ m: Dollhouse.Matter, _ s: Side, _ base: Double, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, _ d0: Double, _ d1: Double, round: Double = 0.003) {
        aim(&q, s, base)
        let k = cross(s.way, s.out) > 0 ? 1.0 : -1
        q.box(m, V3(x0, y0, d0 * k), V3(x1, y1, d1 * k), round: round)
    }
    private func aim(_ q: inout Shaper, _ s: Side, _ base: Double) { q.origin = V3(s.start.x, base, s.start.y); q.angle = atan2(s.way.y, s.way.x) }

    /// Huisserie, vantail, vitrage.
    private func fit(_ h: Hole, _ t: Stretch, _ s: Side, _ base: Double, _ frames: inout Shaper, _ leaves: inout Shaper) {
        let k = cross(s.way, s.out) > 0 ? 1.0 : -1, mid = t.isOuter ? t.depth / 2 : t.depth
        switch h.kind {
        case .opening: break
        case .door:
            // Chambranle du côté de la pièce, puis l'habillage du passage.
            put(&frames, .trim, s, base, h.x0 - 0.06, h.x0 + 0.004, 0, h.y1 + 0.06, -0.014, 0.004); put(&frames, .trim, s, base, h.x1 - 0.004, h.x1 + 0.06, 0, h.y1 + 0.06, -0.014, 0.004)
            put(&frames, .trim, s, base, h.x0 + 0.004, h.x1 - 0.004, h.y1 - 0.004, h.y1 + 0.06, -0.014, 0.004)
            put(&frames, .trim, s, base, h.x0, h.x0 + 0.02, 0, h.y1, 0, t.depth, round: 0); put(&frames, .trim, s, base, h.x1 - 0.02, h.x1, 0, h.y1, 0, t.depth, round: 0)
            put(&frames, .trim, s, base, h.x0 + 0.02, h.x1 - 0.02, h.y1 - 0.02, h.y1, 0, t.depth, round: 0)
            guard h.isMine else { return }
            put(&leaves, .door, s, base, h.x0 + 0.022, h.x1 - 0.022, 0.008, h.y1 - 0.022, mid - 0.02, mid + 0.02)
            let x = h.x1 - 0.085, y = min(1.0, h.y1 * 0.5)
            aim(&leaves, s, base)
            for side in [-1.0, 1] {
                let z = (mid + side * 0.02) * k, out = side * k
                leaves.bar(.metal, V3(x, y, z), V3(x, y, z + out * 0.008), 0.024); leaves.bar(.metal, V3(x, y, z), V3(x, y, z + out * 0.045), 0.009)
                leaves.bar(.metal, V3(x + 0.008, y, z + out * 0.045), V3(x - 0.115, y, z + out * 0.045), 0.0085)
            }
        case .window:
            let e = 0.05, d0 = mid - 0.032, d1 = mid + 0.032, w = h.x1 - h.x0, panes = max(1, min(4, Int((w / 0.75).rounded())))
            put(&frames, .trim, s, base, h.x0, h.x0 + e, h.y0, h.y1, d0, d1); put(&frames, .trim, s, base, h.x1 - e, h.x1, h.y0, h.y1, d0, d1)
            put(&frames, .trim, s, base, h.x0 + e, h.x1 - e, h.y0, h.y0 + e, d0, d1); put(&frames, .trim, s, base, h.x0 + e, h.x1 - e, h.y1 - e, h.y1, d0, d1)
            for i in 1..<max(panes, 1) where panes > 1 { let x = h.x0 + w * Double(i) / Double(panes); put(&frames, .trim, s, base, x - 0.04, x + 0.04, h.y0 + e, h.y1 - e, d0, d1) }
            if h.isMine { put(&leaves, .glass, s, base, h.x0 + e, h.x1 - e, h.y0 + e, h.y1 - e, mid - 0.004, mid + 0.004, round: 0) }
            if h.y0 > 0.25 { put(&frames, .trim, s, base, h.x0 - 0.03, h.x1 + 0.03, h.y0 - 0.025, h.y0, -0.035, d0) }
        }
    }
}
