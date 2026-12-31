import Dispatch
import Foundation

/// Meuble ou carton à faire entrer, en mètres : largeur et profondeur au sol une fois posé, et hauteur.
public struct Load: Sendable, Equatable, Hashable {
    public var width: Double, depth: Double, height: Double
    /// Un réfrigérateur ne se couche pas.
    public var staysUpright: Bool
    public init(width: Double, depth: Double, height: Double, staysUpright: Bool = false) { self.width = width; self.depth = depth; self.height = height; self.staysUpright = staysUpright }
    public var isValid: Bool { [width, depth, height].allSatisfy { 0.05...4 ~= $0 } }
}

/// Ce meuble passe-t-il, et tient-il dans la pièce ?
public struct Fit: Sendable, Equatable {
    public enum Verdict: Sendable { case passes, tight, blocked }
    /// Face vers le haut pendant le transport : la hauteur, la profondeur ou la largeur du meuble.
    public enum Carry: Sendable, CaseIterable { case upright, back, end }
    public enum Obstacle: Sendable, Equatable {
        /// Aucune place dans la pièce, même vide.
        case room
        /// Les meubles déjà là prennent la place, ou barrent le chemin.
        case roomIsFull, way
        /// La porte ouverte prend les derniers centimètres : il faut la dégonder.
        case leaf(UUID?)
        /// Trop haut une fois redressé.
        case standing
        /// Trop haut pour cette porte ou trop long pour ce virage.
        case passage(UUID?)
    }
    /// Place du meuble vu du dessus : son centre, et l'angle de sa longueur.
    public struct Step: Sendable, Equatable { public var center: V2, angle: Double }

    public var verdict: Verdict
    public var carry: Carry
    /// Ce qu'on voit du dessus pendant le transport.
    public var footprint: V2
    /// Hauteur pendant le transport.
    public var tall: Double
    /// Largeur qui reste au plus étroit, au moins. Vide si rien n'est sûr.
    public var spare: Double?
    public var path: [Step] = []
    /// Où le poser, contre un mur.
    public var spot: Step?
    public var obstacle: Obstacle?

    public var title: String { switch verdict { case .passes: "Il passe"; case .tight: "C'est juste"; case .blocked: "Il ne passe pas" } }
    /// Comment le porter.
    public var posture: String {
        if carry == .upright { return "dans son sens normal" }
        return tall >= footprint.x ? "dressé sur un bout" : tall <= footprint.y ? "couché à plat" : "couché sur le côté"
    }
    /// Ce qu'il faut savoir ou changer, en une ou deux phrases.
    public func advice(in plan: FloorPlan) -> String {
        func door(_ id: UUID?) -> String {
            guard let o = plan.openings.first(where: { $0.id == id }) else { return "la porte" }
            let g = plan.gate(o), names = [g?.room, g?.other].compactMap { i in plan.rooms.first { $0.id == i }?.name }
            return "\(o.kind == .door ? "la porte" : "le passage") de \(Units.metres(norm((g?.b ?? o.end) - (g?.a ?? o.start))))" + (names.count == 2 ? " entre \(names[0]) et \(names[1])" : names.first.map { " (\($0))" } ?? "")
        }
        func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
        switch verdict {
        case .passes:
            if path.isEmpty { return "Il tient dans la pièce, à l'endroit dessiné en vert." }
            return "Portez-le \(posture). Il reste au moins \(Int(((spare ?? 0.05) * 100).rounded())) cm au plus étroit."
        case .tight:
            if case .leaf(let id) = obstacle { return "En dégondant \(door(id)), il passe. Sinon, mesurez le passage au mètre ruban : le scan ne peut pas trancher à ce point." }
            return "Portez-le \(posture), et mesurez le passage au mètre ruban avant : le scan ne peut pas trancher à ce point."
        case .blocked:
            switch obstacle {
            case .room: return "Même vide, la pièce n'a pas de mur libre assez long, ou son plafond est trop bas."
            case .roomIsFull: return "Les meubles déjà là prennent la place. Vide, la pièce suffirait."
            case .way: return "Des meubles barrent le chemin. Une fois poussés, il passe."
            case .leaf(let id): return "Mais en dégondant \(door(id)), il passe."
            case .standing: return "Il entrerait couché, mais il est trop haut pour être redressé sous le plafond."
            case .passage(let id): return id == nil ? "Aucun chemin relevé ne mène à cette pièce." : capital(door(id)) + " l'arrête."
            case nil: return ""
            }
        }
    }

