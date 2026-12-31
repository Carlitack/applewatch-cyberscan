import Foundation

extension FloorPlan {
    /// Meuble ajouté, déplacé ou remplacé à la main. Le relevé d'origine n'est jamais touché.
    public struct Placing: Codable, Sendable, Equatable {
        var kind: Item.Kind, style: Item.Style?, room: UUID
        /// Milieu, dans le plan non corrigé par l'échelle.
        var spot: V2, size: V2, height: Double
        /// Du sol de la pièce au bas du meuble.
        var lift: Double, angle: Double
    }

    /// Modèle à poser, avec des dimensions courantes à corriger sur place.
    public struct Model: Sendable, Identifiable, Hashable {
        public enum Family: String, CaseIterable, Sendable { case living = "Salon", eating = "Repas", sleeping = "Chambre et bureau", kitchen = "Cuisine", water = "Salle de bains" }
        public var id: String { title }
        public var title: String, family: Family, kind: Item.Kind, style: Item.Style? = nil, width: Double, depth: Double, height: Double, lift = 0.0
        public static let all: [Model] = [
            Model(title: "Canapé", family: .living, kind: .sofa, width: 2.1, depth: 0.92, height: 0.82), Model(title: "Canapé d'angle", family: .living, kind: .sofa, style: .cornerSofa, width: 2.6, depth: 1.7, height: 0.82),
            Model(title: "Fauteuil", family: .living, kind: .chair, style: .armchair, width: 0.8, depth: 0.8, height: 0.85), Model(title: "Table basse", family: .living, kind: .table, style: .coffee, width: 1.1, depth: 0.6, height: 0.4),
            Model(title: "Meuble télé", family: .living, kind: .storage, style: .cabinet, width: 1.6, depth: 0.42, height: 0.5), Model(title: "Télévision", family: .living, kind: .television, width: 1.25, depth: 0.08, height: 0.72, lift: 0.9),
            Model(title: "Étagère", family: .living, kind: .storage, style: .shelf, width: 0.9, depth: 0.3, height: 2), Model(title: "Buffet", family: .living, kind: .storage, style: .cabinet, width: 1.6, depth: 0.45, height: 0.85),
            Model(title: "Cheminée", family: .living, kind: .fireplace, width: 1.2, depth: 0.4, height: 1.1),
            Model(title: "Table", family: .eating, kind: .table, width: 1.6, depth: 0.9, height: 0.75), Model(title: "Table ronde", family: .eating, kind: .table, style: .roundTable, width: 1.1, depth: 1.1, height: 0.75),
            Model(title: "Chaise", family: .eating, kind: .chair, width: 0.45, depth: 0.5, height: 0.88), Model(title: "Tabouret", family: .eating, kind: .chair, style: .stool, width: 0.4, depth: 0.4, height: 0.65),
            Model(title: "Lit double", family: .sleeping, kind: .bed, width: 1.6, depth: 2.05, height: 1), Model(title: "Lit simple", family: .sleeping, kind: .bed, width: 0.95, depth: 2.05, height: 1),
            Model(title: "Table de nuit", family: .sleeping, kind: .storage, style: .cabinet, width: 0.45, depth: 0.4, height: 0.5), Model(title: "Armoire", family: .sleeping, kind: .storage, style: .cabinet, width: 1.6, depth: 0.6, height: 2.2),
            Model(title: "Commode", family: .sleeping, kind: .storage, style: .cabinet, width: 1, depth: 0.48, height: 0.85), Model(title: "Bureau", family: .sleeping, kind: .table, width: 1.4, depth: 0.7, height: 0.74),
            Model(title: "Chaise de bureau", family: .sleeping, kind: .chair, style: .swivel, width: 0.62, depth: 0.62, height: 1),
            Model(title: "Meuble bas", family: .kitchen, kind: .storage, style: .cabinet, width: 0.6, depth: 0.6, height: 0.9), Model(title: "Meuble haut", family: .kitchen, kind: .storage, style: .cabinet, width: 0.6, depth: 0.35, height: 0.7, lift: 1.45),
            Model(title: "Réfrigérateur", family: .kitchen, kind: .refrigerator, width: 0.6, depth: 0.65, height: 1.85), Model(title: "Four", family: .kitchen, kind: .oven, width: 0.6, depth: 0.6, height: 0.9),
            Model(title: "Plaques", family: .kitchen, kind: .stove, width: 0.58, depth: 0.5, height: 0.06, lift: 0.87), Model(title: "Lave-vaisselle", family: .kitchen, kind: .dishwasher, width: 0.6, depth: 0.6, height: 0.9),
            Model(title: "Évier", family: .kitchen, kind: .sink, width: 0.8, depth: 0.5, height: 0.2, lift: 0.7),
            Model(title: "Lavabo", family: .water, kind: .sink, width: 0.8, depth: 0.48, height: 0.86), Model(title: "WC", family: .water, kind: .toilet, width: 0.38, depth: 0.66, height: 0.8),
            Model(title: "Baignoire", family: .water, kind: .bathtub, width: 1.7, depth: 0.72, height: 0.56), Model(title: "Lave-linge", family: .water, kind: .washer, width: 0.6, depth: 0.6, height: 0.85),
        ]
    }

