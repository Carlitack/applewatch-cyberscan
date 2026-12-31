import Foundation

/// Dessine un meuble dans sa boîte relevée : largeur, profondeur et hauteur sont celles du scan, le dessin vient de son type.
struct Furniture {
    private let item: FloorPlan.Item, floor: Double, isKitchen: Bool, others: [FloorPlan.Item]
    /// Largeur, profondeur, hauteur, dans le repère où l'avant regarde vers +z.
    private var w: Double, d: Double, h: Double, y: Double, center: V2, angle: Double
    private var q = Shaper()
    private let room: FloorPlan.Room?

    /// Le même meuble, l'avant vers +z et le dos au mur : le point de départ d'une correction à la main.
    static func settled(_ i: FloorPlan.Item, _ plan: FloorPlan) -> FloorPlan.Item {
        guard i.isPlaced != true else { return i }
        let (turn, shift) = front(of: i, plan, plan.items.filter { $0.id != i.id && $0.room == i.room })
        var s = i
        s.angle += Double(turn) * .pi / 2; s.center += shift
        if turn % 2 == 1 { s.size = V2(i.size.y, i.size.x) }
        return s
    }
    init(_ i: FloorPlan.Item, _ plan: FloorPlan, among all: [FloorPlan.Item]) {
        item = i; room = plan.rooms.first { $0.id == i.room }
        floor = room?.base ?? i.base
        let wet: Set<FloorPlan.Item.Kind> = [.stove, .oven, .dishwasher, .refrigerator]
        isKitchen = all.contains { $0.room == i.room && wet.contains($0.kind) }
        others = all.filter { $0.id != i.id && $0.room == i.room }
        // Un meuble qui touche presque le sol y est posé.
        let isLow = i.base - floor < 0.15 && i.base - floor > -0.25
        y = isLow ? floor : i.base; h = max(0.02, i.base + i.height - y)
        let (turn, shift) = i.isPlaced == true ? (0, V2.zero) : Self.front(of: i, plan, others)
        angle = i.angle + Double(turn) * .pi / 2; center = i.center + shift
        w = turn % 2 == 0 ? i.size.x : i.size.y; d = turn % 2 == 0 ? i.size.y : i.size.x
    }

    /// De combien de quarts de tour tourner l'avant, et le petit déplacement qui colle le dos au mur.
    private static func front(of i: FloorPlan.Item, _ plan: FloorPlan, _ others: [FloorPlan.Item]) -> (Int, V2) {
        func way(_ k: Int) -> V2 { let a = i.angle + Double(k) * .pi / 2; return V2(-sin(a), cos(a)) }
        func deep(_ k: Int) -> Double { (k % 2 == 0 ? i.size.y : i.size.x) / 2 }
        func wide(_ k: Int) -> Double { (k % 2 == 0 ? i.size.x : i.size.y) / 2 }
        if i.kind == .chair, let t = others.filter({ $0.kind == .table }).min(by: { norm($0.center - i.center) < norm($1.center - i.center) }), norm(t.center - i.center) < 1.1 + max(t.size.x, t.size.y) / 2 {
            // Vers le bord de table le plus proche, pas vers son milieu : une longue table a ses chaises en face.
            let u = V2(cos(t.angle), sin(t.angle)), v = V2(-u.y, u.x), r = i.center - t.center
            let near = t.center + u * min(t.size.x / 2, max(-t.size.x / 2, dotted(r, u))) + v * min(t.size.y / 2, max(-t.size.y / 2, dotted(r, v))), g = norm(near - i.center) > 0.05 ? near - i.center : -r
            return ((0..<4).max { dotted(way($0), g) < dotted(way($1), g) } ?? 0, .zero)
        }
        if i.kind == .table || i.kind == .stairs { return (0, .zero) }
        var best: (turn: Int, score: Double, shift: V2)?
        for k in 0..<4 {
            let back = -way(k), m = i.center + back * deep(k)
            for w in plan.walls where w.storey == i.storey && w.room == i.room && w.length > 0.2 {
                guard let out = plan.outward(w.id), dotted(out, back) > 0.94 else { continue }
                let u = (w.end - w.start) / w.length, along = dotted(m - w.start, u), gap = dotted(w.start - m, back)
                guard along > -0.1, along < w.length + 0.1, gap > -0.25, gap < 0.35 else { continue }
                // Un lit a la tête sur son petit côté, un meuble de rangement le dos sur son grand côté.
                let isShort = wide(k) < deep(k) * 0.8, isWrong = i.kind == .bed ? !isShort && wide(k) > deep(k) * 1.15 : isShort && [.storage, .sofa, .television, .sink, .bathtub, .fireplace].contains(i.kind)
                let score = abs(gap) + (isWrong ? 1 : 0) - (k == 0 ? 0.06 : 0)
                if score < best?.score ?? .infinity { best = (k, score, gap < 0.1 ? back * gap : .zero) }
            }
        }
        if let best { return (best.turn, best.score > 0.8 ? .zero : best.shift) }
        // Loin des murs : le grand côté d'un canapé, le petit côté d'un lit.
        let isShort = i.size.x < i.size.y * 0.8
        return (i.kind == .bed ? (isShort || i.size.x < i.size.y * 1.15 ? 0 : 1) : isShort && [.sofa, .storage, .television].contains(i.kind) ? 1 : 0, .zero)
    }