    /// Coins d'un rectangle posé.
    public static func corners(_ s: Step, _ size: V2) -> [V2] {
        let u = V2(cos(s.angle), sin(s.angle)) * size.x / 2, v = V2(-sin(s.angle), cos(s.angle)) * size.y / 2
        return [s.center - u - v, s.center + u - v, s.center + u + v, s.center - u + v]
    }
}

extension FloorPlan {
    /// D'où part le meuble : dehors, devant une porte, ou une pièce.
    public enum Origin: Hashable, Sendable { case door(UUID), room(UUID) }

    /// Portes sans pièce relevée derrière : l'entrée, ou une pièce oubliée.
    public func entrances(storey: Int) -> [Opening] {
        openings.filter { $0.storey == storey && $0.kind != .window && $0.height > 1.6 && gate($0)?.isOutside == true }
    }

    /// Passage libre dans l'épaisseur du mur.
    struct Gate { var id: UUID, isDoor: Bool, height: Double, room: UUID, other: UUID?, a: V2, b: V2, out: V2, depth: Double; var isOutside: Bool { other == nil } }

    func gate(_ o: Opening) -> Gate? {
        guard o.width > 0.2, let r = rooms.first(where: { $0.id == o.room }) else { return nil }
        let u = (o.end - o.start) / o.width, m = (o.start + o.end) / 2
        var n = V2(-u.y, u.x)
        if Polygon.contains(r.outline, m + n * 0.1) { n = -n }
        let next = stride(from: 0.02, through: 0.6, by: 0.02).lazy.compactMap { t -> (Double, UUID)? in
            rooms.first { $0.id != r.id && $0.storey == r.storey && Polygon.contains($0.outline, m + n * t) }.map { (t, $0.id) }
        }.first
        var g = Gate(id: o.id, isDoor: o.kind == .door, height: o.base + o.height - r.base, room: r.id, other: next?.1, a: o.start, b: o.end, out: n, depth: next?.0 ?? 0.2)
        // La même porte relevée des deux côtés : on garde ce qui est libre des deux.
        if let next, let twin = openings.first(where: { p in p.room == next.1 && p.kind != .window && p.width > 0.2 && abs(cross(u, (p.end - p.start) / p.width)) < 0.2 && abs(dotted((p.start + p.end) / 2 - m, n) - next.0) < 0.3 && abs(dotted((p.start + p.end) / 2 - m, u)) < (p.width + o.width) / 4 }) {
            let x = [dotted(twin.start - o.start, u), dotted(twin.end - o.start, u)].sorted(), low = max(0, x[0]), high = min(o.width, x[1])
            g.a = o.start + u * low; g.b = o.start + u * high
            g.height = min(g.height, twin.base + twin.height - r.base); g.isDoor = g.isDoor || twin.kind == .door
        }
        return g
    }

