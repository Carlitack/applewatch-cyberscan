import Foundation

/// Cloisons ajoutées ou enlevées. Le relevé d'origine reste intact : les travaux se rejouent par-dessus, dans l'ordre.
extension FloorPlan {
    public struct Partition: Codable, Sendable, Equatable {
        /// Épaisseur courante : deux plaques de 13 mm sur un rail de 48.
        public static let usual = 0.072
        public var room: UUID
        /// Axe de la cloison, dans le plan non corrigé. Ses bouts vont jusqu'au mur, où qu'il soit.
        var points: [V2]
        public var thickness: Double
        /// Vrai si elle va d'un mur à un autre : la pièce est coupée en deux. Sinon elle s'arrête en route.
        public var isWhole: Bool
        /// Le côté gauche de l'axe garde l'identité et le nom de la pièce.
        var keepsLeft = true
    }
    public struct Work: Codable, Sendable, Equatable, Identifiable {
        public enum Action: Codable, Sendable, Equatable { case build(Partition), open(wall: UUID, back: UUID) }
        public var id: UUID, title: String, action: Action
        public var partition: Partition? { if case .build(let p) = action { return p } else { return nil } }
    }
    /// Pièce derrière un mur, et la face qu'on y voit.
    public struct Neighbour: Sendable, Equatable, Identifiable { public var id: UUID { wall }; public var wall: UUID, room: Room }

    /// Face d'une cloison ajoutée. Un segment de plus que l'axe : le bout libre.
    struct Face: Sendable, Equatable { var work: UUID, segment: Int }
    /// Plafond d'une pièce, et ce qu'une vraie mesure de hauteur y change.
    struct Cover: Sendable, Equatable { var ceiling: Ceiling, scale: Double }
    struct Fill: Sendable, Equatable { var storey: Int, outline: [V2] }
    /// Ce que les travaux ont changé.
    struct Traces: Sendable, Equatable {
        /// Mur du relevé d'où vient chaque morceau.
        var roots: [UUID: UUID] = [:]
        /// Murs et pièces dont les dimensions ne viennent plus du scan seul.
        var remade: Set<UUID> = []
        var faces: [UUID: Face] = [:], covers: [UUID: Cover] = [:], fills: [Fill] = []
        var done: Set<UUID> = [], problems: [UUID: EditError] = [:]
    }

    public var works: [Work] { edits.works }
    /// Cloison ajoutée à laquelle appartient cette face.
    public func work(of wall: UUID) -> Work? { traces.faces[wall].flatMap { f in edits.works.first { $0.id == f.work } } }
    func root(_ wall: UUID) -> UUID { traces.roots[wall] ?? wall }

    /// Pièces qu'on peut réunir à celle de ce mur en l'enlevant.
    public func neighbours(of wall: UUID) -> [Neighbour] {
        guard traces.faces[wall] == nil else { return [] }
        return (backs[wall] ?? []).compactMap { b in
            guard traces.faces[b.wall] == nil, let w = walls.first(where: { $0.id == b.wall }) else { return nil }
            return rooms.first { $0.id == w.room }.map { Neighbour(wall: b.wall, room: $0) }
        }
    }

    /// Monte une cloison le long de cette ligne, sur le plan affiché. Un bout au moins touche un mur ; à quelques degrés près, elle se met d'équerre.
    @discardableResult
    public mutating func build(_ line: [V2], thickness: Double = Partition.usual, storey: Int) throws -> UUID {
        guard line.count > 1, line.count < 90 else { throw EditError.noPlace }
        let middle = (line[0] + line[1]) / 2
        guard let r = rooms.first(where: { $0.storey == storey && Polygon.contains($0.outline, middle) }) else { throw EditError.leavesRoom }
        func gap(_ p: V2) -> Double { Site.locate(r.outline, p, within: .infinity).map { norm($0.at - p) } ?? .infinity }
        var p = gap(line[0]) > 0.3 && gap(line[line.count - 1]) <= 0.3 ? Array(line.reversed()) : line
        guard gap(p[0]) <= 0.3, let foot = Site.locate(r.outline, p[0], within: 0.31) else { throw EditError.startsAway }
        let isWhole = gap(p[p.count - 1]) < 0.2, n = r.outline.count, side = r.outline[(foot.edge + 1) % n] - r.outline[foot.edge]
        p[0] = foot.at
        p = Site.squared(p, to: side)
        let k = scale, id = UUID(), q = Partition(room: r.id, points: p.map { $0 / k }, thickness: thickness, isWhole: isWhole)
        try change { e, _ in e.works.append(Work(id: id, title: "Cloison, \(r.name)", action: .build(q))) }
        // La plus grande des deux parties garde le nom.
        let fresh = Site.derived(id, 0)
        if let a = rooms.first(where: { $0.id == r.id }), let b = rooms.first(where: { $0.id == fresh }), b.area > a.area {
            try change { e, _ in e.works[e.works.count - 1].action = .build(Partition(room: q.room, points: q.points, thickness: q.thickness, isWhole: isWhole, keepsLeft: false)) }
        }
        return id
    }

