import Foundation

/// La pièce en maquette pendant le scan : murs, portes, fenêtres et meubles reconnus, et tout ce qui n'a pas encore été vu.
/// Tout reste dans le repère du scan : la même liste sert à la maquette et à l'image de la caméra.
public struct LiveRoom: Sendable {
    public private(set) var pieces: [Dollhouse.Piece] = []
    /// Carreaux jamais vus, des murs et du sol : quatre coins chacun.
    public private(set) var holes: [[V3]] = []
    /// Part des murs et du sol déjà vue, de 0 à 1. Vide tant que les murs ne sont pas connus.
    public private(set) var share: Double?
    /// Meubles reconnus.
    public private(set) var items: [FloorPlan.Item.Kind] = []
    /// Hauteur du sol.
    public private(set) var level = 0.0

    /// Côté d'un carreau, en mètres.
    public static let tile = 0.25

    /// `scan` : ce que l'iPhone a reconnu jusqu'ici. `eye` : place de l'iPhone, qui dit de quel côté d'un mur est la pièce.
    /// Vide tant que rien n'est connu, ni sol ni mur.
    public init?(_ scan: RoomScan?, _ coverage: Coverage, map: CoverageMap?, eye: V3) {
        // Un mur proposé deux fois se dessinerait en double.
        let scan = scan?.tidied, walls = scan?.surfaces.filter { $0.isWall && $0.width > 0.1 && $0.height > 0.1 } ?? []
        guard map != nil || !walls.isEmpty else { return nil }
        var q = Shaper()
        let feet = walls.map { $0.pose.center.y - $0.height / 2 }.sorted()
        level = feet.isEmpty ? map?.level ?? 0 : feet[feet.count / 2]
        guard let scan, !walls.isEmpty else {
            if let map { ground(map, &q) }
            keep(q.parts)
            return
        }
        let cells = coverage.cells, plan = FloorPlan(scans: [scan])
        var seen = 0
        for w in walls { wall(w, scan, cells, eye, &q, &seen) }
        if let mount = plan.mount {
            // Le contour fermé par les murs : on sait alors quel sol manque. Avant, seul le sol déjà vu se dessine.
            if let r = plan.rooms.first, r.isComplete, r.outline.count > 2 {
                let outline = r.outline.map { p in let b = mount.back(V3(p.x, 0, p.y)); return V2(b.x, b.z) }
                q.sheet(.planks, outline, y: level)
                floor(outline, scan, cells, &seen)
            } else if let map { ground(map, &q, among: walls) }
            keep(q.parts)
            var things: [Dollhouse.Matter: Shaper.Part] = [:]
            for i in plan.items {
                items.append(i.kind)
                for (m, p) in Furniture(i, plan, among: plan.items).shape().parts where m != .shade {
                    var all = things[m] ?? Shaper.Part()
                    let first = UInt32(all.positions.count)
                    all.positions += p.positions.map { F3(mount.back(V3($0))) }
                    all.normals += p.normals.map { F3(mount.turned(V3($0))) }
                    all.uvs += p.uvs; all.triangles += p.triangles.map { $0 + first }
                    things[m] = all
                }
            }
            keep(things, .furniture)
        } else { keep(q.parts) }
        share = seen + holes.count > 0 ? Double(seen) / Double(seen + holes.count) : nil
    }

    private mutating func keep(_ parts: [Dollhouse.Matter: Shaper.Part], _ layer: Dollhouse.Layer? = nil) {
        for m in Dollhouse.Matter.allCases {
            guard let p = parts[m], !p.triangles.isEmpty else { continue }
            pieces.append(Dollhouse.Piece(layer: layer ?? (m == .planks ? .floors : .walls), matter: m, storey: 0, owner: nil, outward: nil, screen: nil, positions: p.positions, normals: p.normals, uvs: p.uvs, triangles: p.triangles))
        }
    }

    // MARK: Murs