    /// Cherche une place dans la pièce, puis un chemin. Le meuble glisse et tourne à plat, sans se pencher.
    /// Ce que le scan ignore, il le dit : deux centimètres et demi de chaque côté doivent rester pour que ce soit sûr.
    public func fit(_ l: Load, from origin: Origin, to room: UUID, cell: Double = 0.02) -> Fit? {
        guard l.isValid, let target = rooms.first(where: { $0.id == room }) else { return nil }
        let field = Field(self, storey: target.storey, reach: max(l.width, l.depth, l.height), cell: cell)
        let carries = l.staysUpright ? [Fit.Carry.upright] : Fit.Carry.allCases
        func shape(_ c: Fit.Carry) -> (V2, Double) {
            switch c { case .upright: (V2(max(l.width, l.depth), min(l.width, l.depth)), l.height); case .back: (V2(max(l.width, l.height), min(l.width, l.height)), l.depth); case .end: (V2(max(l.depth, l.height), min(l.depth, l.height)), l.width) }
        }
        let start = shape(.upright)
        func fail(_ o: Fit.Obstacle, _ spot: Fit.Step? = nil) -> Fit { Fit(verdict: .blocked, carry: .upright, footprint: start.0, tall: start.1, spot: spot, obstacle: o) }

        guard let spot = field.spot(l, in: target, empty: false) else { return fail(field.spot(l, in: target, empty: true) == nil ? .room : .roomIsFull) }
        if origin == .room(room) { return Fit(verdict: .passes, carry: .upright, footprint: start.0, tall: start.1, spot: spot) }
        // Le basculer d'une face sur l'autre demande sa diagonale sous le plafond, d'un coup ou en passant par la troisième face.
        var top = ceilingTop(of: target)
        if case .room(let id) = origin, let r = rooms.first(where: { $0.id == id }) { top = min(top, ceilingTop(of: r)) }
        func diagonal(_ a: Double, _ b: Double) -> Double { (a * a + b * b).squareRoot() }
        func stands(_ c: Fit.Carry) -> Bool {
            let need: Double = switch c {
            case .upright: 0
            case .back: min(diagonal(l.depth, l.height), max(diagonal(l.depth, l.width), diagonal(l.width, l.height)))
            case .end: min(diagonal(l.width, l.height), max(diagonal(l.width, l.depth), diagonal(l.depth, l.height)))
            }
            return need < top - 0.02
        }
        func way(_ slack: Double, _ c: Fit.Carry, empty: Bool = false, leaf: Bool = true) -> Field.Way {
            let (size, tall) = shape(c)
            return field.way(size + slack, tall + slack / 2, from: origin, to: room, empty: empty, leaf: leaf)
        }
        func found(_ v: Fit.Verdict, _ c: Fit.Carry, _ w: Field.Way) -> Fit { Fit(verdict: v, carry: c, footprint: shape(c).0, tall: shape(c).1, path: w.steps, spot: spot) }
        let able = carries.filter(stands)
        for c in able {
            let w = way(0.05, c)
            guard w.isOpen else { continue }
            var f = found(.passes, c, w)
            f.spare = [0.2, 0.15, 0.1, 0.07].first { way($0, c).isOpen } ?? 0.05
            return f
        }
        for c in able {
            let w = way(-0.03, c)
            guard w.isOpen else { continue }
            var f = found(.tight, c, w)
            if way(0.05, c, leaf: false).isOpen { f.obstacle = .leaf(way(0.05, c).gate) }
            return f
        }
        // Rien ne passe : ce qu'il faudrait changer.
        if able.contains(where: { way(0.05, $0, leaf: false).isOpen }) { return fail(.leaf(way(0.05, able[0]).gate), spot) }
        if able.contains(where: { way(0.05, $0, empty: true).isOpen }) { return fail(.way, spot) }
        if carries.contains(where: { !stands($0) && way(0.05, $0).isOpen }) { return fail(.standing, spot) }
        // La porte qui arrête celui qui va le plus loin.
        return fail(.passage(way(-0.03, able[0]).gate), spot)
    }

    /// Plus grande hauteur sous plafond d'une pièce.
    private func ceilingTop(of r: Room) -> Double { max(r.height, headroom(of: r.id)?.highest ?? 0) }

    /// Hauteur sous plafond en tout point d'une pièce.
    func headroomReader(of r: Room) -> ((V2) -> Double)? {
        guard headroom(of: r.id) != nil, let c = ceilings[r.id], let old = surveyed(r.id), old > 0 else { return nil }
        return c.reader(scale: r.height / old)
    }
}