    /// Enlève ce qui sépare deux pièces, sur toute leur partie commune. La plus grande garde son nom.
    public mutating func open(_ wall: UUID, on back: UUID) throws {
        guard let w = walls.first(where: { $0.id == wall }), let v = walls.first(where: { $0.id == back }), let a = rooms.first(where: { $0.id == w.room }), let b = rooms.first(where: { $0.id == v.room }) else { throw EditError.noPlace }
        let action = a.area >= b.area ? Work.Action.open(wall: wall, back: back) : Work.Action.open(wall: back, back: wall)
        try change { e, _ in e.works.append(Work(id: UUID(), title: "Mur enlevé, \(a.name) et \(b.name)", action: action)) }
    }

    /// Revient sur des travaux : retire une cloison ajoutée, ou remet un mur enlevé. Ce qui a été posé depuis reste à sa place, si un mur s'y trouve encore.
    public mutating func demolish(_ work: UUID) {
        guard let k = edits.works.firstIndex(where: { $0.id == work }) else { return }
        let late = edits.holes.filter { ($0.value.stage ?? 0) > k }.compactMap { id, h in openings.first { $0.id == id }.map { (id: id, hole: h, seen: $0) } }
        let after = fixtures.filter { ($0.stage ?? 0) > k }
        edits.works.remove(at: k)
        edits.holes = edits.holes.filter { ($0.value.stage ?? 0) <= k }
        edits.fixtures.removeAll { ($0.stage ?? 0) > k }
        adjust()
        // Des travaux qui s'appuyaient sur ceux-là.
        let done = traces.done
        edits.works.removeAll { !done.contains($0.id) }
        let stage = edits.works.isEmpty ? nil : edits.works.count
        func seat(_ p: V2, _ storey: Int) -> Wall? {
            walls.filter { $0.storey == storey && $0.length > 0.05 }.map { ($0, Self.gap(p, $0)) }.filter { $0.1 < 0.05 }.min { $0.1 < $1.1 }?.0
        }
        for x in late {
            guard let w = seat((x.seen.start + x.seen.end) / 2, x.seen.storey) else { continue }
            let u = (w.end - w.start) / w.length, a = min(dotted(x.seen.start - w.start, u), dotted(x.seen.end - w.start, u))
            guard a > -0.02, a + x.hole.width < w.length + 0.02 else { continue }
            var h = x.hole
            h.wall = w.id; h.along = max(0, a); h.stage = stage
            edits.holes[x.id] = h
        }
        for f in after {
            var g = f
            g.stage = stage
            if f.wall != nil {
                guard let w = seat(f.position, f.storey) else { continue }
                g.wall = w.id; g.room = w.room; g.along = Self.along(f.position, w)
            } else {
                guard let r = rooms.first(where: { $0.storey == f.storey && Polygon.contains($0.outline, f.position) }) else { continue }
                g.room = r.id
            }
            edits.fixtures.append(g)
        }
        adjust()
    }
}

extension FloorPlan.Edits {
    /// Déplace un segment de cloison ajoutée, ou son bout libre.
    mutating func shift(_ f: FloorPlan.Face, by d: V2) {
        guard let i = works.firstIndex(where: { $0.id == f.work }), var q = works[i].partition else { return }
        for k in [f.segment, f.segment + 1] where q.points.indices.contains(k) { q.points[k] += d }
        works[i].action = .build(q)
    }
}

/// Le plan pendant les travaux : murs, ouvertures et équipements, retouche après retouche.
struct Site {
    /// Un point du contour : le côté où il se trouve, et sa place.
    struct Hit { var edge: Int, at: V2 }
    private struct Side { var path: [V2], start: Hit, end: Hit? }
    private struct Piece { var id: UUID, room: UUID, from: Double, to: Double }

    private(set) var shape: Shape, fixtures: [FloorPlan.Fixture] = [], traces = FloorPlan.Traces()
    private let edits: FloorPlan.Edits, scale: Double

