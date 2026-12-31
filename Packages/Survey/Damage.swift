import Foundation

/// Dégât relevé sur la maquette. Une tache se compte en surface, une fissure en longueur.
public enum Damage: String, Codable, Sendable, CaseIterable {
    case damp, mould, crack, flaking, broken
    public var title: String {
        switch self { case .damp: "Humidité"; case .mould: "Moisissure"; case .crack: "Fissure"; case .flaking: "Peinture abîmée"; case .broken: "À remplacer" }
    }
    public var symbol: String {
        switch self { case .damp: "drop"; case .mould: "allergens"; case .crack: "scribble.variable"; case .flaking: "paintbrush"; case .broken: "hammer" }
    }
    public var isLine: Bool { self == .crack }
}

/// Mesure posée sur la maquette et gardée avec le plan. Avec un dégât, elle dit où il est et quelle place il prend.
public struct KeptRuler: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, name: String, points: [V3], isClosed: Bool, storey: Int?
    public var damage: Damage?
    public init(id: UUID = UUID(), name: String, ruler: Ruler, storey: Int?, damage: Damage? = nil) {
        self.id = id; self.name = name; points = ruler.points; self.storey = storey; self.damage = damage
        // Une tache a un contour ; une fissure va d'un bout à l'autre.
        isClosed = damage.map { !$0.isLine && ruler.points.count > 2 } ?? ruler.isClosed
    }
    public var ruler: Ruler { Ruler(points, isClosed: isClosed) }
    public var value: String {
        guard let a = ruler.area else { return Units.metres(ruler.length) }
        return damage == nil ? Units.squareMetres(a) : Units.number(a, 2) + " m²"
    }
    /// Un dégât qui a une surface demande au moins trois points.
    public static func damages(for r: Ruler) -> [Damage] { Damage.allCases.filter { r.points.count > ($0.isLine ? 1 : 2) } }
    /// Premier nom libre : « Humidité 2 » après « Humidité 1 ».
    public static func name(_ start: String, among kept: [KeptRuler]) -> String {
        let used = Set(kept.map(\.name))
        return (1...).lazy.map { "\(start) \($0)" }.first { !used.contains($0) } ?? start
    }
}

extension Ruler {
    /// Contour refermé découpé en triangles, trois points à la suite, pour le colorier. Au mur comme au sol : on découpe face à lui.
    public var triangles: [V3] {
        guard isClosed, let o = points.first else { return [] }
        let n = zip(points, points.dropFirst()).reduce(V3.zero) { $0 + cross($1.0 - o, $1.1 - o) }, a = V3(abs(n.x), abs(n.y), abs(n.z))
        guard norm(n) > 1e-6 else { return [] }
        func flat(_ p: V3) -> V2 { a.y >= a.x && a.y >= a.z ? V2(p.x, p.z) : a.x >= a.z ? V2(p.y, p.z) : V2(p.x, p.y) }
        let back = Dictionary(points.map { (flat($0), $0) }, uniquingKeysWith: { f, _ in f })
        return Polygon.triangles(points.map(flat)).flatMap { t in [t.0, t.1, t.2].compactMap { back[$0] } }
    }
}

extension FloorPlan {
    /// Pièce d'une mesure gardée. Un point posé sur un mur est au bord du contour : la plus proche, à moins de quarante centimètres.
    public func room(of k: KeptRuler) -> Room? {
        guard !k.points.isEmpty else { return nil }
        let m = k.points.reduce(V3.zero, +) / Double(k.points.count), q = V2(m.x, m.z)
        func gap(_ r: Room) -> Double {
            let height = max(0, r.base - m.y, m.y - r.base - r.height)
            guard !Polygon.contains(r.outline, q) else { return height }
            let side = r.outline.indices.map { i -> Double in
                let a = r.outline[i], d = r.outline[(i + 1) % r.outline.count] - a, l = dotted(d, d)
                return norm(q - a - d * (l > 0 ? min(1, max(0, dotted(q - a, d) / l)) : 0))
            }
            return height + (side.min() ?? .infinity)
        }
        return rooms.filter { k.storey == nil || $0.storey == k.storey }.map { ($0, gap($0)) }.filter { $0.1 < 0.4 }.min { $0.1 < $1.1 }?.0
    }
}