/// Meubles qu'on peut pousser. Les chaises ne comptent jamais.
extension FloorPlan.Item.Kind {
    var isMovable: Bool { switch self { case .table, .sofa, .bed, .storage, .television, .other, .chair: true; default: false } }
}

/// Un étage vu du dessus, en petits carreaux : libre ou pris.
struct Field {
    struct Way { var isOpen = false, steps: [Fit.Step] = [], gate: UUID? }
    static let turns = 36

    let plan: FloorPlan, storey: Int, cell: Double, origin: V2, columns: Int, rows: Int
    let gates: [FloorPlan.Gate]
    private let rooms: [FloorPlan.Room], reach: Double

    init(_ plan: FloorPlan, storey: Int, reach: Double, cell: Double) {
        self.plan = plan; self.storey = storey; self.reach = reach
        let b = plan.bounds(storey: storey), pad = reach + 0.8, size = b.max - b.min + 2 * pad
        // 600 000 carreaux au plus : un grand étage se regarde d'un peu plus loin.
        self.cell = max(cell, (size.x * size.y / 600_000).squareRoot())
        origin = b.min - pad
        columns = Int(size.x / self.cell) + 1; rows = Int(size.y / self.cell) + 1
        rooms = plan.rooms.filter { $0.storey == storey }
        gates = plan.openings.filter { $0.storey == storey && $0.kind != .window }.compactMap { plan.gate($0) }
    }
    private func at(_ c: Int, _ r: Int) -> V2 { origin + V2(Double(c) + 0.5, Double(r) + 0.5) * cell }