    init(_ s: Shape, _ e: FloorPlan.Edits, scale: Double, covers: [UUID: FloorPlan.Cover]) {
        shape = s; edits = e; self.scale = scale
        traces.covers = covers
        shape.openings.removeAll { e.removed.contains($0.id) }
        shape.items.removeAll { e.removed.contains($0.id) }
        run()
        Self.furnish(&shape, e, scale: scale)
    }
    private mutating func run() {
        for k in 0...edits.works.count {
            place(stage: k)
            guard k < edits.works.count else { break }
            let w = edits.works[k]
            var next = self
            do {
                switch w.action {
                case .build(let p): try next.build(w.id, p)
                case .open(let wall, let back): try next.open(w.id, wall, back)
                }
                next.traces.done.insert(w.id)
                self = next
            } catch { traces.problems[w.id] = error as? FloorPlan.EditError ?? .noPlace }
        }
        for i in shape.rooms.indices { if let n = edits.names[shape.rooms[i].id] { shape.rooms[i].name = n } }
    }

    /// Une porte posée après une cloison se compte sur les murs tels qu'ils sont alors.
    private mutating func place(stage k: Int) {
        let last = edits.works.count
        for (id, h) in edits.holes.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where min(h.stage ?? 0, last) == k {
            guard let w = shape.walls.first(where: { $0.id == h.wall }), w.length > 0 else { continue }
            let u = (w.end - w.start) / w.length, a = w.start + u * h.along
            let o = FloorPlan.Opening(id: id, room: w.room, kind: h.kind, start: a, end: a + u * h.width, base: w.base + h.sill, height: h.height, storey: w.storey, wall: w.id)
            if let i = shape.openings.firstIndex(where: { $0.id == id }) { shape.openings[i] = o } else { shape.openings.append(o) }
        }
        for var f in edits.fixtures where min(f.stage ?? 0, last) == k {
            if let id = f.wall {
                guard let w = shape.walls.first(where: { $0.id == id }), w.length > 0 else { continue }
                f.position = w.start + (w.end - w.start) / w.length * min(max(0, f.along), w.length); f.storey = w.storey
            } else {
                guard let r = shape.rooms.first(where: { $0.id == f.room }) else { continue }
                f.position = f.spot * scale; f.storey = r.storey
            }
            fixtures.append(f)
        }
    }

    // MARK: Monter

    private mutating func build(_ id: UUID, _ q: FloorPlan.Partition) throws {
        guard let r = shape.rooms.firstIndex(where: { $0.id == q.room }), q.thickness >= 0.01, q.thickness <= 0.6 else { throw FloorPlan.EditError.noPlace }
        let room = shape.rooms[r], o = Self.forward(room.outline), axis = q.points.map { $0 * scale }
        guard axis.count > 1, o.count > 2, !Self.isTangled(axis) else { throw FloorPlan.EditError.noPlace }
        let left = try Self.side(axis, q.thickness / 2, o, q.isWhole), right = try Self.side(axis, -q.thickness / 2, o, q.isWhole)

        // Le contour parcouru dans son sens laisse la pièce à gauche.
        var outlines: [[V2]] = []
        if let a = left.end, let b = right.end {
            let one = Self.around(o, a, left.start), two = Self.around(o, right.start, b)
            outlines = [left.path + Array(one.dropFirst().dropLast()), two + Array(right.path.reversed().dropFirst().dropLast())]
        } else {
            outlines = [Self.around(o, right.start, left.start) + Array(left.path.dropFirst()) + Array(right.path.dropFirst().reversed())]
        }
        outlines = outlines.map { Self.clean($0) }
        // Le bout de contour caché par chaque pied de la cloison. Dans un coin, il passe d'un mur à l'autre.
        var hidden = [Self.around(o, left.start, right.start)]
        if let a = left.end, let b = right.end { hidden.append(Self.around(o, b, a)) }
        func length(_ p: [V2]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + norm($1.1 - $1.0) } }
        guard hidden.reduce(0, { $0 + length($1) }) < room.perimeter / 2, outlines.allSatisfy(Self.isSimple) else { throw FloorPlan.EditError.noPlace }
        guard outlines.allSatisfy({ Polygon.signedArea($0) >= 0.3 }) else { throw FloorPlan.EditError.tooSmall }
        let fresh = Self.derived(id, 0), ids = outlines.count == 1 ? [room.id] : q.keepsLeft ? [room.id, fresh] : [fresh, room.id]
        func part(_ p: V2) -> UUID { ids[outlines.firstIndex { Polygon.contains($0, p) } ?? outlines.indices.min { Self.far(outlines[$0], p) < Self.far(outlines[$1], p) } ?? 0] }

