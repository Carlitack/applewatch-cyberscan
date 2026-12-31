import Foundation

/// Estimation de travaux d'après les surfaces relevées. Les prix sont ceux que la personne écrit : l'app n'en propose aucun.
public struct Quote: Codable, Sendable, Equatable {
    public enum Unit: String, Codable, Sendable, CaseIterable {
        case floor, walls, ceiling, skirting, doors, windows, rooms, damaged, cracks, fixed
        public var title: String {
            switch self {
            case .floor: "m² de sol"; case .walls: "m² de murs"; case .ceiling: "m² de plafond"; case .skirting: "m de plinthe"
            case .doors: "par porte"; case .windows: "par fenêtre"; case .rooms: "par pièce"; case .fixed: "forfait"
            case .damaged: "m² abîmés"; case .cracks: "m de fissure"
            }
        }
    }
    public struct Line: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID, title: String, unit: Unit
        /// Prix d'une unité, hors taxes. Zéro : la ligne n'est pas comptée.
        public var price: Double
        /// Une seule pièce, ou tout le bâtiment.
        public var room: UUID?
        public init(id: UUID = UUID(), title: String, unit: Unit, price: Double = 0, room: UUID? = nil) { self.id = id; self.title = title; self.unit = unit; self.price = price; self.room = room }
    }
    public struct Row: Sendable, Equatable, Identifiable {
        public var id: UUID, title: String, place: String?, unit: Unit, quantity: Double, price: Double
        public var total: Double { Quote.cents(quantity * price) }
        public var amount: String {
            switch unit {
            case .floor, .walls, .ceiling: Units.squareMetres(quantity); case .skirting: Units.number(quantity, 1) + " m"; case .doors, .windows, .rooms: "\(Int(quantity))"; case .fixed: "1"
            case .damaged: Units.number(quantity, 2) + " m²"; case .cracks: Units.metres(quantity)
            }
        }
    }
    public var lines: [Line]
    /// Taxe en pour cent, choisie par la personne.
    public var tax = 0.0
    public init(lines: [Line] = Quote.start) { self.lines = lines }
    /// Toujours les mêmes lignes : refaites à chaque lecture, elles changeraient d'identité et le premier prix écrit ne retrouverait pas la sienne.
    public static let start = [Line(title: "Peinture des murs", unit: .walls), Line(title: "Peinture du plafond", unit: .ceiling), Line(title: "Revêtement du sol", unit: .floor), Line(title: "Plinthes", unit: .skirting)]
    /// Mêmes lignes et mêmes prix pour un autre bâtiment : ses pièces ne sont pas les mêmes.
    public var asList: Quote { var q = self; for i in q.lines.indices { q.lines[i].room = nil }; return q }

    /// `kept` : les dégâts relevés sur la maquette.
    public func quantity(_ l: Line, on plan: FloorPlan, _ kept: [KeptRuler] = []) -> Double {
        let t = plan.takeoffs.filter { l.room == nil || $0.id == l.room }
        func holes(_ k: FloorPlan.Opening.Kind) -> Double {
            // Une porte entre deux pièces n'est comptée qu'une fois sur l'ensemble.
            Double(l.room.map { r in plan.openings.filter { $0.room == r && $0.kind == k }.count } ?? plan.holeRows.filter { $0.kind == k }.count)
        }
        func hurt(_ isLine: Bool) -> [Ruler] {
            kept.filter { k in k.damage.map { $0.isLine == isLine } == true && (l.room == nil || plan.room(of: k)?.id == l.room) }.map(\.ruler)
        }
        return switch l.unit {
        case .floor: t.reduce(0) { $0 + $1.floor }
        case .walls: t.reduce(0) { $0 + $1.walls }
        case .ceiling: t.reduce(0) { $0 + $1.ceiling }
        case .skirting: t.reduce(0) { $0 + $1.skirting }
        case .doors: holes(.door)
        case .windows: holes(.window)
        case .rooms: Double(t.count)
        case .damaged: hurt(false).reduce(0) { $0 + ($1.area ?? 0) }
        case .cracks: hurt(true).reduce(0) { $0 + $1.length }
        case .fixed: 1
        }
    }
    public func quantity(_ l: Line, on b: Building) -> Double { quantity(l, on: b.plan, b.rulers ?? []) }
    /// Ce qui a un prix, dans l'ordre écrit. Une quantité est arrondie comme elle est montrée : le total se refait à la main.
    public func rows(_ plan: FloorPlan, _ kept: [KeptRuler] = []) -> [Row] {
        lines.compactMap { l in
            // La pièce a pu être effacée depuis.
            if let r = l.room, !plan.rooms.contains(where: { $0.id == r }) { return nil }
            // Une tache est petite : au centième, pas au dixième.
            let step = l.unit == .damaged || l.unit == .cracks ? 100.0 : 10, q = (quantity(l, on: plan, kept) * step).rounded() / step
            guard l.price > 0, l.price.isFinite, q > 0 else { return nil }
            return Row(id: l.id, title: l.title, place: l.room.flatMap { r in plan.rooms.first { $0.id == r }?.name }, unit: l.unit, quantity: q, price: l.price)
        }
    }
    public func totals(_ plan: FloorPlan, _ kept: [KeptRuler] = []) -> (net: Double, tax: Double, all: Double) {
        let n = Self.cents(rows(plan, kept).reduce(0) { $0 + $1.total }), t = Self.cents(n * max(0, tax) / 100)
        return (n, t, Self.cents(n + t))
    }
    public func rows(_ b: Building) -> [Row] { rows(b.plan, b.rulers ?? []) }
    public func totals(_ b: Building) -> (net: Double, tax: Double, all: Double) { totals(b.plan, b.rulers ?? []) }
    static func cents(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}

extension Units {
    /// Montant écrit à la main : « 1 250,50 », « 12.5 €». Vide : zéro. Sans valeur si ce n'est pas un nombre.
    public static func amount(_ text: String) -> Double? {
        let t = text.filter { !$0.isWhitespace && $0 != "€" }.replacingOccurrences(of: ",", with: ".")
        if t.isEmpty { return 0 }
        guard t.allSatisfy({ $0 == "." || ($0.isASCII && $0.isNumber) }), let v = Double(t), v <= 1_000_000 else { return nil }
        return v
    }
    /// 1 234,50 €
    public static func euros(_ v: Double) -> String {
        let c = Int((abs(v) * 100).rounded()), whole = String(c / 100)
        var out = ""
        for (i, d) in whole.enumerated() { if i > 0, (whole.count - i) % 3 == 0 { out += "\u{202F}" }; out.append(d) }
        return (v < 0 && c > 0 ? "−" : "") + out + "," + (c % 100 < 10 ? "0" : "") + "\(c % 100) €"
    }
}