    /// Remplit un polygone, ligne par ligne.
    private func paint(_ m: inout [UInt8], _ p: [V2], _ value: UInt8, where keep: ((V2) -> Bool)? = nil) {
        guard let low = p.map(\.y).min(), let high = p.map(\.y).max() else { return }
        for r in max(0, Int((low - origin.y) / cell))...max(0, min(rows - 1, Int((high - origin.y) / cell))) {
            let y = origin.y + (Double(r) + 0.5) * cell
            var x: [Double] = []
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count]
                if (a.y > y) != (b.y > y) { x.append((b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) }
            }
            x.sort()
            for i in stride(from: 0, to: x.count - 1, by: 2) {
                let c0 = max(0, Int(((x[i] - origin.x) / cell - 0.5).rounded(.up))), c1 = min(columns - 1, Int(((x[i + 1] - origin.x) / cell - 0.5).rounded(.down)))
                guard c0 <= c1 else { continue }
                for c in c0...c1 where keep?(at(c, r)) ?? true { m[r * columns + c] = value }
            }
        }
    }

    /// 1 : pris, pour un objet de cette hauteur.
    private func taken(_ tall: Double, empty: Bool, leaf: Bool, length: Double, through start: UUID?) -> [UInt8] {
        var m = [UInt8](repeating: 1, count: columns * rows)
        // Dehors, devant la porte de départ : on suppose la place de tourner.
        if let g = gates.first(where: { $0.id == start }) {
            let u = (g.b - g.a) / max(norm(g.b - g.a), 1e-9), c = (g.a + g.b) / 2, w = length / 2 + 0.6
            paint(&m, [c + u * w, c - u * w, c - u * w + g.out * (length + 0.7), c + u * w + g.out * (length + 0.7)], 0)
            // Le mur de la façade a une épaisseur, et le dehors n'est pas dans une pièce.
            for r in rooms { paint(&m, Self.grown(r.outline, 0.18), 1) }
        }
        for r in rooms where r.height > tall {
            if let h = plan.headroomReader(of: r) { paint(&m, r.outline, 0) { h($0) > tall } } else { paint(&m, r.outline, 0) }
        }
        for g in gates where g.height > tall && (!g.isOutside || g.id == start) {
            let l = norm(g.b - g.a), u = (g.b - g.a) / max(l, 1e-9), t = leaf && g.isDoor ? 0.04 : 0
            guard l > t else { continue }
            paint(&m, [g.a - g.out * 0.03, g.b - u * t - g.out * 0.03, g.b - u * t + g.out * (g.depth + 0.03), g.a + g.out * (g.depth + 0.03)], 0)
        }
        for i in plan.items where i.storey == storey && i.kind != .chair && !(empty && i.kind.isMovable) {
            let floor = rooms.first { $0.id == i.room }?.base ?? i.base
            if i.base - floor < tall { paint(&m, i.corners, 1) }
        }
        return m
    }
    private static func grown(_ p: [V2], _ d: Double) -> [V2] {
        let q = Polygon.signedArea(p) < 0 ? p.reversed() : p
        return q.indices.map { i in
            let a = q[(i + q.count - 1) % q.count], b = q[i], c = q[(i + 1) % q.count], u = (b - a) / max(norm(b - a), 1e-9), v = (c - b) / max(norm(c - b), 1e-9), k = cross(u, v)
            let n = V2(u.y, -u.x), m = V2(v.y, -v.x)
            return abs(k) < 0.05 ? b + n * d : b + n * d + u * (d * (1 - dotted(n, m)) / k)
        }
    }

    /// Où le centre ne peut pas être, pour chaque angle.
    private func blocked(_ m: [UInt8], _ size: V2) -> [[UInt8]] {
        let W = columns, H = rows, cell = cell
        var sums = [Int32](repeating: 0, count: (W + 1) * H)
        for r in 0..<H { var s: Int32 = 0; for c in 0..<W { s += Int32(m[r * W + c]); sums[r * (W + 1) + c + 1] = s } }
        let table = sums
        // Chaque angle remplit sa propre case.
        nonisolated(unsafe) let out = UnsafeMutablePointer<[UInt8]>.allocate(capacity: Self.turns)
        out.initialize(repeating: [], count: Self.turns)
        defer { out.deinitialize(count: Self.turns); out.deallocate() }
        DispatchQueue.concurrentPerform(iterations: Self.turns) { a in
            let p = Fit.corners(.init(center: .zero, angle: Double(a) * .pi / Double(Self.turns)), size / cell), top = p.map(\.y).max() ?? 0, n = Int(top)
            var o = [UInt8](repeating: 1, count: W * H), spans: [(Int, Int, Int)] = []
            for j in -n...n {
                var x: [Double] = []
                for i in 0..<4 { let a = p[i], b = p[(i + 1) % 4], y = Double(j); if (a.y > y) != (b.y > y) { x.append((b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) } }
                guard x.count == 2 else { continue }
                let l = Int(min(x[0], x[1]).rounded(.up)), r = Int(max(x[0], x[1]).rounded(.down))
                if l <= r { spans.append((j, l, r)) }
            }
            let side = Int(p.map(\.x).max() ?? 0) + 1
            guard W > 2 * side, H > 2 * n else { out[a] = o; return }
            table.withUnsafeBufferPointer { s in o.withUnsafeMutableBufferPointer { o in
                for r in n..<(H - n) {
                    let row = r * W
                    for c in side..<(W - side) { o[row + c] = 0 }
                    for (j, l, e) in spans {
                        let k = (r + j) * (W + 1)
                        for c in side..<(W - side) { o[row + c] |= s[k + c + e + 1] == s[k + c + l] ? 0 : 1 }
                    }
                }
            } }
            out[a] = o
        }
        return (0..<Self.turns).map { out[$0] }
    }

    func way(_ size: V2, _ tall: Double, from start: FloorPlan.Origin, to room: UUID, empty: Bool, leaf: Bool) -> Way {
        guard size.x > 0, size.y > 0 else { return Way() }
        var door: UUID?
        if case .door(let d) = start { door = d }
        let N = columns * rows, T = Self.turns, m = taken(tall, empty: empty, leaf: leaf, length: size.x, through: door), b = blocked(m, size)
        // Numéro de la pièce sous chaque carreau.
        var under = [UInt8](repeating: 0, count: N)
        for (i, r) in rooms.enumerated() where i < 255 { paint(&under, r.outline, UInt8(i + 1)) }
        let index = Dictionary(uniqueKeysWithValues: rooms.enumerated().map { ($1.id, UInt8(min(255, $0 + 1))) })
        // Coins vus du centre, en carreaux, un peu en retrait : à chaque angle (pair), et à mi-chemin du suivant (impair).
        let turn = Double.pi / Double(T), tips = (0..<(2 * T)).flatMap { i in Fit.corners(.init(center: .zero, angle: Double(i) * turn / 2), (size - cell) / cell).map { (Int($0.x.rounded()), Int($0.y.rounded())) } }
        func corners(_ k: Int, _ half: Int, _ isGood: (Int) -> Bool) -> Bool {
            let c = k % columns, r = k / columns
            for i in 0..<4 {
                let t = tips[half * 4 + i], x = c + t.0, y = r + t.1
                guard x >= 0, y >= 0, x < columns, y < rows, isGood(y * columns + x) else { return false }
            }
            return true
        }
        func isInside(_ k: Int, _ a: Int, _ id: UInt8) -> Bool { under[k] == id && corners(k, 2 * a) { under[$0] == id } }

        var from = [Int8](repeating: -1, count: N * T), queue: [Int32] = []
        queue.reserveCapacity(N)
        switch start {
        case .door:
            guard let g = gates.first(where: { $0.id == door }) else { return Way() }
            let p = (g.a + g.b) / 2 + g.out * (size.x / 2 + g.depth + 0.15), q = (p - origin) / cell, k = Int(q.y) * columns + Int(q.x)
            guard q.x >= 0, q.y >= 0, Int(q.x) < columns, Int(q.y) < rows else { return Way() }
            for a in 0..<T where b[a][k] == 0 { from[a * N + k] = 10; queue.append(Int32(a * N + k)) }
        case .room(let id):
            guard let i = index[id] else { return Way() }
            // Un départ tous les quatre carreaux : la recherche remplit le reste.
            for r in stride(from: 0, to: rows, by: 4) { for c in stride(from: 0, to: columns, by: 4) {
                let k = r * columns + c
                guard under[k] == i else { continue }
                for a in 0..<T where b[a][k] == 0 && isInside(k, a, i) { from[a * N + k] = 10; queue.append(Int32(a * N + k)) }
            } }
        }
        let steps = [1, -1, columns, -columns, columns + 1, columns - 1, -columns + 1, -columns - 1], goal = index[room] ?? 0
        var next = 0, end: Int?, been = Set<UInt8>()
        while next < queue.count {
            let s = Int(queue[next]), a = s / N, k = s % N
            next += 1
            if under[k] == goal { if isInside(k, a, goal) { end = s; break } }
            if next % 64 == 0 { been.insert(under[k]) }
            for (i, d) in steps.enumerated() {
                let q = k + d
                guard q >= 0, q < N, from[a * N + q] < 0, b[a][q] == 0 else { continue }
                from[a * N + q] = Int8(i); queue.append(Int32(a * N + q))
            }
            for i in 0..<2 {
                let c = (a + (i == 0 ? 1 : T - 1)) % T
                guard from[c * N + k] < 0, b[c][k] == 0, corners(k, i == 0 ? 2 * a + 1 : 2 * c + 1, { m[$0] == 0 }) else { continue }
                from[c * N + k] = Int8(8 + i); queue.append(Int32(c * N + k))
            }
        }
        guard let end else {
            // La première porte entre une pièce atteinte et une autre qui ne l'est pas.
            func isReached(_ id: UUID?) -> Bool { id.flatMap { index[$0] }.map { been.contains($0) } ?? false }
            let g = gates.first { !$0.isOutside && isReached($0.room) != isReached($0.other) } ?? gates.first { $0.id == door }
            return Way(gate: g?.id)
        }
        // On remonte le chemin, puis on garde une étape tous les 10 cm ou 15°.
        var s = end, all: [(Int, Int)] = []
        while true {
            let a = s / N, k = s % N, d = Int(from[s])
            all.append((k, a))
            if d == 10 { break }
            s = d < 8 ? s - steps[d] : (a + (d == 8 ? T - 1 : 1)) % T * N + k
        }
        var out: [Fit.Step] = [], angle = Double(all.last?.1 ?? 0) * turn, last = all.last?.1 ?? 0
        for (i, (k, a)) in all.reversed().enumerated() {
            let d = (a - last + T + T / 2) % T - T / 2
            angle += Double(d) * turn; last = a
            let p = Fit.Step(center: at(k % columns, k / columns), angle: angle)
            if i == 0 || i == all.count - 1 || norm(p.center - out[out.count - 1].center) >= 0.1 || abs(angle - out[out.count - 1].angle) > 0.25 { out.append(p) }
        }
        return Way(isOpen: true, steps: out)
    }

    /// Contre un mur, sans barrer une porte, et si possible sans cacher une fenêtre.
    func spot(_ l: Load, in room: FloorPlan.Room, empty: Bool) -> Fit.Step? {
        guard room.height > l.height else { return nil }
        var m = [UInt8](repeating: 1, count: columns * rows)
        if let h = plan.headroomReader(of: room) { paint(&m, room.outline, 0) { h($0) > l.height } } else { paint(&m, room.outline, 0) }
        for i in plan.items where i.storey == storey && i.kind != .chair && !(empty && i.kind.isMovable) && i.base - room.base < l.height { paint(&m, i.corners, 1) }
        // Devant une porte, 70 cm restent libres.
        for g in gates where g.room == room.id || g.other == room.id {
            let n = g.room == room.id ? -g.out : g.out, a = g.room == room.id ? g.a : g.a + g.out * g.depth, b = g.room == room.id ? g.b : g.b + g.out * g.depth
            paint(&m, [a, b, b + n * 0.7, a + n * 0.7], 1)
        }
        let doors = gates.filter { $0.room == room.id || $0.other == room.id }.map { ($0.a + $0.b) / 2 }, windows = plan.openings.filter { $0.room == room.id && $0.kind == .window && $0.base - room.base < l.height }
        func isFree(_ s: Fit.Step) -> Bool {
            let size = V2(l.width, l.depth), u = V2(cos(s.angle), sin(s.angle)), v = V2(-u.y, u.x), nx = Int(size.x / cell) + 1, ny = Int(size.y / cell) + 1
            for i in 0...nx { for j in 0...ny {
                let p = (s.center + u * size.x * (Double(i) / Double(nx) - 0.5) + v * size.y * (Double(j) / Double(ny) - 0.5) - origin) / cell
                guard p.x >= 0, p.y >= 0, Int(p.x) < columns, Int(p.y) < rows, m[Int(p.y) * columns + Int(p.x)] == 0 else { return false }
            } }
            return true
        }
        var best: (score: Double, step: Fit.Step)?
        for w in plan.walls(of: room.id) where w.length >= l.width {
            let u = (w.end - w.start) / w.length
            var n = V2(-u.y, u.x)
            if !Polygon.contains(room.outline, (w.start + w.end) / 2 + n * 0.1) { n = -n }
            for x in stride(from: l.width / 2 + 0.02, through: w.length - l.width / 2 - 0.02 + 1e-9, by: 0.1) {
                let s = Fit.Step(center: w.start + u * x + n * (l.depth / 2 + 0.03), angle: atan2(u.y, u.x))
                guard isFree(s) else { continue }
                let hides = windows.contains { o in
                    let c = (o.start + o.end) / 2 - w.start, d = dotted(c, u)
                    return abs(dotted(c, n)) < 0.3 && abs(d - x) < (o.width + l.width) / 2 - 0.05
                }
                // Loin des portes, et plutôt dans un coin.
                let score = (hides ? -10 : 0) + min(3, doors.map { norm($0 - s.center) }.min() ?? 3) - 0.2 * min(x, w.length - x)
                if score > best?.score ?? -.infinity { best = (score, s) }
            }
        }
        return best?.step
    }
}
