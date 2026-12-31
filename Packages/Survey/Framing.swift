import Foundation

/// Place la caméra au plus près, sans que rien ne passe sous les boutons ni sous une fiche.
public enum Framing {
    /// Part libre de l'écran, comptée depuis son milieu : 1 va jusqu'au bord, 0 s'arrête au milieu.
    public struct Free: Sendable, Equatable {
        public var left: Float, right: Float, top: Float, bottom: Float
        public init(left: Float = 1, right: Float = 1, top: Float = 1, bottom: Float = 1) { self.left = left; self.right = right; self.top = top; self.bottom = bottom }
        /// D'après les marges couvertes de chaque côté, dans la même unité que la taille de l'écran.
        public init(width: Double, height: Double, left: Double, right: Double, top: Double, bottom: Double) {
            func part(_ covered: Double, _ size: Double) -> Float { size > 1 ? Float(1 - 2 * covered / size) : 1 }
            self.init(left: part(left, width), right: part(right, width), top: part(top, height), bottom: part(bottom, height))
        }
        /// Il reste toujours un cinquième de l'écran dans chaque sens : sinon, la caméra partirait à l'infini.
        fileprivate var isUsable: Bool { left + right > 0.4 && top + bottom > 0.4 }
    }
    /// L'œil le plus proche qui voit tous les points dans la partie libre, sans changer de direction.
    /// `right`, `up`, `back` : les axes de la caméra, `back` allant de la scène vers l'œil. `half` : tangente du demi-angle de vue, en largeur et en hauteur.
    public static func eye(on points: [F3], right r: F3, up u: F3, back b: F3, half: SIMD2<Float>, free f: Free = Free()) -> F3? {
        guard !points.isEmpty, f.isUsable, half.x > 0, half.y > 0 else { return nil }
        let p = points.map { F3(dotted($0, r), dotted($0, u), dotted($0, b)) }
        // Un point tient à droite si x − œil ≤ droite · demi · (recul − z) ; de même des trois autres côtés.
        func span(_ axis: Int, _ less: Float, _ more: Float, _ half: Float) -> (from: Float, to: Float, far: Float) {
            let high = p.map { $0[axis] + more * half * $0.z }.max() ?? 0, low = p.map { $0[axis] - less * half * $0.z }.min() ?? 0
            return (high, low, (high - low) / ((less + more) * half))
        }
        let x = span(0, f.left, f.right, half.x), y = span(1, f.bottom, f.top, half.y)
        let far = max(x.far, y.far, (p.map(\.z).max() ?? 0) + 0.3)
        // Sur l'axe qui a de la place, on se met au milieu de ce qui convient.
        let ex = (x.from - f.right * half.x * far + x.to + f.left * half.x * far) / 2, ey = (y.from - f.top * half.y * far + y.to + f.bottom * half.y * far) / 2
        return r * ex + u * ey + b * far
    }
    /// Les huit coins d'une boîte.
    public static func corners(_ low: F3, _ high: F3) -> [F3] {
        [low.x, high.x].flatMap { x in [low.y, high.y].flatMap { y in [low.z, high.z].map { F3(x, y, $0) } } }
    }
}

extension Dollhouse {
    /// Un pan de mur : dit s'il cache un point vu d'un autre.
    public struct Screen: Sendable, Equatable {
        var at: F3, out: F3, along: F3, from: Float, to: Float, low: Float, high: Float
        /// `margin` : on compte aussi les abords, car un meuble est plus large que son milieu.
        public func hides(_ target: F3, from eye: F3, margin: Float = 0.5) -> Bool {
            let whole = dotted(target - eye, out), part = dotted(at - eye, out)
            guard abs(whole) > 1e-5 else { return false }
            let t = part / whole
            guard t > 0, t < 1 else { return false }
            let p = eye + (target - eye) * t, x = dotted(p - at, along)
            return x > from - margin && x < to + margin && p.y > low - margin && p.y < high + margin
        }
    }
    /// Un seul meuble, l'avant vers l'œil, pour son image dans la liste.
    public init(_ m: FloorPlan.Model) {
        self.init(empty: ())
        let i = FloorPlan.Item(id: UUID(), room: UUID(), kind: m.kind, center: .zero, size: V2(m.width, m.depth), angle: 0, base: m.lift, height: m.height, storey: 0, style: m.style, isPlaced: true)
        take(Furniture(i, FloorPlan(scans: []), among: [i]).shape(), .furniture, 0, owner: i.id)
    }
}
