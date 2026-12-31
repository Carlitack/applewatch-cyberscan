import Foundation

/// Métré : ce qu'il faut savoir d'une pièce pour chiffrer des travaux.
public struct Takeoff: Sendable, Equatable, Identifiable {
    public var id: UUID, name: String, storey: Int
    /// Mètres carrés. Le plafond compte ses pentes si elles ont été relevées ; sinon il est supposé plat.
    public var floor: Double, ceiling: Double, gross: Double, holes: Double
    /// Mètres : plinthes sans les portes ni les passages, tour du plafond.
    public var skirting: Double, coving: Double
    public var height: Double, volume: Double
    public var isComplete: Bool
    /// Sol sous moins de 1,80 m de plafond.
    public var low = 0.0, isSloped = false
    /// Murs, ouvertures déduites.
    public var walls: Double { max(0, gross - holes) }
}

/// Une porte ou une fenêtre du tableau. Vue de deux pièces, elle n'y est qu'une fois.
public struct HoleRow: Sendable, Equatable, Identifiable {
    public var id: UUID, mark: String, kind: FloorPlan.Opening.Kind, rooms: [String], storey: Int
    /// Largeur, hauteur, et hauteur du bas au-dessus du sol.
    public var width: Double, height: Double, sill: Double, margin: Double?
    public var area: Double { width * height }
}

extension FloorPlan {
    public var takeoffs: [Takeoff] {
        rooms.map { r in
            let own = walls(of: r.id), heights = Dictionary(own.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), cuts = openings.filter { $0.room == r.id }
            let holes = cuts.reduce(0.0) { sum, o in
                guard let w = o.wall.flatMap({ heights[$0] }) else { return sum + o.width * o.height }
                return sum + o.width * max(0, min(o.base + o.height, w.base + w.height) - max(o.base, w.base))
            }
            // Une plinthe s'arrête aux ouvertures qui touchent le sol.
            let doors = cuts.filter { $0.kind != .window && $0.base - r.base < 0.15 }.reduce(0) { $0 + $1.width }
            return Takeoff(id: r.id, name: r.name, storey: r.storey, floor: r.area, ceiling: headroom(of: r.id)?.surface ?? r.area, gross: own.reduce(0) { $0 + $1.length * meanHeight(of: $1) }, holes: holes,
                           skirting: max(0, r.perimeter - doors), coving: r.perimeter, height: r.height, volume: volume(of: r), isComplete: r.isComplete, low: headroom(of: r.id)?.low ?? 0, isSloped: headroom(of: r.id) != nil)
        }
    }

    /// Portes, puis fenêtres, puis passages, numérotés pièce après pièce : P1, F1, O1.
    public var holeRows: [HoleRow] {
        var seen: Set<UUID> = [], counts: [Opening.Kind: Int] = [:], out: [HoleRow] = []
        for r in rooms { for o in openings where o.room == r.id && !seen.contains(o.id) {
            seen.insert(o.id)
            var names = [r.name]
            if let other = counterpart(of: o.id), !seen.contains(other), let q = openings.first(where: { $0.id == other }), let room = rooms.first(where: { $0.id == q.room }) { seen.insert(other); names.append(room.name) }
            counts[o.kind, default: 0] += 1
            let letter = switch o.kind { case .door: "P"; case .window: "F"; case .opening: "O" }
            out.append(HoleRow(id: o.id, mark: letter + "\(counts[o.kind]!)", kind: o.kind, rooms: names, storey: o.storey, width: o.width, height: o.height, sill: max(0, o.base - r.base), margin: isEdited(o.id) ? nil : margin(opening: o)))
        } }
        return Opening.Kind.allCases.flatMap { k in out.filter { $0.kind == k } }
    }

    /// Mur vu de la pièce, de face : tout est compté depuis son coin gauche et son pied.
    public struct Front: Sendable, Equatable {
        public struct Hole: Sendable, Equatable { public var id: UUID, kind: Opening.Kind, low: V2, high: V2 }
        public struct Mark: Sendable, Equatable { public var id: UUID, kind: Fixture.Kind, at: V2 }
        public var size: V2, holes: [Hole], marks: [Mark]
        /// Coupes de bas en haut et de gauche à droite, pour les lignes de cotes. Deux repères à moins d'un centimètre n'en font qu'un.
        public var columns: [Double] { Self.steps([0, size.x] + holes.flatMap { [$0.low.x, $0.high.x] }, size.x) }
        private static func steps(_ v: [Double], _ end: Double) -> [Double] {
            var out: [Double] = []
            for x in v.map({ min(max(0, $0), end) }).sorted() where x - (out.last ?? -1) > 0.01 { out.append(x) }
            return out
        }
    }
    public func front(of wall: UUID) -> Front? {
        guard let w = walls.first(where: { $0.id == wall }), w.length > 0, let out = outward(wall) else { return nil }
        // Face au mur, la droite.
        let right = V2(-out.y, out.x), middle = (w.start + w.end) / 2
        func place(_ p: V2) -> Double { dotted(p - middle, right) + w.length / 2 }
        return Front(size: V2(w.length, w.height), holes: openings.filter { $0.wall == wall }.map { o in
            let a = place(o.start), b = place(o.end), foot = o.base - w.base
            return Front.Hole(id: o.id, kind: o.kind, low: V2(min(a, b), foot), high: V2(max(a, b), foot + o.height))
        }.sorted { $0.low.x < $1.low.x }, marks: fixtures.filter { $0.wall == wall }.map { Front.Mark(id: $0.id, kind: $0.kind, at: V2(place($0.position), $0.height)) }.sorted { $0.at.x < $1.at.x })
    }
}

/// Fournitures à prévoir. Les réglages sont ceux écrits sur un pot de peinture ou un paquet de parquet.
public struct Works: Codable, Sendable, Equatable {
    /// Couches de peinture, et mètres carrés couverts par un litre.
    public var coats = 2, coverage = 10.0
    /// Chutes en plus, en pour cent, surface d'un paquet de revêtement et longueur d'une plinthe.
    public var waste = 10.0, pack = 2.0, bar = 2.4
    public init() {}

    public struct Supply: Sendable, Equatable, Identifiable { public var title: String, value: String, detail: String; public var id: String { title } }
    public func supplies(_ t: [Takeoff]) -> [Supply] {
        let walls = t.reduce(0) { $0 + $1.walls }, ceiling = t.reduce(0) { $0 + $1.ceiling }, floor = t.reduce(0) { $0 + $1.floor } * (1 + waste / 100), skirting = t.reduce(0) { $0 + $1.skirting } * (1 + waste / 100)
        func litres(_ area: Double) -> String { "\(Self.up(area * Double(coats) / max(coverage, 0.1))) L" }
        func many(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n > 1 ? "s" : "")" }
        let coat = many(coats, "couche")
        return [
            Supply(title: "Peinture des murs", value: litres(walls), detail: "\(Units.squareMetres(walls)), \(coat)"),
            Supply(title: "Peinture du plafond", value: litres(ceiling), detail: "\(Units.squareMetres(ceiling)), \(coat)"),
            Supply(title: "Revêtement du sol", value: many(Self.up(floor / max(pack, 0.01)), "paquet"), detail: "\(Units.squareMetres(floor)), chutes comprises"),
            Supply(title: "Plinthes", value: many(Self.up(skirting / max(bar, 0.1)), "barre"), detail: "\(Units.metres(skirting)), chutes comprises"),
        ]
    }
    /// On n'achète pas 3,2 pots ; 3,0000001 vient d'un arrondi.
    private static func up(_ v: Double) -> Int { Int((v - 1e-6).rounded(.up)) }
}