    func shape() -> Shaper { var f = self; f.draw(); return f.q }
    private mutating func draw() {
        q.origin = V3(center.x, y, center.y); q.angle = angle
        guard w > 0.03, d > 0.02 else { return }
        if abs(y - floor) < 0.02, item.kind != .stairs { shade() }
        switch item.kind {
        case .storage: storage()
        case .refrigerator: refrigerator()
        case .stove: stove()
        case .oven: oven()
        case .dishwasher: dishwasher()
        case .washer: washer()
        case .sink: sink()
        case .toilet: toilet()
        case .bathtub: bathtub()
        case .bed: bed()
        case .sofa: sofa()
        case .chair: chair()
        case .table: table()
        case .television: television()
        case .fireplace: fireplace()
        case .stairs: stairs()
        case .other: q.box(.plain, V3(-w / 2, 0, -d / 2), V3(w / 2, h, d / 2), round: 0.02)
        }
    }

    /// Ombre douce au sol autour du meuble, plus claire sous un meuble à pieds. Elle ne passe pas de l'autre côté d'un mur.
    private mutating func shade() {
        let isOpen = item.kind == .table || item.kind == .chair, most = isOpen ? 0.24 : 0.16, core = isOpen ? 0.25 : 0.0
        func edge(_ x: Double, _ z: Double) -> Double {
            guard let room else { return 0.03 }
            let p = V2(x + (x == 0 ? 0 : x > 0 ? most : -most), z + (z == 0 ? 0 : z > 0 ? most : -most))
            return room.contains(center + V2(p.x * cos(angle) - p.y * sin(angle), p.x * sin(angle) + p.y * cos(angle))) ? most : 0.03
        }
        let xs = [-w / 2 - edge(-w / 2, 0), -w / 2, w / 2, w / 2 + edge(w / 2, 0)], zs = [-d / 2 - edge(0, -d / 2), -d / 2, d / 2, d / 2 + edge(0, d / 2)], t = [1, core, core, 1]
        for i in 0..<3 { for j in 0..<3 {
            q.shade([V3(xs[i], 0.004, zs[j]), V3(xs[i], 0.004, zs[j + 1]), V3(xs[i + 1], 0.004, zs[j + 1]), V3(xs[i + 1], 0.004, zs[j])], [V2(t[i], t[j]), V2(t[i], t[j + 1]), V2(t[i + 1], t[j + 1]), V2(t[i + 1], t[j])])
        } }
    }

    // MARK: Pièces communes

    private enum Grip { case upright, level, none }
    /// Façades alignées, séparées par un joint, avec leurs poignées.
    private mutating func fronts(_ m: Dollhouse.Matter, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, z: Double, columns: Int, rows: Int = 1, _ grip: Grip, high: Bool = true) {
        let g = 0.002, cw = (x1 - x0) / Double(max(1, columns)), rh = (y1 - y0) / Double(max(1, rows))
        for c in 0..<max(1, columns) { for r in 0..<max(1, rows) {
            let a = x0 + Double(c) * cw, b = y0 + Double(r) * rh
            q.box(m, V3(a + g, b + g, z - 0.018), V3(a + cw - g, b + rh - g, z), round: 0.0025)
            switch grip {
            case .none: break
            case .level:
                let l = min(0.2, cw * 0.4), yy = high ? b + rh - 0.045 : b + 0.045, x = a + cw / 2
                q.bar(.metal, V3(x - l / 2, yy, z + 0.026), V3(x + l / 2, yy, z + 0.026), 0.005, sides: 8)
                for e in [-1.0, 1] { q.bar(.metal, V3(x + e * (l / 2 - 0.012), yy, z), V3(x + e * (l / 2 - 0.012), yy, z + 0.026), 0.0045, sides: 8) }
            case .upright:
                // Deux portes voisines s'ouvrent au milieu.
                let isLeft = columns == 1 || c % 2 == 0, x = isLeft ? a + cw - 0.04 : a + 0.04, l = min(0.3, rh * 0.3), m = rh > 1.3 ? b + min(1.05, rh / 2) : high ? b + rh - l / 2 - 0.05 : b + l / 2 + 0.05
                q.bar(.metal, V3(x, m - l / 2, z + 0.026), V3(x, m + l / 2, z + 0.026), 0.005, sides: 8)
                for e in [-1.0, 1] { q.bar(.metal, V3(x, m + e * (l / 2 - 0.012), z), V3(x, m + e * (l / 2 - 0.012), z + 0.026), 0.0045, sides: 8) }
            }
        } }
    }
    /// Trous d'un plan de travail, là où un évier relevé s'y encastre.
    private var basins: [(x0: Double, x1: Double, z0: Double, z1: Double)] {
        others.filter { $0.kind == .sink }.compactMap { s in
            let r = s.center - center, c = V2(dotted(r, V2(cos(angle), sin(angle))), dotted(r, V2(-sin(angle), cos(angle))))
            let isTurned = abs(sin(s.angle - angle)) > 0.7, sw = isTurned ? s.size.y : s.size.x, sd = isTurned ? s.size.x : s.size.y
            guard abs(c.x) < w / 2, abs(c.y) < d / 2, abs(s.base + s.height - (y + h)) < 0.3 else { return nil }
            let half = min(min(sw / 2, 0.42), min(c.x + w / 2, w / 2 - c.x) - 0.05), back = max(c.y - min(sd / 2, 0.21), -d / 2 + 0.11), front = min(back + min(sd, 0.42), d / 2 - 0.06)
            return half > 0.12 && front - back > 0.15 ? (c.x - half, c.x + half, back, front) : nil
        }.sorted { $0.x0 < $1.x0 }
    }
    /// Plan de travail, percé s'il le faut.
    private mutating func counter(_ top: Double, _ over: Double = 0.015) {
        let t = 0.038, a = -w / 2, b = w / 2, z0 = -d / 2, z1 = d / 2 + over
        var x = a
        for s in basins where s.x0 > x {
            q.box(.worktop, V3(x, top - t, z0), V3(s.x0, top, z1), round: 0.002)
            q.box(.worktop, V3(s.x0, top - t, z0), V3(s.x1, top, s.z0), round: 0); q.box(.worktop, V3(s.x0, top - t, s.z1), V3(s.x1, top, z1), round: 0.002)
            basin(.steel, s.x0, s.x1, s.z0, s.z1, top, deep: 0.17)
            x = s.x1
        }
        q.box(.worktop, V3(x, top - t, z0), V3(b, top, z1), round: 0.002)
    }
    private mutating func basin(_ m: Dollhouse.Matter, _ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double, _ top: Double, deep: Double, rim: Double = 0.012) {
        q.box(m, V3(x0, top - deep, z0), V3(x1, top + 0.002, z1), round: 0.035, isHollow: true)
        if rim > 0 {
            for (a, b) in [(V3(x0 - rim, top, z0 - rim), V3(x1 + rim, top + 0.004, z0)), (V3(x0 - rim, top, z1), V3(x1 + rim, top + 0.004, z1 + rim)), (V3(x0 - rim, top, z0), V3(x0, top + 0.004, z1)), (V3(x1, top, z0), V3(x1 + rim, top + 0.004, z1))] { q.box(m, a, b, round: 0.0015) }
        }
        q.bar(.metal, V3((x0 + x1) / 2, top - deep, (z0 + z1) / 2), V3((x0 + x1) / 2, top - deep + 0.004, (z0 + z1) / 2), 0.032)
        tap(V3((x0 + x1) / 2, top, z0 - 0.045), reach: min(0.2, (z1 - z0) * 0.55), rise: deep > 0.14 ? 0.26 : 0.13)
    }
    private mutating func tap(_ p: V3, reach: Double, rise: Double) {
        q.bar(.metal, p, p + V3(0, 0.012, 0), 0.026)
        q.bar(.metal, p, p + V3(0, rise, 0), 0.0125)
        var a = p + V3(0, rise, 0)
        for k in 1...6 { let t = Double(k) / 6 * .pi * 0.62, r = reach / (1 + sin(0.12 * .pi)) , b = p + V3(0, rise + r * sin(t) * 0.55, r * (1 - cos(t))); q.bar(.metal, a, b, 0.0115, sides: 10); a = b }
        q.bar(.metal, a, a - V3(0, 0.03, 0), 0.0125)
        q.bar(.metal, p + V3(0.012, rise * 0.45, 0), p + V3(0.075, rise * 0.45 + 0.02, 0), 0.007)
    }