    /// Le mur percé de ses ouvertures. Seule la face tournée vers la pièce existe : de dehors, on voit à travers.
    private mutating func wall(_ w: RoomScan.Surface, _ scan: RoomScan, _ cells: Set<SIMD3<Int32>>, _ eye: V3, _ q: inout Shaper, _ seen: inout Int) {
        let half = w.width / 2, top = w.height / 2, isFront = dot(w.pose.z, eye - w.pose.center) >= 0, n = isFront ? w.pose.z : -w.pose.z
        func at(_ x: Double, _ y: Double, _ d: Double = 0) -> V3 { w.pose.center + w.pose.x * x + w.pose.y * y + n * d }
        /// `cross(x, y)` peut regarder d'un côté ou de l'autre : le dessin suit `n`.
        let turns = dot(cross(w.pose.x, w.pose.y), n) < 0
        func face(_ m: Dollhouse.Matter, _ a: V3, _ b: V3, _ c: V3, _ d: V3) { if turns { q.quad(m, d, c, b, a) } else { q.quad(m, a, b, c, d) } }

        var gaps: [(x0: Double, x1: Double, y0: Double, y1: Double)] = []
        for o in scan.surfaces {
            guard case .opening(let kind) = o.kind else { continue }
            let e = o.pose.center - w.pose.center, x = dot(e, w.pose.x), y = dot(e, w.pose.y)
            guard o.parent == w.id || (o.parent == nil && abs(dot(e, w.pose.z)) < 0.25 && abs(x) < half && abs(dot(o.pose.x, w.pose.x)) > 0.95) else { continue }
            let g = (x0: max(-half, x - o.width / 2), x1: min(half, x + o.width / 2), y0: max(-top, y - o.height / 2), y1: min(top, y + o.height / 2))
            guard g.x1 - g.x0 > 0.05, g.y1 - g.y0 > 0.05 else { continue }
            gaps.append(g)
            fit(kind, o, &q)
        }
        let cuts = Set([-half, half] + gaps.flatMap { [$0.x0, $0.x1] }).sorted()
        for (a, b) in zip(cuts, cuts.dropFirst()) where b - a > 1e-6 {
            var y = -top
            for (low, high) in gaps.filter({ $0.x0 <= a + 1e-9 && $0.x1 >= b - 1e-9 }).map({ ($0.y0, $0.y1) }).sorted(by: { $0.0 < $1.0 }) + [(top, top)] {
                if low - y > 1e-6 { face(.paintWhite, at(a, y), at(b, y), at(b, low), at(a, low)) }
                y = max(y, high)
            }
        }
        // La tranche du haut reste visible de partout : elle dessine le contour de la pièce.
        let edge = [at(-half, top), at(half, top), at(half, top, -0.08), at(-half, top, -0.08)]
        if cross(edge[1] - edge[0], edge[2] - edge[0]).y > 0 { q.quad(.crown, edge[0], edge[1], edge[2], edge[3]) } else { q.quad(.crown, edge[3], edge[2], edge[1], edge[0]) }

        let columns = max(1, Int((w.width / Self.tile).rounded())), rows = max(1, Int((w.height / Self.tile).rounded())), tw = w.width / Double(columns), th = w.height / Double(rows)
        for j in 0..<rows { for i in 0..<columns {
            let x = -half + (Double(i) + 0.5) * tw, y = -top + (Double(j) + 0.5) * th
            if gaps.contains(where: { x > $0.x0 - 0.05 && x < $0.x1 + 0.05 && y > $0.y0 - 0.05 && y < $0.y1 + 0.05 }) { continue }
            var found = 0
            for v in -1...1 { for u in -1...1 {
                let k = (x + Double(u) * tw / 3, y + Double(v) * th / 3)
                if (-2...2).contains(where: { cells.contains(Coverage.cell(at(k.0, k.1, Double($0) * 0.1))) }) { found += 1 }
            } }
            if found >= 3 { seen += 1; continue }
            // Derrière une armoire, le mur ne se verra jamais : inutile de le réclamer.
            if Self.isHidden(at(x, y, 0.12), scan) || Self.isHidden(at(x, y, 0.35), scan) { continue }
            let a = tw / 2 - 0.012, b = th / 2 - 0.012
            holes.append([at(x - a, y - b, 0.01), at(x + a, y - b, 0.01), at(x + a, y + b, 0.01), at(x - a, y + b, 0.01)])
        } }
    }
    private func fit(_ kind: FloorPlan.Opening.Kind, _ o: RoomScan.Surface, _ q: inout Shaper) {
        let old = (q.origin, q.angle), a = o.width / 2, b = o.height / 2, e = 0.05
        q.origin = o.pose.center; q.angle = atan2(o.pose.x.z, o.pose.x.x)
        defer { q.origin = old.0; q.angle = old.1 }
        guard kind != .opening, a > e * 1.5, b > e * 1.5 else { return }
        q.box(kind == .door ? .door : .glass, V3(-a + e, -b + (kind == .door ? 0 : e), -0.02), V3(a - e, b - e, 0.02), round: 0)
        q.box(.trim, V3(-a, -b, -0.035), V3(-a + e, b, 0.035), round: 0); q.box(.trim, V3(a - e, -b, -0.035), V3(a, b, 0.035), round: 0)
        q.box(.trim, V3(-a + e, b - e, -0.035), V3(a - e, b, 0.035), round: 0)
        if kind == .window { q.box(.trim, V3(-a + e, -b, -0.035), V3(a - e, -b + e, 0.035), round: 0) }
    }
    /// Vrai dans un meuble reconnu, ou tout contre.
    private static func isHidden(_ p: V3, _ scan: RoomScan) -> Bool {
        scan.objects.contains { o in
            let e = p - o.pose.center
            return abs(dot(e, o.pose.x)) < o.size.x / 2 + 0.1 && abs(dot(e, o.pose.y)) < o.size.y / 2 + 0.1 && abs(dot(e, o.pose.z)) < o.size.z / 2 + 0.1
        }
    }

    // MARK: Sol