    /// Ce que l'on lit sous un meuble : son nom précis si l'iPhone l'a reconnu.
    public func title(of i: Item) -> String {
        switch i.style {
        case .armchair: "Fauteuil"; case .stool: "Tabouret"; case .swivel: "Chaise de bureau"; case .cornerSofa: "Canapé d'angle"; case .shelf: "Étagère"
        case .roundTable: "Table ronde"; case .coffee: "Table basse"; case .cabinet, .singleSofa, .cornerTable, nil: isBasin(i) ? "Lavabo" : i.kind.title
        }
    }
    /// L'iPhone reconnaît un évier sans dire de quelle sorte : avec une baignoire ou des toilettes, et rien pour cuisiner, c'est un lavabo.
    func isBasin(_ i: Item) -> Bool {
        guard i.kind == .sink, let r = rooms.first(where: { $0.id == i.room }) else { return false }
        let n = r.name.lowercased(), near = items.filter { $0.room == r.id }.map(\.kind)
        if n.contains("cuisine") || near.contains(where: { [.stove, .oven, .dishwasher, .refrigerator].contains($0) }) { return false }
        return ["bain", "wc", "toilette", "douche"].contains(where: n.contains) || near.contains(.bathtub) || near.contains(.toilet)
    }
    public func isPlaced(_ item: UUID) -> Bool { edits.placed[item] != nil }