        // Murs d'origine : coupés là où la cloison les touche.
        var walls: [FloorPlan.Wall] = [], pieces: [UUID: [Piece]] = [:], cut: Set<UUID> = [], serial = 300
        for w in shape.walls {
            guard w.room == room.id, w.length > 0 else { walls.append(w); continue }
            let u = (w.end - w.start) / w.length, cuts = w.isCurved ? [] : hidden.flatMap { p in zip(p, p.dropFirst()).compactMap { Self.shadow($0, $1, on: w) } }
            let rest = Self.rest(w.length, cuts), longest = rest.max { $0.1 - $0.0 < $1.1 - $1.0 }
            if !cuts.isEmpty { cut.insert(w.id) }
            pieces[w.id] = []
            for s in rest {
                var x = w
                if !cuts.isEmpty { x.start = w.start + u * s.0; x.end = w.start + u * s.1 }
                if s.0 != longest?.0 { x.id = Self.derived(id, serial); serial += 1; traces.roots[x.id] = traces.roots[w.id] ?? w.id }
                let m = (x.start + x.end) / 2
                x.room = ids[outlines.indices.min { Self.far(outlines[$0], m) < Self.far(outlines[$1], m) } ?? 0]
                if !cuts.isEmpty { traces.remade.insert(x.id) }
                pieces[w.id]?.append(Piece(id: x.id, room: x.room, from: s.0, to: s.1))
                walls.append(x)
            }
        }
        func face(_ n: Int, _ segment: Int, _ a: V2, _ b: V2, _ owner: UUID) {
            let w = FloorPlan.Wall(id: Self.derived(id, n), room: owner, start: a, end: b, base: room.base, height: room.height, storey: room.storey, isSure: true, isCurved: false)
            guard w.length > 1e-3 else { return }
            walls.append(w); traces.faces[w.id] = FloorPlan.Face(work: id, segment: segment); traces.remade.insert(w.id)
        }
        for k in 0..<(axis.count - 1) {
            face(1 + 2 * k, k, left.path[k], left.path[k + 1], ids[0]); face(2 + 2 * k, k, right.path[k], right.path[k + 1], ids[ids.count - 1])
            traces.fills.append(FloorPlan.Fill(storey: room.storey, outline: [left.path[k], left.path[k + 1], right.path[k + 1], right.path[k]]))
        }
        if !q.isWhole { face(200, axis.count - 1, left.path[axis.count - 1], right.path[axis.count - 1], ids[0]) }

        for i in shape.openings.indices where shape.openings[i].room == room.id {
            let x = shape.openings[i]
            guard let w = shape.walls.first(where: { $0.id == x.wall }), let list = pieces[w.id], w.length > 0 else { shape.openings[i].room = part((x.start + x.end) / 2); continue }
            let u = (w.end - w.start) / w.length, a = dotted(x.start - w.start, u), b = dotted(x.end - w.start, u), low = min(max(0, min(a, b)), w.length), high = min(max(0, max(a, b)), w.length)
            guard let p = cut.contains(w.id) ? list.first(where: { low >= $0.from - 0.01 && high <= $0.to + 0.01 }) : list.first else { throw FloorPlan.EditError.hidesOpening }
            shape.openings[i].wall = p.id; shape.openings[i].room = p.room
        }
        for i in shape.items.indices where shape.items[i].room == room.id { shape.items[i].room = part(shape.items[i].center) }
        for i in fixtures.indices where fixtures[i].room == room.id {
            guard let own = fixtures[i].wall else { fixtures[i].room = part(fixtures[i].position); continue }
            // Sous la cloison : l'équipement se range juste à côté.
            let k = fixtures[i].along
            func gap(_ p: Piece) -> Double { max(p.from - k, k - p.to, 0) }
            guard let p = pieces[own]?.min(by: { gap($0) < gap($1) }), let w = walls.first(where: { $0.id == p.id }), w.length > 0 else { continue }
            fixtures[i].wall = p.id; fixtures[i].room = p.room
            fixtures[i].along = min(max(k, p.from), p.to) - p.from
            fixtures[i].position = w.start + (w.end - w.start) / w.length * fixtures[i].along
        }

