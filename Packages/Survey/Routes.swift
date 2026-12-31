import Foundation

/// Trajets de câbles et de tuyaux, dessinés sur le plan d'un niveau.
extension FloorPlan {
    public struct Route: Codable, Sendable, Equatable, Identifiable {
        public enum Kind: String, Codable, Sendable, CaseIterable {
            case electricity, data, cold, hot, drain, heating, gas, air
            public var title: String {
                switch self {
                case .electricity: "Électricité"; case .data: "Réseau et téléphone"; case .cold: "Eau froide"; case .hot: "Eau chaude"
                case .drain: "Évacuation"; case .heating: "Chauffage"; case .gas: "Gaz"; case .air: "Ventilation"
                }
            }
            /// Passe d'habitude au plafond plutôt qu'au sol.
            public var isHigh: Bool { self == .electricity || self == .data || self == .air }
        }
        struct Stop: Codable, Sendable, Equatable {
            /// Place dans le plan non corrigé, et équipement desservi : le trajet le suit s'il bouge.
            var spot: V2, fixture: UUID? = nil
        }
        public var id: UUID, kind: Kind, storey: Int
        var stops: [Stop]
        /// Hauteur du passage, du sol à l'axe.
        public var height: Double
        public var note = ""
    }
    /// Longueur d'un trajet : à l'horizontale, et les montées et descentes vers les équipements.
    public struct Run: Sendable, Equatable {
        public var flat: Double, vertical: Double
        public var total: Double { flat + vertical }
    }
    /// Total par sorte de trajet, avec les chutes.
    public struct Supply: Sendable, Equatable, Identifiable {
        public var id: Route.Kind { kind }
        public var kind: Route.Kind, count: Int, length: Double
        /// Coupes, raccords et boucles : un dixième de plus.
        public var ordered: Double { length * 1.1 }
    }

    public var routes: [Route] { edits.routes }
    /// Coins d'un trajet, sur le plan affiché.
    public func path(of r: Route) -> [V2] {
        let k = scale
        return r.stops.map { s in fixtures.first { $0.id == s.fixture }?.position ?? s.spot * k }
    }
    public func run(of r: Route) -> Run {
        let p = path(of: r), flat = zip(p, p.dropFirst()).reduce(0) { $0 + norm($1.1 - $1.0) }
        let vertical = r.stops.enumerated().reduce(0.0) { sum, s in
            guard let f = fixtures.first(where: { $0.id == s.element.fixture }) else { return sum }
            // En chemin, on descend à l'équipement et on remonte.
            return sum + abs(f.height - r.height) * (s.offset == 0 || s.offset == r.stops.count - 1 ? 1 : 2)
        }
        return Run(flat: flat, vertical: vertical)
    }
    public var supplies: [Supply] {
        Route.Kind.allCases.compactMap { k in
            let own = routes.filter { $0.kind == k }
            return own.isEmpty ? nil : Supply(kind: k, count: own.count, length: own.reduce(0) { $0 + run(of: $1).total })
        }
    }
    /// D'où vient ce trajet, et où il va : « Tableau électrique → Prise ».
    public func title(route r: Route) -> String {
        let ends = [r.stops.first, r.stops.last].map { s in fixtures.first { $0.id == s?.fixture }?.kind.title }
        guard ends.contains(where: { $0 != nil }) else { return r.kind.title }
        return "\(r.kind.title) : " + ends.map { $0 ?? "point libre" }.joined(separator: " → ")
    }

    /// Dessine un trajet. Un coin posé tout près d'un équipement s'y accroche ; à quelques degrés près, les segments se mettent d'équerre.
    @discardableResult
    public mutating func lay(_ kind: Route.Kind, along line: [V2], storey: Int, reach: Double = 0.25) -> UUID? {
        guard line.count > 1, line.count < 200, let base = rooms.first(where: { $0.storey == storey }) else { return nil }
        let k = scale
        var p = line, stops: [Route.Stop] = []
        for i in p.indices {
            let near = fixtures.filter { $0.storey == storey }.min { norm($0.position - p[i]) < norm($1.position - p[i]) }.flatMap { norm($0.position - p[i]) < reach ? $0 : nil }
            if let near { p[i] = near.position } else if i > 0 { p[i] = Self.square(p[i], after: p[i - 1]) }
            stops.append(Route.Stop(spot: p[i] / k, fixture: near?.id))
        }
        guard zip(p, p.dropFirst()).contains(where: { norm($1 - $0) > 0.05 }) else { return nil }
        let top = rooms.first { $0.storey == storey && Polygon.contains($0.outline, p[0]) }?.height ?? base.height
        let r = Route(id: UUID(), kind: kind, storey: storey, stops: stops, height: kind.isHigh ? top : 0)
        try? change { e, _ in e.routes.append(r) }
        return r.id
    }
    /// Le plan est déjà parallèle à ses murs : à 8° près, un segment suit l'un de ses deux sens.
    static func square(_ p: V2, after q: V2) -> V2 {
        let d = p - q, least = tan(8 * Double.pi / 180)
        if abs(d.y) < abs(d.x) * least { return V2(p.x, q.y) }
        if abs(d.x) < abs(d.y) * least { return V2(q.x, p.y) }
        return p
    }
    public mutating func set(route: UUID, height: Double? = nil, note: String? = nil, kind: Route.Kind? = nil) {
        try? change { e, _ in
            guard let i = e.routes.firstIndex(where: { $0.id == route }) else { return }
            if let height, height >= 0, height < 20 { e.routes[i].height = height }
            if let note { e.routes[i].note = String(note.prefix(80)) }
            if let kind { e.routes[i].kind = kind }
        }
    }
    public mutating func remove(route: UUID) { try? change { e, _ in e.routes.removeAll { $0.id == route } } }
    /// Le trajet sous le doigt.
    public func route(at p: V2, storey: Int, reach: Double) -> UUID? {
        routes.filter { $0.storey == storey }.map { r -> (UUID, Double) in
            let c = path(of: r)
            return (r.id, zip(c, c.dropFirst()).map { a, b -> Double in
                let d = b - a, l = dotted(d, d), t = l > 0 ? min(1, max(0, dotted(p - a, d) / l)) : 0
                return norm(p - a - d * t)
            }.min() ?? .infinity)
        }.filter { $0.1 < reach }.min { $0.1 < $1.1 }?.0
    }
}