    /// Pose un modèle là où l'on a touché, le dos au mur le plus proche si c'est sa place habituelle.
    @discardableResult
    public mutating func add(_ m: Model, at p: V2, storey: Int) -> UUID? {
        guard let r = rooms.first(where: { $0.storey == storey && Polygon.contains($0.outline, p) }) else { return nil }
        var i = Item(id: UUID(), room: r.id, kind: m.kind, center: p, size: V2(m.width, m.depth), angle: 0, base: r.base + m.lift, height: m.height, storey: storey, style: m.style)
        let isFree: Set<Item.Kind> = [.table, .chair, .stairs, .other]
        if !isFree.contains(m.kind), let near = walls.filter({ $0.room == r.id && $0.length > m.width * 0.6 }).min(by: { Self.gap(p, $0) < Self.gap(p, $1) }), let out = outward(near.id) {
            // L'avant regarde la pièce, à l'opposé du mur.
            i.angle = atan2(out.x, -out.y)
            let u = (near.end - near.start) / near.length, at = min(near.length - m.width / 2, max(m.width / 2, dotted(p - near.start, u)))
            i.center = near.start + u * at - out * (m.depth / 2)
        }
        put(i)
        return i.id
    }
    /// Déplace un meuble. Près d'un mur, il s'y colle.
    public mutating func move(item id: UUID, to p: V2) {
        guard var i = items.first(where: { $0.id == id }) else { return }
        i = Furniture.settled(i, self)
        guard let r = rooms.first(where: { $0.storey == i.storey && Polygon.contains($0.outline, p) }) else { return }
        i.base += r.base - (rooms.first { $0.id == i.room }?.base ?? r.base)
        i.room = r.id; i.center = p
        put(flush(i))
    }
    /// Tourne un meuble, en radians, dans le sens des aiguilles d'une montre vu du dessus.
    public mutating func turn(item id: UUID, by a: Double) {
        guard var i = items.first(where: { $0.id == id }) else { return }
        i = Furniture.settled(i, self)
        i.angle = remainder(i.angle + a, 2 * .pi)
        put(flush(i))
    }
    /// Corrige les dimensions. Le dos reste en place.
    public mutating func resize(item id: UUID, width: Double? = nil, depth: Double? = nil, height: Double? = nil) throws {
        guard var i = items.first(where: { $0.id == id }) else { return }
        let w = width ?? 1, d = depth ?? 1, h = height ?? 1
        guard min(w, d, h) >= 0.03, max(w, d, h) <= 12 else { throw EditError.doesNotFit }
        i = Furniture.settled(i, self)
        if let depth { i.center += V2(-sin(i.angle), cos(i.angle)) * ((depth - i.size.y) / 2); i.size.y = depth }
        if let width { i.size.x = width }
        if let height { i.height = height }
        put(i)
    }
    /// Autre type, mêmes dimensions : le scan a pris un buffet pour un canapé.
    public mutating func replace(item id: UUID, with m: Model) {
        guard var i = items.first(where: { $0.id == id }) else { return }
        i = Furniture.settled(i, self)
        i.kind = m.kind; i.style = m.style
        put(i)
    }

    private mutating func put(_ i: Item) {
        let floor = rooms.first { $0.id == i.room }?.base ?? i.base
        let p = Placing(kind: i.kind, style: i.style, room: i.room, spot: i.center / scale, size: i.size, height: i.height, lift: i.base - floor, angle: i.angle)
        try? change { e, _ in e.placed[i.id] = p; e.removed.remove(i.id) }
    }
    /// Un bord à moins de 12 cm d'un mur le touche, et rien ne le traverse.
    private func flush(_ item: Item) -> Item {
        var i = item
        for w in walls where w.room == i.room && w.length > 0.1 && !w.isCurved {
            guard let out = outward(w.id) else { continue }
            let u = (w.end - w.start) / w.length, x = V2(cos(i.angle), sin(i.angle)), z = V2(-x.y, x.x)
            let reach = abs(dotted(x, out)) * i.size.x / 2 + abs(dotted(z, out)) * i.size.y / 2, half = abs(dotted(x, u)) * i.size.x / 2 + abs(dotted(z, u)) * i.size.y / 2, along = dotted(i.center - w.start, u)
            guard along + half > 0.02, along - half < w.length - 0.02 else { continue }
            let gap = dotted(w.start - i.center, out) - reach
            if gap < 0.12, gap > -reach { i.center += out * gap }
        }
        return i
    }
}

extension Site {
    /// Les meubles corrigés à la main remplacent ceux du scan, dans la pièce où ils sont.
    static func furnish(_ shape: inout Shape, _ e: FloorPlan.Edits, scale: Double) {
        for (id, p) in e.placed.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let c = p.spot * scale, storey = shape.rooms.first { $0.id == p.room }?.storey
            // Une cloison ajoutée depuis a pu partager la pièce.
            guard let r = shape.rooms.first(where: { $0.storey == (storey ?? $0.storey) && Polygon.contains($0.outline, c) }) ?? shape.rooms.first(where: { $0.id == p.room }) else { continue }
            let i = FloorPlan.Item(id: id, room: r.id, kind: p.kind, center: c, size: p.size, angle: p.angle, base: r.base + p.lift, height: p.height, storey: r.storey, style: p.style, isPlaced: true)
            if let k = shape.items.firstIndex(where: { $0.id == id }) { shape.items[k] = i } else { shape.items.append(i) }
        }
    }
}

