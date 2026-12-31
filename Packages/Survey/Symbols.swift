import Foundation

/// Meuble vu du dessus, au trait, comme sur un plan d'architecte.
public enum Symbols {
    public struct Line: Sendable, Equatable {
        public var points: [V2], isClosed: Bool
    }
    /// En mètres, sur le plan. Le premier trait est le contour.
    public static func lines(of item: FloorPlan.Item, on plan: FloorPlan) -> [Line] {
        let i = Furniture.settled(item, plan), w = i.size.x, d = i.size.y, a = -w / 2, b = w / 2, k = -d / 2, z = d / 2
        let c = cos(i.angle), s = sin(i.angle)
        var out: [Line] = []
        func add(_ p: [V2], closed: Bool = true) { out.append(Line(points: p.map { i.center + V2($0.x * c - $0.y * s, $0.x * s + $0.y * c) }, isClosed: closed)) }
        func box(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, round r: Double = 0) {
            let m = min(r, (x1 - x0) / 2, (y1 - y0) / 2)
            guard x1 - x0 > 0.01, y1 - y0 > 0.01 else { return }
            guard m > 0.005 else { return add([V2(x0, y0), V2(x1, y0), V2(x1, y1), V2(x0, y1)]) }
            add([(x1 - m, y0 + m, -0.5), (x1 - m, y1 - m, 0), (x0 + m, y1 - m, 0.5), (x0 + m, y0 + m, 1)].flatMap { x, y, t in (0...4).map { V2(x + m * cos((t + Double($0) / 8) * .pi), y + m * sin((t + Double($0) / 8) * .pi)) } })
        }
        func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) { add((0..<28).map { let t = Double($0) / 14 * .pi; return V2(x + rx * cos(t), y + ry * sin(t)) }) }
        func line(_ p: V2, _ q: V2) { add([p, q], closed: false) }
        switch i.kind {
        case .bed:
            box(a, b, k, z, round: 0.05)
            let n = w > 1.25 ? 2 : 1, each = w / Double(n)
            for j in 0..<n { box(a + each * Double(j) + 0.07, a + each * Double(j + 1) - 0.07, k + 0.08, k + min(0.48, d * 0.25), round: 0.06) }
            line(V2(a, k + d * 0.32), V2(b, k + d * 0.32))
        case .sofa:
            let isCorner = i.style == .cornerSofa || (d > 1.35 && w > 1.7), back = min(0.22, d * 0.26), arm = min(0.17, w * 0.14)
            if isCorner {
                let f = k + min(0.95, d * 0.6), x = b - min(1, w * 0.4)
                add([V2(a, k), V2(b, k), V2(b, z), V2(x, z), V2(x, f), V2(a, f)]); line(V2(a + arm, k + back), V2(b, k + back)); line(V2(a + arm, k + back), V2(a + arm, f)); line(V2(x, k + back), V2(x, f))
            } else {
                box(a, b, k, z, round: 0.07); add([V2(a + arm, z), V2(a + arm, k + back), V2(b - arm, k + back), V2(b - arm, z)], closed: false)
                let n = max(1, Int(((w - 2 * arm) / 0.72).rounded()))
                for j in 1..<max(n, 2) where n > 1 { let x = a + arm + (w - 2 * arm) * Double(j) / Double(n); line(V2(x, k + back), V2(x, z)) }
            }
        case .chair:
            if i.style == .stool { oval(0, 0, w / 2, d / 2) } else {
                box(a, b, k, z, round: 0.05)
                let isArm = i.style == .armchair || (w > 0.68 && d > 0.68)
                if isArm { let e = min(0.14, w * 0.18); add([V2(a + e, z), V2(a + e, k + e * 1.2), V2(b - e, k + e * 1.2), V2(b - e, z)], closed: false) } else { line(V2(a, k + 0.06), V2(b, k + 0.06)) }
            }
        case .table:
            if i.style == .roundTable { oval(0, 0, w / 2, d / 2) } else if i.style == .cornerTable { add([V2(a, k), V2(b, k), V2(b, k + d * 0.45), V2(a + w * 0.4, k + d * 0.45), V2(a + w * 0.4, z), V2(a, z)]) } else { box(a, b, k, z, round: 0.02) }
        case .storage:
            box(a, b, k, z)
            // Placard haut ou armoire : une croix discrète, comme sur les plans.
            if i.height > 1.4 || i.base - (plan.rooms.first { $0.id == i.room }?.base ?? i.base) > 0.8 { line(V2(a, k), V2(b, z)); line(V2(b, k), V2(a, z)) }
        case .refrigerator: box(a, b, k, z); line(V2(a, z - 0.06), V2(b, z - 0.06)); line(V2(b - 0.08, z - 0.06), V2(b - 0.08, z))
        case .stove, .oven:
            box(a, b, k, z)
            for (x, y, r) in [(-0.24, -0.22, 0.13), (0.24, -0.22, 0.16), (-0.24, 0.2, 0.16), (0.24, 0.2, 0.13)] where i.kind == .stove { oval(x * w, y * d, r * min(w, d), r * min(w, d)) }
            if i.kind == .oven { line(V2(a, z - 0.05), V2(b, z - 0.05)) }
        case .dishwasher: box(a, b, k, z); line(V2(a, z - 0.05), V2(b, z - 0.05)); line(V2(a, z - 0.05), V2(b, k))
        case .washer: box(a, b, k, z); oval(0, 0, min(w, d) * 0.33, min(w, d) * 0.33)
        case .sink: box(a, b, k, z, round: 0.03); let m = min(0.32, w / 2 - 0.04); box(-m, m, k + d * 0.22, z - 0.05, round: 0.08); oval(0, k + d * 0.11, 0.025, 0.025)
        case .toilet: let t = min(0.19, d * 0.3); box(a, b, k, k + t, round: 0.02); oval(0, (k + t + z) / 2, w * 0.46, (d - t) / 2)
        case .bathtub: box(a, b, k, z, round: 0.03); box(a + 0.07, b - 0.07, k + 0.07, z - 0.07, round: 0.2); oval(a + 0.25, 0, 0.025, 0.025)
        case .television: box(a, b, k, z)
        case .fireplace: box(a, b, k, z); box(a + w * 0.2, b - w * 0.2, k + 0.04, z)
        case .stairs:
            box(a, b, k, z)
            let isLong = w >= d, n = max(2, Int((i.height / 0.175).rounded()))
            for j in 1..<n { let t = Double(j) / Double(n); isLong ? line(V2(a + w * t, k), V2(a + w * t, z)) : line(V2(a, k + d * t), V2(b, k + d * t)) }
        case .other: box(a, b, k, z); line(V2(a, k), V2(b, z))
        }
        return out
    }
}
