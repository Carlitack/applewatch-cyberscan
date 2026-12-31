import Foundation

extension FloorPlan {
    /// Sol et murs d'une pièce, tels que la personne les a choisis. Rien : l'app devine le sol et laisse les murs clairs.
    public struct Decor: Codable, Sendable, Equatable {
        public var floor: Dollhouse.Matter?, wall: Dollhouse.Matter?
        public init(floor: Dollhouse.Matter? = nil, wall: Dollhouse.Matter? = nil) { self.floor = floor; self.wall = wall }
        public var isEmpty: Bool { floor == nil && wall == nil }
    }
    public func decor(of room: UUID) -> Decor { edits.decors[room] ?? Decor() }
    /// Ce que la maquette dessine dans cette pièce.
    public func floor(of r: Room) -> Dollhouse.Matter { decor(of: r.id).floor ?? (Dollhouse.isWet(r, self) ? .tiles : .planks) }
    public func paint(of r: Room) -> Dollhouse.Matter { decor(of: r.id).wall ?? .wall }

    /// `floor` et `wall` : ce qui change ; le reste est gardé.
    public mutating func decorate(_ rooms: [UUID], floor: Dollhouse.Matter? = nil, wall: Dollhouse.Matter? = nil) {
        try? change { e, _ in for r in rooms { var d = e.decors[r] ?? Decor(); d.floor = floor ?? d.floor; d.wall = wall ?? d.wall; e.decors[r] = d } }
    }
    /// L'app choisit de nouveau.
    public mutating func undecorate(_ rooms: [UUID]) { try? change { e, _ in for r in rooms { e.decors[r] = nil } } }
}

extension Dollhouse.Matter {
    /// Dans l'ordre où l'écran les propose.
    public static let floors: [Self] = [.planks, .planksDark, .chevron, .tiles, .tilesGrey, .concrete, .carpet]
    public static let paints: [Self] = [.wall, .paintWhite, .paintSand, .paintClay, .paintBlue, .paintGrey]
    /// Nom d'un sol ou d'une peinture.
    public var title: String {
        switch self {
        case .planks: "Parquet clair"; case .planksDark: "Parquet foncé"; case .chevron: "Bâtons rompus"; case .tiles: "Carrelage clair"; case .tilesGrey: "Carrelage gris"
        case .concrete: "Béton ciré"; case .carpet: "Moquette"
        case .wall: "Blanc cassé"; case .paintWhite: "Blanc"; case .paintSand: "Sable"; case .paintClay: "Terre cuite"; case .paintBlue: "Bleu gris"; case .paintGrey: "Gris"
        default: rawValue
        }
    }
}