/// Mesure point par point : longueur de la ligne, et surface une fois refermée.
public struct Ruler: Sendable, Equatable {
    public private(set) var points: [V3] = []
    public private(set) var isClosed = false
    public init() {}
    public init(_ points: [V3], isClosed: Bool) { self.points = points; self.isClosed = isClosed && points.count > 2 }
    public mutating func add(_ p: V3) {
        guard !isClosed else { return }
        if points.count > 2, let f = points.first, norm(p - f) < 0.02 { isClosed = true; return }
        if let l = points.last, norm(p - l) < 0.005 { return }
        points.append(p)
    }
    public mutating func close() { if points.count > 2 { isClosed = true } }
    public mutating func undo() { if isClosed { isClosed = false } else { _ = points.popLast() } }
    public var legs: [(from: V3, to: V3, length: Double)] {
        let p = isClosed ? points + points.prefix(1) : points
        return zip(p, p.dropFirst()).map { ($0, $1, norm($1 - $0)) }
    }
    public var length: Double { legs.reduce(0) { $0 + $1.length } }
    /// Surface du contour refermé, même penché.
    public var area: Double? {
        guard isClosed, let o = points.first else { return nil }
        return norm(zip(points, points.dropFirst()).reduce(V3.zero) { $0 + cross($1.0 - o, $1.1 - o) }) / 2
    }
}

extension FloorPlan {
    /// Usage d'une pièce, d'après son nom puis ses meubles.
    public enum Use: Sendable, CaseIterable { case living, sleeping, kitchen, water, other }
    public func use(of r: Room) -> Use {
        let n = r.name.lowercased()
        func says(_ w: String...) -> Bool { w.contains { n.contains($0) } }
        if says("cuisine") { return .kitchen }
        if says("bain", "wc", "toilette", "douche", "buanderie") { return .water }
        if says("chambre") { return .sleeping }
        if says("salon", "séjour", "manger", "bureau") { return .living }
        let kinds = Set(items.filter { $0.room == r.id }.map(\.kind))
        if !kinds.isDisjoint(with: [.toilet, .bathtub]) { return .water }
        if !kinds.isDisjoint(with: [.stove, .oven, .dishwasher, .refrigerator]) { return .kitchen }
        if kinds.contains(.bed) { return .sleeping }
        return kinds.contains(.sofa) || kinds.contains(.television) ? .living : .other
    }
    /// Repères d'une chaîne de cotes extérieures : les angles des pièces du bord haut (`level`) ou du bord gauche.
    public func marks(storey: Int, level: Bool) -> [Double] {
        var found: [Double] = []
        for w in walls where w.storey == storey && w.length > 0.15 {
            guard let out = outward(w.id), (level ? -out.y : -out.x) > 0.95 else { continue }
            let m = (w.start + w.end) / 2
            // Un mur caché derrière une autre pièce ne fait pas partie de la façade.
            let isHidden = rooms.contains { r in r.storey == storey && r.id != w.room && r.outline.contains { level ? $0.y < m.y - 0.6 : $0.x < m.x - 0.6 } && Self.covers(r.outline, m, level) }
            if !isHidden { found += level ? [w.start.x, w.end.x] : [w.start.y, w.end.y] }
        }
        let b = bounds(storey: storey)
        found += level ? [b.min.x, b.max.x] : [b.min.y, b.max.y]
        // Deux angles séparés par une cloison font une cote chacun ; deux points confondus n'en font qu'un.
        return found.sorted().reduce(into: []) { r, v in if v - (r.last ?? -.infinity) > 0.03 { r.append(v) } }
    }
    private static func covers(_ o: [V2], _ m: V2, _ level: Bool) -> Bool {
        let v = level ? o.map(\.x) : o.map(\.y), x = level ? m.x : m.y
        return (v.min() ?? 0) < x && x < (v.max() ?? 0)
    }
}
extension FloorPlan.Room {
    /// Vrai si ce point du plan est dans la pièce.
    public func contains(_ p: V2) -> Bool { Polygon.contains(outline, p) }
}
