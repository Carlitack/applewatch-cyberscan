import Foundation

/// Plan du scan en cours, dessiné par la montre. Vu du dessus, en centimètres entiers : il part plusieurs fois par seconde et doit rester petit.
public struct SurveyChart: Codable, Sendable, Equatable {
    /// Un trait : départ et arrivée.
    public struct Line: Codable, Sendable, Equatable {
        public let x0: Int, y0: Int, x1: Int, y1: Int
        public init(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }
        public init(from d: any Decoder) throws {
            var c = try d.unkeyedContainer()
            x0 = try c.decode(Int.self); y0 = try c.decode(Int.self); x1 = try c.decode(Int.self); y1 = try c.decode(Int.self)
        }
        public func encode(to e: any Encoder) throws {
            var c = e.unkeyedContainer()
            for v in [x0, y0, x1, y1] { try c.encode(v) }
        }
    }
    /// Murs, ouvertures, et morceaux de mur pas encore vus.
    public var walls: [Line], openings: [Line], missing: [Line]
    /// Meubles : quatre coins chacun, x puis y.
    public var items: [[Int]]
    /// Carreaux de sol : déjà vus, et pas encore vus. Le milieu de chacun, x puis y.
    public var floor: [Int], gaps: [Int], tile: Int
    /// L'iPhone : sa place, et sa direction en degrés, 0 vers le haut du plan, 90 vers la droite.
    public var x: Int, y: Int, aim: Int
    /// Pour cent déjà vus. Vide tant que les murs ne sont pas connus.
    public var share: Int?
    public init(walls: [Line] = [], openings: [Line] = [], missing: [Line] = [], items: [[Int]] = [], floor: [Int] = [], gaps: [Int] = [], tile: Int = 25, x: Int = 0, y: Int = 0, aim: Int = 0, share: Int? = nil) {
        self.walls = walls; self.openings = openings; self.missing = missing; self.items = items; self.floor = floor; self.gaps = gaps; self.tile = tile
        self.x = x; self.y = y; self.aim = aim; self.share = share
    }
    /// Cercle qui contient tout : le plan tourne sans changer de taille. Trois mètres de large au moins.
    public var circle: (x: Double, y: Double, radius: Double) {
        var low = (x, y), high = (x, y)
        func add(_ a: Int, _ b: Int) { low = (min(low.0, a), min(low.1, b)); high = (max(high.0, a), max(high.1, b)) }
        for l in walls + openings { add(l.x0, l.y0); add(l.x1, l.y1) }
        for l in items + [floor, gaps] { for i in stride(from: 0, to: l.count - 1, by: 2) { add(l[i], l[i + 1]) } }
        let w = Double(high.0 - low.0), h = Double(high.1 - low.1)
        return (Double(low.0 + high.0) / 2, Double(low.1 + high.1) / 2, max(150, (w * w + h * h).squareRoot() / 2 + 20))
    }
}