    private mutating func floor(_ outline: [V2], _ scan: RoomScan, _ cells: Set<SIMD3<Int32>>, _ seen: inout Int) {
        let low = outline.reduce(outline[0]) { pointwiseMin($0, $1) }, high = outline.reduce(outline[0]) { pointwiseMax($0, $1) }, t = Self.tile
        // Un contour aberrant ne doit pas figer l'app.
        guard high.x - low.x < 40, high.y - low.y < 40 else { return }
        for j in 0..<Int(((high.y - low.y) / t).rounded(.up)) { for i in 0..<Int(((high.x - low.x) / t).rounded(.up)) {
            let c = low + V2(Double(i) + 0.5, Double(j) + 0.5) * t
            guard Polygon.contains(outline, c) else { continue }
            var found = 0
            for v in -1...1 { for u in -1...1 {
                let p = V3(c.x + Double(u) * t / 3, level, c.y + Double(v) * t / 3)
                if (-2...2).contains(where: { cells.contains(Coverage.cell(p + V3(0, Double($0) * 0.1, 0))) }) { found += 1 }
            } }
            if found >= 3 { seen += 1; continue }
            // Sous un lit ou un canapé, le sol reste caché.
            if [0.05, 0.3, 0.6].contains(where: { Self.isHidden(V3(c.x, level + $0, c.y), scan) }) { continue }
            let a = t / 2 - 0.012, y = level + 0.01
            holes.append([V3(c.x - a, y, c.y + a), V3(c.x + a, y, c.y + a), V3(c.x + a, y, c.y - a), V3(c.x - a, y, c.y - a)])
        } }
    }
    /// Sans contour connu : le sol vu, les murs vus en petits blocs, et un trait dressé là où le bord du sol n'a pas de mur.
    /// Près d'un mur déjà reconnu, pas de blocs : il serait dessiné deux fois.
    private mutating func ground(_ map: CoverageMap, _ q: inout Shaper, among walls: [RoomScan.Surface] = []) {
        let s = CoverageMap.pitch
        func tile(_ x: Int, _ y: Int) -> CoverageMap.Tile {
            let t = map.tiles[y * map.columns + x]
            guard t != .unseen, t != .floor, !walls.isEmpty else { return t }
            let p = map.origin + V2(Double(x) + 0.5, Double(y) + 0.5) * s
            return walls.contains { $0.reach(to: p) < 0.35 } ? .floor : t
        }
        for y in 0..<map.rows {
            var x = 0
            while x < map.columns {
                let t = tile(x, y), first = x
                while x < map.columns, tile(x, y) == t { x += 1 }
                guard t != .unseen else { continue }
                let a = map.origin + V2(Double(first), Double(y)) * s, b = map.origin + V2(Double(x), Double(y + 1)) * s
                switch t {
                case .wall: q.box(.paintWhite, V3(a.x, level, a.y), V3(b.x, level + 1.2, b.y), round: 0)
                case .partial: q.box(.paintGrey, V3(a.x, level, a.y), V3(b.x, level + 0.5, b.y), round: 0)
                default: q.quad(.planks, V3(a.x, level, b.y), V3(b.x, level, b.y), V3(b.x, level, a.y), V3(a.x, level, a.y))
                }
                guard t == .missing else { continue }
                let m = (a + b) / 2, h = level + 0.8
                holes.append([V3(a.x, level, m.y), V3(b.x, level, m.y), V3(b.x, h, m.y), V3(a.x, h, m.y)])
                holes.append([V3(m.x, level, a.y), V3(m.x, level, b.y), V3(m.x, h, b.y), V3(m.x, h, a.y)])
            }
        }
    }

    /// Coins opposés de la maquette.
    public var bounds: (min: V3, max: V3)? {
        var low = F3(repeating: .infinity), high = -low
        for p in pieces { for q in p.positions { low = pointwiseMin(low, q); high = pointwiseMax(high, q) } }
        return low.x <= high.x ? (V3(low), V3(high)) : nil
    }
    /// « Canapé, Table, 4 × Chaise ».
    public var inventory: String {
        FloorPlan.Item.Kind.allCases.compactMap { k -> String? in let n = items.count { $0 == k }; return n == 0 ? nil : n == 1 ? k.title : "\(n) × \(k.title)" }.joined(separator: ", ")
    }
}

extension FloorPlan.Mount {
    /// Le chemin inverse : une place de la maquette (x, hauteur, z) dans le repère de l'appareil.
    func back(_ p: V3) -> V3 { turned(V3(p.x + corner.x, 0, p.z + corner.z)) + V3(0, p.y + corner.y, 0) }
    func turned(_ v: V3) -> V3 { V3(v.x * cos(turn) + v.z * sin(turn), v.y, -v.x * sin(turn) + v.z * cos(turn)) }
}

extension RoomScan {
    /// Le même relevé dans le repère du scan, quand l'iPhone s'est repéré un peu à côté.
    public func moved(_ n: Nudge) -> RoomScan {
        guard !n.isNone else { return self }
        var out = self
        for i in surfaces.indices { out.surfaces[i].pose = n.applied(to: surfaces[i].pose) }
        for i in objects.indices { out.objects[i].pose = n.applied(to: objects[i].pose) }
        return out
    }
}