        let isTurned = Polygon.signedArea(room.outline) < 0
        for (k, outline) in outlines.enumerated() {
            let ring = isTurned ? Array(outline.reversed()) : outline
            traces.remade.insert(ids[k])
            if ids[k] == room.id { shape.rooms[r].outline = ring; continue }
            var x = room
            x.id = ids[k]; x.outline = ring
            let taken = Set(shape.rooms.map(\.name))
            x.name = (2...).lazy.map { "\(room.name) \($0)" }.first { !taken.contains($0) } ?? room.name
            shape.rooms.insert(x, at: r + 1)
            traces.covers[x.id] = traces.covers[room.id]
        }
        shape.walls = walls
    }

    /// Un côté de la cloison, prolongé jusqu'au mur.
    private static func side(_ axis: [V2], _ d: Double, _ o: [V2], _ isWhole: Bool) throws -> Side {
        var p = offset(axis, d)
        let n = p.count, from = n > 2 ? p[1] : (p[0] + p[1]) / 2, last = n > 2 ? p[n - 2] : from
        // Tout ce qui n'est pas un bout tient dans la pièce.
        var inside = Array(p.dropFirst().dropLast())
        inside += [from, last]
        if !isWhole { inside.append(p[n - 1]) }
        guard inside.allSatisfy({ Polygon.contains(o, $0) }) else { throw FloorPlan.EditError.leavesRoom }
        for k in 1..<max(1, isWhole ? n - 2 : n - 1) where norm(p[k + 1] - p[k]) > 1e-6 {
            if let h = cast(o, from: p[k], along: (p[k + 1] - p[k]) / norm(p[k + 1] - p[k])), h.far < norm(p[k + 1] - p[k]) { throw FloorPlan.EditError.leavesRoom }
        }
        if !isWhole, n == 2, let h = cast(o, from: from, along: (p[1] - from) / max(1e-9, norm(p[1] - from))), h.far < norm(p[1] - from) { throw FloorPlan.EditError.leavesRoom }
        let end = isWhole ? cast(o, from: last, along: (p[n - 1] - last) / max(1e-9, norm(p[n - 1] - last))) : nil
        guard let start = cast(o, from: from, along: (p[0] - from) / max(1e-9, norm(p[0] - from))), !isWhole || end != nil else { throw FloorPlan.EditError.leavesRoom }
        p[0] = start.hit.at
        if let end { p[n - 1] = end.hit.at }
        return Side(path: p, start: start.hit, end: end?.hit)
    }

    // MARK: Enlever

    private mutating func open(_ id: UUID, _ one: UUID, _ two: UUID) throws {
        guard let w = shape.walls.first(where: { $0.id == one }), let v = shape.walls.first(where: { $0.id == two }), w.room != v.room, w.storey == v.storey, !w.isCurved, !v.isCurved, w.length > 0, v.length > 0,
              traces.faces[one] == nil, traces.faces[two] == nil, let r = shape.rooms.firstIndex(where: { $0.id == w.room }), let s = shape.rooms.firstIndex(where: { $0.id == v.room }) else { throw FloorPlan.EditError.noPlace }
        let u = (w.end - w.start) / w.length, t = (v.end - v.start) / v.length, p = dotted(v.start - w.start, u), q = dotted(v.end - w.start, u), from = max(0, min(p, q)), to = min(w.length, max(p, q))
        let host = shape.rooms[r], guest = shape.rooms[s], first = Self.forward(host.outline), second = Self.forward(guest.outline)
        var a = w.start + u * from, b = w.start + u * to
        guard to - from > 0.3, let middle = Self.locate(first, (a + b) / 2, within: 0.06) else { throw FloorPlan.EditError.noPlace }
        // `a` est rencontré avant `b` en suivant le contour.
        if dotted(first[(middle.edge + 1) % first.count] - first[middle.edge], u) < 0 { swap(&a, &b) }
        let c = v.start + t * dotted(a - v.start, t), d = v.start + t * dotted(b - v.start, t)
        guard let ha = Self.locate(first, a, within: 0.06), let hb = Self.locate(first, b, within: 0.06), let hc = Self.locate(second, c, within: 0.06), let hd = Self.locate(second, d, within: 0.06) else { throw FloorPlan.EditError.noPlace }
        let union = Self.clean(Self.around(first, hb, ha) + Self.around(second, hc, hd))
        guard Polygon.signedArea(union) > max(host.area, guest.area) else { throw FloorPlan.EditError.noPlace }

        // Ce qui reste des deux faces de part et d'autre du passage.
        var walls: [FloorPlan.Wall] = [], heirs: [UUID: [UUID]] = [one: [], two: []], serial = 300
        for x in shape.walls {
            var y = x
            if x.room == v.room { y.room = w.room }
            guard x.id == one || x.id == two else { walls.append(y); continue }
            let e = (x.end - x.start) / x.length, i = dotted((x.id == one ? a : c) - x.start, e), j = dotted((x.id == one ? b : d) - x.start, e), rest = Self.rest(x.length, [(min(i, j), max(i, j))], least: 0.02), longest = rest.max { $0.1 - $0.0 < $1.1 - $1.0 }
            for piece in rest {
                y.start = x.start + e * piece.0; y.end = x.start + e * piece.1; y.id = x.id
                if piece.0 != longest?.0 { y.id = Self.derived(id, serial); serial += 1; traces.roots[y.id] = traces.roots[x.id] ?? x.id }
                traces.remade.insert(y.id); heirs[x.id]?.append(y.id)
                walls.append(y)
            }
        }
        // Entre les deux faces, l'épaisseur du mur enlevé. Dans le prolongement d'un autre mur, elle ne fait qu'un avec lui.
        for (n, (e, f)) in [(a, c), (b, d)].enumerated() where norm(f - e) > 0.005 {
            var j = FloorPlan.Wall(id: Self.derived(id, 1 + n), room: w.room, start: e, end: f, base: w.base, height: min(w.height, v.height), storey: w.storey, isSure: true, isCurved: false)
            let way = (f - e) / norm(f - e)
            var absorbed: [UUID] = [], longest = 0.0
            for (corner, out, isStart) in [(e, -way, true), (f, way, false)] {
                guard let k = walls.firstIndex(where: { !$0.isCurved && $0.room == w.room && traces.faces[$0.id] == nil && Self.continues($0, from: corner, along: out) }) else { continue }
                let x = walls.remove(at: k), far = norm(x.start - corner) < norm(x.end - corner) ? x.end : x.start
                if isStart { j.start = far } else { j.end = far }
                j.height = absorbed.isEmpty ? x.height : max(j.height, x.height); j.isSure = j.isSure && x.isSure
                absorbed.append(x.id)
                if x.length > longest { longest = x.length; j.id = x.id }
            }
            for x in absorbed { heirs[x] = [j.id] }
            traces.remade.insert(j.id)
            walls.append(j)
        }

        func seat(_ p: V2, _ own: UUID) -> FloorPlan.Wall? {
            guard let ids = heirs[own] else { return walls.first { $0.id == own } }
            return walls.filter { ids.contains($0.id) && $0.length > 0 }.map { ($0, Self.away(p, $0)) }.filter { $0.1 < 0.1 }.min { $0.1 < $1.1 }?.0
        }
        /// Vrai pour ce qui se trouvait sur la partie enlevée.
        func isGone(_ p: V2, _ own: UUID?) -> Bool {
            guard own == one || own == two else { return false }
            let k = dotted(p - w.start, u)
            return k > from && k < to
        }
        shape.openings.removeAll { isGone(($0.start + $0.end) / 2, $0.wall) }
        fixtures.removeAll { isGone($0.position, $0.wall) }
        for i in shape.openings.indices where [host.id, guest.id].contains(shape.openings[i].room) {
            shape.openings[i].room = host.id
            if let own = shape.openings[i].wall { shape.openings[i].wall = seat((shape.openings[i].start + shape.openings[i].end) / 2, own)?.id }
        }
        for i in fixtures.indices where [host.id, guest.id].contains(fixtures[i].room) {
            fixtures[i].room = host.id
            guard let own = fixtures[i].wall, let x = seat(fixtures[i].position, own), x.length > 0 else { continue }
            fixtures[i].wall = x.id
            fixtures[i].along = min(x.length, max(0, dotted(fixtures[i].position - x.start, (x.end - x.start) / x.length)))
        }
        for i in shape.items.indices where shape.items[i].room == guest.id { shape.items[i].room = host.id }

        if traces.covers[host.id] != nil || traces.covers[guest.id] != nil {
            traces.covers[host.id] = Ceiling.joined([(host, traces.covers[host.id]), (guest, traces.covers[guest.id])], outline: union).map { FloorPlan.Cover(ceiling: $0, scale: 1) }
        }
        traces.covers[guest.id] = nil
        shape.rooms[r].outline = Polygon.signedArea(host.outline) < 0 ? Array(union.reversed()) : union
        shape.rooms[r].height = (host.height * host.area + guest.height * guest.area) / (host.area + guest.area)
        shape.rooms[r].isComplete = host.isComplete && guest.isComplete
        shape.rooms.remove(at: s)
        shape.walls = walls
        traces.remade.insert(host.id)
    }
    /// Vrai si ce mur part du coin, dans cette direction.
    private static func continues(_ w: FloorPlan.Wall, from corner: V2, along way: V2) -> Bool {
        guard w.length > 0 else { return false }
        let isStart = norm(w.start - corner) < norm(w.end - corner), near = isStart ? w.start : w.end, u = (isStart ? w.end - w.start : w.start - w.end) / w.length
        return norm(near - corner) < 0.02 && dotted(u, way) > 0.9995
    }

    // MARK: Géométrie

    /// Toujours le même identifiant pour le même morceau : il n'a pas besoin d'être gardé.
    static func derived(_ id: UUID, _ n: Int) -> UUID {
        var b = id.uuid
        // Pas les derniers octets : l'export IFC s'en sert déjà pour ses propres identifiants.
        b.11 ^= UInt8(truncatingIfNeeded: n + 1); b.10 ^= UInt8(truncatingIfNeeded: (n + 1) >> 8)
        return UUID(uuid: b)
    }
    /// Contour parcouru dans le sens où la pièce est à gauche.
    static func forward(_ p: [V2]) -> [V2] { Polygon.signedArea(p) < 0 ? Array(p.reversed()) : p }

    /// Le point du contour le plus proche.
    static func locate(_ o: [V2], _ p: V2, within reach: Double) -> Hit? {
        var best: (hit: Hit, far: Double)?
        for i in o.indices {
            let a = o[i], e = o[(i + 1) % o.count] - a, l = dotted(e, e), at = a + e * (l > 0 ? min(1, max(0, dotted(p - a, e) / l)) : 0), d = norm(p - at)
            if d < best?.far ?? .infinity { best = (Hit(edge: i, at: at), d) }
        }
        return best.flatMap { $0.far <= reach ? $0.hit : nil }
    }
    private static func far(_ o: [V2], _ p: V2) -> Double { locate(o, p, within: .infinity).map { norm($0.at - p) } ?? .infinity }
    private static func away(_ p: V2, _ w: FloorPlan.Wall) -> Double {
        let u = (w.end - w.start) / w.length
        return norm(p - w.start - u * min(w.length, max(0, dotted(p - w.start, u))))
    }
    /// Premier mur rencontré en allant tout droit.
    private static func cast(_ o: [V2], from p: V2, along d: V2) -> (hit: Hit, far: Double)? {
        var best: (hit: Hit, far: Double)?
        for i in o.indices {
            let a = o[i], e = o[(i + 1) % o.count] - a, k = cross(d, e)
            guard abs(k) > 1e-9 else { continue }
            let s = cross(a - p, e) / k, t = cross(a - p, d) / k
            if s > 1e-6, t > -1e-6, t < 1 + 1e-6, s < best?.far ?? .infinity { best = (Hit(edge: i, at: p + d * s), s) }
        }
        return best
    }
    /// Le contour d'un point à l'autre, dans son sens, bouts compris.
    private static func around(_ o: [V2], _ a: Hit, _ b: Hit) -> [V2] {
        var out = [a.at], i = a.edge
        let n = o.count, isAhead = a.edge == b.edge && dotted(b.at - a.at, o[(i + 1) % n] - o[i]) >= 0
        if !isAhead { repeat { i = (i + 1) % n; out.append(o[i]) } while i != b.edge }
        return out + [b.at]
    }
    /// Sans les points répétés, ni ceux posés au milieu d'un côté droit.
    static func clean(_ p: [V2]) -> [V2] {
        var out = p, i = 0
        while out.count > 3, i < out.count {
            let n = out.count, a = out[(i + n - 1) % n], b = out[i], c = out[(i + 1) % n], l = norm(c - a)
            let isStraight = l > 1e-3 && abs(cross(c - a, b - a)) / l < 1e-3 && dotted(b - a, c - b) >= 0
            if norm(b - a) < 1e-3 || isStraight { out.remove(at: i); i = max(0, i - 1) } else { i += 1 }
        }
        return out
    }
    /// Ligne parallèle, à cette distance sur la gauche.
    private static func offset(_ p: [V2], _ d: Double) -> [V2] {
        let normals = zip(p, p.dropFirst()).map { a, b -> V2 in let u = (b - a) / max(1e-9, norm(b - a)); return V2(-u.y, u.x) }
        return p.indices.map { i in
            guard i > 0, i < p.count - 1 else { return p[i] + normals[min(i, normals.count - 1)] * d }
            let a = normals[i - 1], b = normals[i]
            return p[i] + (a + b) * (d / max(0.2, 1 + dotted(a, b)))
        }
    }
    /// Segments trop courts, demi-tour, ou ligne qui se recoupe.
    private static func isTangled(_ p: [V2]) -> Bool {
        for i in 0..<(p.count - 1) {
            let a = p[i], b = p[i + 1], l = norm(b - a)
            guard l > 0.05 else { return true }
            if i + 2 < p.count, dotted((b - a) / l, p[i + 2] - b) < -0.9 * norm(p[i + 2] - b) { return true }
            for j in stride(from: i + 2, to: p.count - 1, by: 1) {
                let c = p[j], d = p[j + 1]
                if cross(b - a, c - a) * cross(b - a, d - a) < 0, cross(d - c, a - c) * cross(d - c, b - c) < 0 { return true }
            }
        }
        return false
    }
    /// Chaque segment à moins de 8° de l'équerre s'y met, par rapport au mur de départ.
    static func squared(_ p: [V2], to side: V2) -> [V2] {
        guard norm(side) > 1e-6 else { return p }
        var out = p
        let e = side / norm(side), ways = [e, V2(-e.y, e.x), -e, V2(e.y, -e.x)], least = cos(8 * Double.pi / 180)
        for i in 1..<p.count {
            let d = p[i] - out[i - 1], l = norm(d)
            if l > 0, let w = ways.first(where: { dotted($0, d) / l > least }) { out[i] = out[i - 1] + w * dotted(w, d) }
        }
        return out
    }
    /// Vrai si aucun côté n'en croise un autre.
    private static func isSimple(_ p: [V2]) -> Bool {
        let n = p.count
        guard n > 2 else { return false }
        for i in 0..<n {
            let a = p[i], b = p[(i + 1) % n]
            for j in stride(from: i + 2, to: i == 0 ? n - 1 : n, by: 1) {
                let c = p[j], d = p[(j + 1) % n]
                if cross(b - a, c - a) * cross(b - a, d - a) < 0, cross(d - c, a - c) * cross(d - c, b - c) < 0 { return false }
            }
        }
        return true
    }
    /// Partie du mur que cache ce bout de contour.
    private static func shadow(_ a: V2, _ b: V2, on w: FloorPlan.Wall) -> (Double, Double)? {
        let u = (w.end - w.start) / w.length, d = b - a, l = norm(d)
        guard l > 1e-3, abs(dotted(d, u)) > 0.95 * l, max(abs(cross(u, a - w.start)), abs(cross(u, b - w.start))) < 0.03 else { return nil }
        let x = dotted(a - w.start, u), y = dotted(b - w.start, u), low = max(0, min(x, y)), high = min(w.length, max(x, y))
        return high - low > 1e-3 ? (low, high) : nil
    }
    /// Ce qui reste d'une longueur, une fois ces parties enlevées.
    private static func rest(_ length: Double, _ cuts: [(Double, Double)], least: Double = 0.01) -> [(Double, Double)] {
        var out: [(Double, Double)] = [], x = 0.0
        for c in cuts.sorted(by: { $0.0 < $1.0 }) { if c.0 - x > least { out.append((x, c.0)) }; x = max(x, c.1) }
        if length - x > least || (cuts.isEmpty && length > 0) { out.append((x, length)) }
        return out
    }
}