    // MARK: Rangements et cuisine

    private mutating func storage() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2
        if item.style == .shelf || (item.style != .cabinet && d < 0.36 && h > 1.2 && !isKitchen) { return shelf() }
        if y - floor > 0.8 {
            // Meuble haut.
            q.box(.lacquer, V3(a, 0, k), V3(b, h, z - 0.02), round: 0.002)
            return fronts(.lacquer, a, b, 0, h, z: z, columns: max(1, Int((w / 0.5).rounded())), .upright, high: false)
        }
        if h < 1.15, isKitchen, d > 0.4 {
            q.box(.dark, V3(a + 0.002, 0, k), V3(b - 0.002, 0.1, z - 0.06), round: 0)
            let holes = basins, body = h - 0.038
            if holes.isEmpty { q.box(.lacquer, V3(a, 0.1, k), V3(b, body, z - 0.02), round: 0.001) } else { q.box(.lacquer, V3(a, 0.1, k), V3(b, body - 0.18, z - 0.02), round: 0.001); q.box(.lacquer, V3(a, body - 0.18, z - 0.03), V3(b, body, z - 0.02), round: 0); for e in [a, b - 0.018] { q.box(.lacquer, V3(e, body - 0.18, k), V3(e + 0.018, body, z - 0.02), round: 0) } }
            fronts(.lacquer, a, b, 0.1, body - 0.004, z: z, columns: max(1, Int((w / 0.55).rounded())), .level)
            return counter(h)
        }
        if h > 1.4 {
            q.box(.oak, V3(a, 0, k), V3(b, h, z - 0.02), round: 0.002)
            return fronts(.oak, a, b, 0.06, h - 0.02, z: z, columns: max(1, Int((w / 0.55).rounded())), .upright)
        }
        // Commode, buffet ou table de nuit.
        let leg = h > 0.35 ? 0.09 : 0.02, columns = max(1, Int((w / 0.8).rounded())), rows = max(1, min(5, Int(((h - leg) / 0.21).rounded())))
        for x in [a + 0.05, b - 0.05] { for e in [k + 0.05, z - 0.06] { q.bar(.oak, V3(x, 0, e), V3(x, leg, e), 0.012, to: 0.018) } }
        q.box(.oak, V3(a, leg, k), V3(b, h - 0.022, z - 0.02), round: 0.003); q.box(.oak, V3(a, h - 0.022, k), V3(b, h, z + 0.004), round: 0.004)
        fronts(.oak, a + 0.006, b - 0.006, leg + 0.006, h - 0.026, z: z, columns: columns, rows: rows, .level)
    }
    private mutating func shelf() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, t = 0.022, n = max(1, Int((h / 0.36).rounded())), bays = max(1, Int((w / 0.9).rounded()))
        q.box(.oak, V3(a, 0, k), V3(b, h, k + 0.008), round: 0)
        for i in 0...bays { let x = a + (w - t) * Double(i) / Double(bays); q.box(.oak, V3(x, 0, k), V3(x + t, h, z), round: 0.002) }
        for i in 0...n { let yy = (h - t) * Double(i) / Double(n); q.box(.oak, V3(a + t, yy, k), V3(b - t, yy + t, z - 0.004), round: 0.002) }
    }
    private mutating func refrigerator() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, cut = h > 1.3 ? h * 0.36 : 0.02, isWide = w > 0.8
        q.box(.steel, V3(a, 0.02, k), V3(b, h, z - 0.06), round: 0.008); q.box(.dark, V3(a + 0.02, 0, k + 0.02), V3(b - 0.02, 0.03, z - 0.08), round: 0)
        for (x0, x1, y0, y1) in isWide ? [(a, 0.0, 0.04, h), (0.0, b, 0.04, h)] : cut > 0.1 ? [(a, b, 0.04, cut), (a, b, cut, h)] : [(a, b, 0.04, h)] {
            q.box(.steel, V3(x0 + 0.003, y0 + 0.003, z - 0.055), V3(x1 - 0.003, y1 - 0.003, z), round: 0.012)
            let x = isWide ? (x0 < 0 ? x1 - 0.05 : x0 + 0.05) : x1 - 0.05, l = min(0.55, (y1 - y0) * 0.55), m = isWide ? h * 0.55 : y0 < 0.1 && cut > 0.1 ? y1 - l / 2 - 0.05 : y0 + l / 2 + 0.05
            q.bar(.metal, V3(x, m - l / 2, z + 0.035), V3(x, m + l / 2, z + 0.035), 0.009)
            for e in [-1.0, 1] { q.bar(.metal, V3(x, m + e * (l / 2 - 0.03), z), V3(x, m + e * (l / 2 - 0.03), z + 0.035), 0.007) }
        }
    }
    private mutating func hob(_ top: Double) {
        let hw = min(w * 0.94, 0.8), hd = min(d * 0.84, 0.52), wide = hw > 0.55
        q.box(.screen, V3(-hw / 2, top, -hd / 2), V3(hw / 2, top + 0.007, hd / 2), round: 0.003)
        for (x, e, r) in wide ? [(-0.25, -0.23, 0.09), (-0.25, 0.22, 0.075), (0.25, -0.23, 0.075), (0.25, 0.22, 0.1)] : [(0.0, -0.22, 0.075), (0.0, 0.22, 0.09)] {
            // Un cercle fin marque chaque foyer.
            q.turned(.metal, at: V3(x * hw, top + 0.0075, e * hd), [V2(r, 0), V2(r + 0.001, 0.0008), V2(r + 0.003, 0.0008), V2(r + 0.004, 0)], sides: 36)
        }
    }
    private mutating func pane(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, z: Double) {
        q.box(.screen, V3(x0, y0, z - 0.03), V3(x1, y1, z), round: 0.004)
        let yy = y1 - 0.055
        q.bar(.metal, V3(x0 + 0.05, yy, z + 0.04), V3(x1 - 0.05, yy, z + 0.04), 0.009)
        for x in [x0 + 0.09, x1 - 0.09] { q.bar(.metal, V3(x, yy, z), V3(x, yy, z + 0.04), 0.007) }
    }
    private mutating func stove() {
        guard h > 0.35 else { return hob(max(0, h - 0.008)) }
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2
        q.box(.steel, V3(a, 0.05, k), V3(b, h - 0.01, z - 0.03), round: 0.004); q.box(.dark, V3(a + 0.02, 0, k + 0.02), V3(b - 0.02, 0.05, z - 0.07), round: 0)
        if h > 0.6 {
            pane(a + 0.004, b - 0.004, 0.18, h - 0.14, z: z)
            q.box(.steel, V3(a + 0.002, 0.055, z - 0.03), V3(b - 0.002, 0.172, z), round: 0.003); q.box(.steel, V3(a + 0.002, h - 0.132, z - 0.03), V3(b - 0.002, h - 0.012, z), round: 0.003)
            let n = w > 0.55 ? 5 : 4
            for i in 0..<n { let x = a + w * (Double(i) + 0.75) / (Double(n) + 0.5); q.bar(.dark, V3(x, h - 0.072, z), V3(x, h - 0.072, z + 0.025), 0.019, to: 0.016, sides: 20) }
        }
        hob(h - 0.01)
    }
    private mutating func oven() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, isUnder = isKitchen && y - floor < 0.05 && (0.75...1.0).contains(h), top = isUnder ? h - 0.038 : h, low = isUnder ? max(0.1, top - 0.6) : 0
        q.box(.steel, V3(a, low, k), V3(b, top, z - 0.03), round: 0.002)
        if low > 0 { q.box(.dark, V3(a, 0, k), V3(b, 0.1, z - 0.06), round: 0); if low > 0.12 { fronts(.lacquer, a, b, 0.1, low, z: z, columns: 1, .level) } }
        q.box(.screen, V3(a + 0.002, top - 0.1, z - 0.03), V3(b - 0.002, top - 0.004, z), round: 0.003)
        pane(a + 0.002, b - 0.002, low + 0.004, top - 0.104, z: z)
        for e in [-0.32, 0.32] { q.bar(.metal, V3(w * e, top - 0.052, z), V3(w * e, top - 0.052, z + 0.02), 0.018, sides: 20) }
        if isUnder { counter(h) }
    }
    private mutating func dishwasher() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, isUnder = isKitchen && (0.75...1.0).contains(h), top = isUnder ? h - 0.038 : h
        q.box(.steel, V3(a, 0.1, k), V3(b, top, z - 0.022), round: 0.002); q.box(.dark, V3(a, 0, k), V3(b, 0.1, z - 0.06), round: 0)
        q.box(.steel, V3(a + 0.002, 0.104, z - 0.022), V3(b - 0.002, top - 0.112, z), round: 0.003); q.box(.dark, V3(a + 0.002, top - 0.108, z - 0.022), V3(b - 0.002, top - 0.004, z - 0.002), round: 0.003)
        q.bar(.metal, V3(a + 0.06, top - 0.15, z + 0.032), V3(b - 0.06, top - 0.15, z + 0.032), 0.008)
        for x in [a + 0.1, b - 0.1] { q.bar(.metal, V3(x, top - 0.15, z), V3(x, top - 0.15, z + 0.032), 0.006) }
        if isUnder { counter(h) }
    }
    private mutating func washer() {
        // Deux appareils empilés font une seule boîte haute.
        let n = h > 1.4 ? 2 : 1, each = h / Double(n)
        for i in 0..<n {
            let b = Double(i) * each, z = d / 2, r = min(w * 0.33, each * 0.27), m = V3(0, b + each * 0.46, z)
            q.box(.lacquer, V3(-w / 2, b + 0.012, -d / 2), V3(w / 2, b + each, z), round: 0.012)
            q.box(.plain, V3(-w / 2 + 0.01, b + each - 0.115, z - 0.002), V3(w / 2 - 0.01, b + each - 0.012, z + 0.003), round: 0.002)
            q.bar(.metal, V3(w * 0.02, b + each - 0.063, z), V3(w * 0.02, b + each - 0.063, z + 0.022), 0.026, sides: 24); q.box(.screen, V3(w * 0.17, b + each - 0.083, z), V3(w * 0.38, b + each - 0.043, z + 0.005), round: 0.002)
            q.bar(.steel, m, m + V3(0, 0, 0.028), r, to: r * 0.95, sides: 40); q.bar(.screen, m + V3(0, 0, 0.026), m + V3(0, 0, 0.034), r * 0.76, to: r * 0.7, sides: 40)
        }
    }

    // MARK: Eau

    private mutating func sink() {
        // Encastré dans un plan de travail : c'est le meuble qui le dessine.
        let isSet = others.contains { o in
            guard [.storage, .dishwasher, .oven].contains(o.kind), abs(o.base + o.height - (item.base + item.height)) < 0.3 else { return false }
            return isKitchen && Polygon.contains(o.corners, item.center)
        }
        if isSet { return }
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, t = min(0.13, h * 0.8), top = h
        if y - floor < 0.05, h > 0.5 {
            q.box(.oak, V3(a + 0.01, 0.12, k), V3(b - 0.01, top - t - 0.012, z - 0.03), round: 0.003)
            fronts(.oak, a + 0.01, b - 0.01, 0.12, top - t - 0.004, z: z - 0.012, columns: max(1, Int((w / 0.5).rounded())), rows: h > 0.7 ? 2 : 1, .level)
        }
        let e = 0.035, back = min(0.1, d * 0.25), x0 = a + max(e, (w - 0.6) / 2), x1 = b - max(e, (w - 0.6) / 2)
        // Vasque : quatre bords, puis la cuve.
        q.box(.ceramic, V3(a, top - t, k), V3(b, top, k + back), round: 0.006); q.box(.ceramic, V3(a, top - t, z - e), V3(b, top, z), round: 0.008)
        q.box(.ceramic, V3(a, top - t, k + back - 0.004), V3(x0, top, z - e + 0.004), round: 0.004); q.box(.ceramic, V3(x1, top - t, k + back - 0.004), V3(b, top, z - e + 0.004), round: 0.004)
        q.box(.ceramic, V3(x0 - 0.004, top - t + 0.008, k + back - 0.004), V3(x1 + 0.004, top - 0.002, z - e + 0.004), round: 0.03, isHollow: true)
        q.bar(.metal, V3((x0 + x1) / 2, top - t + 0.008, 0), V3((x0 + x1) / 2, top - t + 0.012, 0), 0.022)
        q.box(.ceramic, V3(x0, top - t - 0.004, k + back), V3(x1, top - t, z - e), round: 0)
        tap(V3(0, top, k + back / 2), reach: min(0.13, d * 0.3), rise: 0.12)
    }
    private mutating func bathtub() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, e = min(0.07, min(w, d) * 0.12)
        q.box(.ceramic, V3(a, 0, k), V3(b, h, k + e), round: 0.012); q.box(.ceramic, V3(a, 0, z - e), V3(b, h, z), round: 0.012)
        q.box(.ceramic, V3(a, 0, k + e * 0.5), V3(a + e, h, z - e * 0.5), round: 0.012); q.box(.ceramic, V3(b - e, 0, k + e * 0.5), V3(b, h, z - e * 0.5), round: 0.012)
        q.box(.ceramic, V3(a + e - 0.01, 0.1, k + e - 0.01), V3(b - e + 0.01, h - 0.004, z - e + 0.01), round: 0.11, isHollow: true)
        q.bar(.metal, V3(a + e + 0.25, 0.1, 0), V3(a + e + 0.25, 0.105, 0), 0.03)
        // Mélangeur au bout, sur la largeur.
        q.bar(.metal, V3(a + e / 2, h, -0.08), V3(a + e / 2, h, 0.08), 0.014); q.bar(.metal, V3(a + e / 2, h + 0.004, 0), V3(a + e / 2 + 0.13, h + 0.03, 0), 0.012)
        for s in [-0.08, 0.08] { q.bar(.metal, V3(a + e / 2, h, s), V3(a + e / 2, h + 0.04, s), 0.016) }
    }
    private mutating func toilet() {
        let k = -d / 2, z = d / 2, seat = min(0.42, h * 0.58), bw = min(w, 0.4) / 2, tank = min(0.19, d * 0.3), m = V3(0, 0, (k + tank + z) / 2), long = (z - k - tank) / 2 / bw
        q.turned(.ceramic, at: m, [V2(bw * 0.55, 0), V2(bw * 0.52, 0.06), V2(bw * 0.6, seat * 0.45), V2(bw * 0.93, seat * 0.86), V2(bw * 0.97, seat - 0.02), V2(bw * 0.93, seat), V2(0, seat)], stretch: V2(1, long))
        q.turned(.lacquer, at: m + V3(0, seat, 0), [V2(bw * 0.95, 0.004), V2(bw, 0.01), V2(bw, 0.03), V2(bw * 0.96, 0.038), V2(0, 0.044)], stretch: V2(1, long))
        q.box(.ceramic, V3(-bw * 0.7, 0, k + 0.02), V3(bw * 0.7, seat - 0.02, k + tank + 0.12), round: 0.03)
        if h > seat + 0.15 {
            q.box(.ceramic, V3(-w * 0.47, seat - 0.02, k), V3(w * 0.47, h - 0.035, k + tank), round: 0.02); q.box(.ceramic, V3(-w * 0.49, h - 0.035, k), V3(w * 0.49, h, k + tank + 0.01), round: 0.01)
            q.bar(.metal, V3(0, h, k + tank / 2), V3(0, h + 0.006, k + tank / 2), 0.022, sides: 24)
        }
    }

    // MARK: Chambre et salon

    private mutating func bed() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, isTall = h > 0.65, top = isTall ? min(0.56, h * 0.62) : max(0.3, h - 0.08), frame = min(0.3, top * 0.55)
        // Tête de lit seulement si le scan a vu plus haut que le matelas.
        if isTall { q.box(.fabric, V3(a, 0.08, k), V3(b, h, k + 0.07), round: 0.025) }
        let head = k + (isTall ? 0.07 : 0.02)
        for x in [a + 0.08, b - 0.08] { for e in [head + 0.1, z - 0.1] { q.bar(.walnut, V3(x, 0, e), V3(x, 0.1, e), 0.02, to: 0.026) } }
        q.box(.fabric, V3(a, 0.09, head), V3(b, frame, z), round: 0.02)
        q.box(.linen, V3(a + 0.02, frame - 0.01, head + 0.01), V3(b - 0.02, top, z - 0.02), round: 0.05)
        let fold = head + min(0.62, (z - head) * 0.33)
        // Couette, son revers, et les oreillers.
        q.box(.duvet, V3(a - 0.012, frame + 0.03, fold), V3(b + 0.012, top + 0.045, z + 0.005), round: 0.045); q.box(.linen, V3(a - 0.014, top - 0.06, fold - 0.02), V3(b + 0.014, top + 0.058, fold + 0.2), round: 0.03)
        let n = w > 1.25 ? 2 : 1, pw = min(0.68, (w - 0.12) / Double(n)), long = min(0.42, fold - head - 0.03)
        for i in 0..<n {
            let x = n == 1 ? 0 : (Double(i) - 0.5) * w / 2
            q.box(.linen, V3(x - pw / 2 + 0.02, top - 0.01, head + 0.03), V3(x + pw / 2 - 0.02, top + 0.115, head + 0.03 + long), round: 0.06)
        }
    }
    private mutating func sofa() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, seat = min(0.44, h * 0.55), back = min(0.24, d * 0.28), arm = min(0.17, w * 0.14), isCorner = item.style == .cornerSofa || (d > 1.35 && w > 1.7), body = isCorner ? k + min(0.95, d * 0.6) : z
        for x in [a + 0.08, b - 0.08] { for e in [k + 0.08, body - 0.08] { q.bar(.walnut, V3(x, 0, e), V3(x, 0.1, e), 0.014, to: 0.02) } }
        q.box(.fabric, V3(a, 0.09, k), V3(b, seat - 0.13, body), round: 0.025)
        q.box(.fabric, V3(a, 0.09, k), V3(b, h * 0.9, k + back * 0.6), round: 0.045)
        let armTop = min(h * 0.78, seat + 0.2)
        q.box(.fabric, V3(a, 0.09, k), V3(a + arm, armTop, body), round: 0.045)
        if isCorner { q.box(.fabric, V3(b - min(1.0, w * 0.4), 0.09, k), V3(b, seat - 0.13, z), round: 0.025) } else { q.box(.fabric, V3(b - arm, 0.09, k), V3(b, armTop, z), round: 0.045) }
        let left = a + arm, right = isCorner ? b : b - arm, n = max(1, Int(((right - left) / 0.72).rounded())), each = (right - left) / Double(n)
        for i in 0..<n {
            let x0 = left + each * Double(i), isLong = isCorner && x0 + each / 2 > b - min(1.0, w * 0.4)
            q.box(.cushion, V3(x0 + 0.004, seat - 0.14, k + back * 0.55), V3(x0 + each - 0.004, seat, (isLong ? z : body) - 0.01), round: 0.045)
            q.box(.cushion, V3(x0 + 0.015, seat - 0.01, k + back * 0.45), V3(x0 + each - 0.015, h, k + back * 1.15), round: 0.07)
        }
    }
    private mutating func chair() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, isArm = item.style == .armchair || (w > 0.68 && d > 0.68 && h < 1.1)
        if item.style == .swivel { return swivel() }
        if item.style == .stool || h < 0.58 || (item.style == nil && h < 0.72 && w < 0.5) {
            let r = min(w, d) / 2
            q.bar(.cushion, V3(0, h - 0.05, 0), V3(0, h, 0), r, to: r * 0.97, sides: 32)
            for i in 0..<4 { let t = Double(i) * .pi / 2 + .pi / 4; q.bar(.oak, V3(cos(t) * r * 0.95, 0, sin(t) * r * 0.95), V3(cos(t) * r * 0.6, h - 0.05, sin(t) * r * 0.6), 0.011, to: 0.016) }
            return
        }
        if isArm {
            let seat = min(0.43, h * 0.5), arm = min(0.13, w * 0.17)
            for x in [a + 0.07, b - 0.07] { for e in [k + 0.08, z - 0.08] { q.bar(.walnut, V3(x, 0, e), V3(x, 0.13, e), 0.012, to: 0.018) } }
            q.box(.fabric, V3(a, 0.12, k + 0.02), V3(b, seat - 0.1, z), round: 0.03); q.box(.fabric, V3(a + arm * 0.5, 0.12, k), V3(b - arm * 0.5, h, k + 0.16), round: 0.06)
            for (x0, x1) in [(a, a + arm), (b - arm, b)] { q.box(.fabric, V3(x0, 0.12, k + 0.03), V3(x1, min(h * 0.72, seat + 0.18), z), round: 0.05) }
            q.box(.cushion, V3(a + arm, seat - 0.12, k + 0.13), V3(b - arm, seat + 0.01, z - 0.01), round: 0.05)
            return
        }
        // Chaise de salle à manger : assise, dossier cintré, quatre pieds fuselés.
        let seat = min(0.46, h * 0.55), e = 0.03
        for x in [a + e, b - e] {
            q.bar(.oak, V3(x, 0, z - e), V3(x * 0.92, seat - 0.02, z - e * 1.6), 0.011, to: 0.017); q.bar(.oak, V3(x, 0, k + e * 0.6), V3(x * 0.92, seat, k + e * 1.8), 0.011, to: 0.017)
            if h > seat + 0.12 { q.bar(.oak, V3(x * 0.92, seat - 0.01, k + e * 1.8), V3(x * 0.92, h - 0.03, k + e * 0.7), 0.016, to: 0.012) }
        }
        q.box(.oak, V3(a + 0.012, seat - 0.05, k + 0.02), V3(b - 0.012, seat - 0.018, z - 0.01), round: 0.008); q.box(.cushion, V3(a + 0.008, seat - 0.02, k + 0.035), V3(b - 0.008, seat + 0.022, z - 0.004), round: 0.018)
        if h > seat + 0.12 { q.box(.oak, V3(a + 0.012, h - min(0.2, (h - seat) * 0.5), k + 0.006), V3(b - 0.012, h, k + 0.028), round: 0.009) }
    }
    private mutating func swivel() {
        let r = min(w, d) / 2, seat = min(0.5, h * 0.48)
        for i in 0..<5 { let t = Double(i) * 0.4 * .pi, o = V3(cos(t), 0, sin(t)); q.bar(.dark, V3(0, 0.1, 0), o * (r * 0.92) + V3(0, 0.07, 0), 0.02, to: 0.014); q.bar(.dark, o * (r * 0.92) + V3(-0.014 * o.z, 0.028, 0.014 * o.x), o * (r * 0.92) + V3(0.014 * o.z, 0.028, -0.014 * o.x), 0.028) }
        q.bar(.metal, V3(0, 0.08, 0), V3(0, seat - 0.05, 0), 0.026)
        q.box(.cushion, V3(-w * 0.4, seat - 0.06, -d * 0.32), V3(w * 0.4, seat + 0.03, d * 0.42), round: 0.035)
        if h > seat + 0.15 { q.bar(.dark, V3(0, seat - 0.03, -d * 0.3), V3(0, seat + 0.2, -d * 0.4), 0.018); q.box(.cushion, V3(-w * 0.38, seat + 0.1, -d * 0.45), V3(w * 0.38, h, -d * 0.36), round: 0.035) }
    }
    private mutating func table() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, t = min(0.034, h * 0.2)
        if item.style == .roundTable {
            q.turned(.oak, at: .zero, [V2(0, h - t), V2(0.94, h - t), V2(1, h - t * 0.7), V2(1, h - t * 0.2), V2(0.985, h), V2(0, h)], stretch: V2(w / 2, d / 2), sides: 48)
            let r = min(w, d) / 2
            q.turned(.walnut, at: .zero, [V2(r * 0.5, 0), V2(r * 0.5, 0.012), V2(r * 0.44, 0.03), V2(0.05, 0.07), V2(0.034, h * 0.5), V2(0.05, h - t)])
            return
        }
        if item.style == .cornerTable, w > 0.9, d > 0.9 {
            q.prism(.oak, [V2(a, k), V2(b, k), V2(b, k + d * 0.45), V2(a + w * 0.4, k + d * 0.45), V2(a + w * 0.4, z), V2(a, z)], h - t, h)
            for p in [V2(a + 0.05, k + 0.05), V2(b - 0.05, k + 0.05), V2(b - 0.05, k + d * 0.45 - 0.05), V2(a + 0.05, z - 0.05), V2(a + w * 0.4 - 0.05, z - 0.05)] { q.box(.dark, V3(p.x - 0.02, 0, p.y - 0.02), V3(p.x + 0.02, h - t, p.y + 0.02), round: 0.003) }
            return
        }
        q.box(.oak, V3(a, h - t, k), V3(b, h, z), round: 0.007)
        let e = min(0.06, min(w, d) * 0.1), r = min(0.034, min(w, d) * 0.05)
        if h > 0.25 { for (x0, x1, z0, z1) in [(a + e, b - e, k + e, k + e + 0.02), (a + e, b - e, z - e - 0.02, z - e), (a + e, a + e + 0.02, k + e, z - e), (b - e - 0.02, b - e, k + e, z - e)] { q.box(.oak, V3(x0, h - t - min(0.075, h * 0.15), z0), V3(x1, h - t, z1), round: 0.002) } }
        for x in [a + e + r * 0.6, b - e - r * 0.6] { for f in [k + e + r * 0.6, z - e - r * 0.6] { q.bar(.oak, V3(x, 0, f), V3(x, h - t, f), r * 0.62, to: r) } }
    }
    private mutating func television() {
        let t = min(0.045, d), isStanding = others.contains { [.storage, .table].contains($0.kind) && Polygon.contains($0.corners, item.center) } || d > 0.14, foot = isStanding ? min(0.07, h * 0.12) : 0, back = isStanding ? -t / 2 : -d / 2
        q.box(.dark, V3(-w / 2, foot, back), V3(w / 2, h, back + t), round: 0.006); q.box(.screen, V3(-w / 2 + 0.008, foot + 0.012, back + t - 0.002), V3(w / 2 - 0.008, h - 0.008, back + t + 0.0015), round: 0.001)
        if isStanding { for x in [-w * 0.32, w * 0.32] { q.box(.dark, V3(x - 0.012, 0, -min(d / 2, 0.12)), V3(x + 0.012, 0.012, min(d / 2, 0.12)), round: 0.003); q.box(.dark, V3(x - 0.01, 0.01, back + t * 0.3), V3(x + 0.01, foot + 0.02, back + t * 0.7), round: 0.002) } }
    }
    private mutating func fireplace() {
        let a = -w / 2, b = w / 2, k = -d / 2, z = d / 2, side = w * 0.2, top = h * 0.68, shelf = min(0.07, h * 0.08)
        q.box(.stone, V3(a, 0, k), V3(a + side, h - shelf, z - 0.03), round: 0.004); q.box(.stone, V3(b - side, 0, k), V3(b, h - shelf, z - 0.03), round: 0.004); q.box(.stone, V3(a + side, top, k), V3(b - side, h - shelf, z - 0.03), round: 0.004)
        q.box(.stone, V3(a - 0.03, h - shelf, k), V3(b + 0.03, h, z + 0.02), round: 0.008); q.box(.stone, V3(a - 0.02, 0, k), V3(b + 0.02, 0.03, z + 0.05), round: 0.004)
        q.box(.soot, V3(a + side, 0.03, k), V3(b - side, top, k + 0.03), round: 0)
        for (n, x) in [-0.1, 0.02, 0.12].enumerated() { q.bar(.walnut, V3(x * w - w * 0.14, 0.07 + Double(n % 2) * 0.06, k + d * 0.45), V3(x * w + w * 0.14, 0.07 + Double(n % 2) * 0.06, k + d * 0.55), 0.035) }
    }
    private mutating func stairs() {
        // Le scan ne dit pas de quel côté on monte : les marches suivent la longueur, sans garde-corps.
        let isLong = w >= d, run = max(w, d), wide = min(w, d), n = max(2, Int((h / 0.175).rounded())), step = run / Double(n), rise = h / Double(n)
        for i in 0..<n {
            let p = -run / 2 + step * Double(i), y0 = max(0, rise * Double(i) - 0.16), y1 = rise * Double(i + 1)
            let lows = isLong ? V3(p, y0, -wide / 2) : V3(-wide / 2, y0, p), highs = isLong ? V3(p + step, y1 - 0.03, wide / 2) : V3(wide / 2, y1 - 0.03, p + step)
            q.box(.lacquer, lows, highs, round: 0.002)
            q.box(.oak, isLong ? V3(p - 0.02, y1 - 0.03, -wide / 2) : V3(-wide / 2, y1 - 0.03, p - 0.02), isLong ? V3(p + step, y1, wide / 2) : V3(wide / 2, y1, p + step), round: 0.006)
        }
    }
}