extension Ceiling {
    /// Deux pièces réunies : chaque carreau garde la hauteur relevée dans la sienne.
    static func joined(_ parts: [(room: FloorPlan.Room, cover: FloorPlan.Cover?)], outline: [V2]) -> Ceiling? {
        guard let f = outline.first, let ground = parts.first?.room.base else { return nil }
        let low = outline.reduce(f, pointwiseMin), size = outline.reduce(f, pointwiseMax) - low, columns = Int((size.x / cell).rounded(.up)), rows = Int((size.y / cell).rounded(.up))
        guard columns > 0, rows > 0, columns < 1000, rows < 1000 else { return nil }
        let values = (0..<(columns * rows)).map { k -> Int16 in
            let p = low + V2(Double(k % columns) + 0.5, Double(k / columns) + 0.5) * cell
            for (room, cover) in parts where Polygon.contains(room.outline, p) {
                guard let cover else { return Int16(max(400, min(32_000, ((room.height + room.base - ground) * 1000).rounded()))) }
                let g = (p - cover.ceiling.origin) / cell, c = Int(g.x.rounded(.down)), r = Int(g.y.rounded(.down))
                guard c >= 0, r >= 0, c < cover.ceiling.columns, r < cover.ceiling.rows, let h = cover.ceiling[c, r] else { return unseen }
                return Int16(max(400, min(32_000, ((h * cover.scale + room.base - ground) * 1000).rounded())))
            }
            return unseen
        }
        return Ceiling(columns: columns, rows: rows, origin: low, values: values)
    }
}
