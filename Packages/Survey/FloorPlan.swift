import Foundation

/// Ce que le scan d'une pièce a relevé, avant mise en plan.
public struct RoomScan: Sendable {
    public struct Surface: Sendable {
        public enum Kind: Sendable { case wall, floor, opening(FloorPlan.Opening.Kind) }
        public var id: UUID, kind: Kind, pose: Pose, width: Double, height: Double
        /// Contour dans le plan de la surface ; vide : un rectangle.
        public var corners: [V3], parent: UUID?, isSure: Bool, isCurved: Bool
        public init(id: UUID = UUID(), kind: Kind, pose: Pose, width: Double, height: Double, corners: [V3] = [], parent: UUID? = nil, isSure: Bool = true, isCurved: Bool = false) {
            self.id = id; self.kind = kind; self.pose = pose; self.width = width; self.height = height
            self.corners = corners; self.parent = parent; self.isSure = isSure; self.isCurved = isCurved
        }
    }
    public struct Object: Sendable {
        public var kind: FloorPlan.Item.Kind, pose: Pose, size: V3
        public init(kind: FloorPlan.Item.Kind, pose: Pose, size: V3) { self.kind = kind; self.pose = pose; self.size = size }
    }
    public var id: UUID, name: String?, surfaces: [Surface], objects: [Object]
    /// Altitude relative donnée par le baromètre au début du scan.
    public var altitude: Double?
    public init(id: UUID = UUID(), name: String?, surfaces: [Surface], objects: [Object], altitude: Double? = nil) {
        self.id = id; self.name = name; self.surfaces = surfaces; self.objects = objects; self.altitude = altitude
    }
}

/// Plan vu de dessus, en mètres : x vers la droite, y vers le bas. Les murs sont les faces intérieures.
public struct FloorPlan: Codable, Sendable, Equatable {
    public struct Wall: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID, room: UUID, start: V2, end: V2, base: Double, height: Double, storey: Int
        /// Faux si le scan n'est pas certain de ce mur.
        public var isSure: Bool
        /// Mur courbe : représenté par sa corde.
        public var isCurved: Bool
        public var length: Double { norm(end - start) }
    }
    public struct Opening: Codable, Sendable, Equatable, Identifiable {
        public enum Kind: String, Codable, Sendable, CaseIterable {
            case door, window, opening
            public var title: String { switch self { case .door: "Porte"; case .window: "Fenêtre"; case .opening: "Passage" } }
        }
        public var id: UUID, room: UUID, kind: Kind, start: V2, end: V2, base: Double, height: Double, storey: Int, wall: UUID?
        public var width: Double { norm(end - start) }
    }
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public enum Kind: String, Codable, Sendable, CaseIterable {
            case storage, refrigerator, stove, bed, sink, washer, toilet, bathtub, oven, dishwasher, table, sofa, chair, fireplace, television, stairs, other
            public var title: String {
                switch self {
                case .storage: "Rangement"; case .refrigerator: "Réfrigérateur"; case .stove: "Plaques"; case .bed: "Lit"; case .sink: "Évier"; case .washer: "Lave-linge"
                case .toilet: "WC"; case .bathtub: "Baignoire"; case .oven: "Four"; case .dishwasher: "Lave-vaisselle"; case .table: "Table"; case .sofa: "Canapé"
                case .chair: "Chaise"; case .fireplace: "Cheminée"; case .television: "Télévision"; case .stairs: "Escalier"; case .other: "Objet"
                }
            }
        }
        public var id: UUID, room: UUID, kind: Kind, center: V2, size: V2, angle: Double, base: Double, height: Double, storey: Int
        public var corners: [V2] {
            let u = V2(cos(angle), sin(angle)) * size.x / 2, v = V2(-sin(angle), cos(angle)) * size.y / 2
            return [center - u - v, center + u - v, center + u + v, center - u + v]
        }
    }
    public struct Room: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID, name: String, outline: [V2], base: Double, height: Double, storey: Int
        /// Faux si le contour a dû être fermé sans mur : la surface est alors approchée.
        public var isComplete: Bool
        public var altitude: Double?
        public var area: Double { abs(Polygon.signedArea(outline)) }
        public var perimeter: Double { Polygon.perimeter(outline) }
        public var volume: Double { area * height }
        /// Où écrire le nom : au centre, ou dans la partie la plus large si le centre tombe dehors (pièce en L).
        public var center: V2 {
            let c = Polygon.centroid(outline)
            guard !Polygon.contains(outline, c), let t = Polygon.triangles(outline).max(by: { abs(cross($0.1 - $0.0, $0.2 - $0.0)) < abs(cross($1.1 - $1.0, $1.2 - $1.0)) }) else { return c }
            return (t.0 + t.1 + t.2) / 3
        }
    }
    /// Longueur vérifiée au mètre ou au laser, dont l'échelle du plan a été déduite.
    public struct Reference: Codable, Sendable, Equatable { public var measured: Double, actual: Double, date: Date }

    public private(set) var walls: [Wall] = []
    public private(set) var openings: [Opening] = []
    public private(set) var items: [Item] = []
    public private(set) var rooms: [Room] = []
    public private(set) var scale = 1.0
    public private(set) var reference: Reference?

    public var area: Double { rooms.reduce(0) { $0 + $1.area } }
    public var storeys: [Int] { Set(rooms.map(\.storey)).sorted() }
    public func walls(of room: UUID) -> [Wall] { walls.filter { $0.room == room } }
    /// Coins opposés du dessin d'un niveau.
    public func bounds(storey: Int) -> (min: V2, max: V2) {
        var p = rooms.filter { $0.storey == storey }.flatMap(\.outline)
        for w in walls where w.storey == storey { p += [w.start, w.end] }
        guard let f = p.first else { return (.zero, V2(1, 1)) }
        return p.reduce((f, f)) { (pointwiseMin($0.0, $1), pointwiseMax($0.1, $1)) }
    }

    // MARK: Construction

    public init(scans: [RoomScan]) {
        // Plan redressé : la direction dominante des murs devient horizontale. Angle × 4 : un mur et sa perpendiculaire comptent pareil.
        var c = 0.0, s = 0.0
        for scan in scans { for w in scan.surfaces { if case .wall = w.kind { let a = atan2(w.pose.x.z, w.pose.x.x) * 4; c += w.width * cos(a); s += w.width * sin(a) } } }
        let turn = -atan2(s, c) / 4, ct = cos(turn), st = sin(turn)
        func flat(_ p: V3) -> V2 { V2(p.x * ct - p.z * st, p.x * st + p.z * ct) }

        let floors = scans.map { scan in scan.surfaces.compactMap { x -> Double? in if case .wall = x.kind { x.pose.center.y - x.height / 2 } else { nil } }.sorted() }.map { $0.isEmpty ? 0 : $0[$0.count / 2] }
        // Deux sols séparés de plus de 1,5 m sont deux niveaux ; une marche ou une mezzanine basse n'en fait pas un.
        var levels: [Double] = []
        for f in floors.sorted() where levels.last.map({ f - $0 > 1.5 }) ?? true { levels.append(f) }

        var used: [String: Int] = [:]
        for (n, scan) in scans.enumerated() {
            let base = floors[n], storey = max(0, (levels.lastIndex { $0 <= base + 1e-9 }) ?? 0)
            var own: [Wall] = [], ground: [V2] = []
            for x in scan.surfaces {
                let half = x.pose.x * (x.width / 2), a = flat(x.pose.center - half), b = flat(x.pose.center + half), bottom = x.pose.center.y - x.height / 2
                switch x.kind {
                case .wall: own.append(Wall(id: x.id, room: scan.id, start: a, end: b, base: bottom, height: x.height, storey: storey, isSure: x.isSure, isCurved: x.isCurved))
                case .opening(let k): openings.append(Opening(id: x.id, room: scan.id, kind: k, start: a, end: b, base: bottom, height: x.height, storey: storey, wall: x.parent))
                case .floor:
                    let corners = x.corners.count > 2 ? x.corners : [V3(-x.width / 2, -x.height / 2, 0), V3(x.width / 2, -x.height / 2, 0), V3(x.width / 2, x.height / 2, 0), V3(-x.width / 2, x.height / 2, 0)]
                    let p = corners.map { flat(x.pose.world($0)) }
                    if abs(Polygon.signedArea(p)) > abs(Polygon.signedArea(ground)) { ground = p }
                }
            }
            let chained = Self.outline(own), total = own.reduce(0) { $0 + $1.length }
            // Le sol détecté fait foi, sauf s'il contredit nettement des murs qui, eux, font le tour de la pièce.
            let detected = abs(Polygon.signedArea(ground)), enclosed = abs(Polygon.signedArea(chained.points))
            if detected < 0.5 || (chained.isClosed && !(0.7...1.4 ~= detected / enclosed)) { ground = [] }
            let title = scan.name ?? "Pièce"
            used[title, default: 0] += 1
            rooms.append(Room(id: scan.id, name: used[title]! > 1 || scan.name == nil ? "\(title) \(used[title]!)" : title,
                              outline: ground.isEmpty ? chained.points : ground, base: base, height: total > 0 ? own.reduce(0) { $0 + $1.height * $1.length } / total : 0,
                              storey: storey, isComplete: !ground.isEmpty || chained.isClosed, altitude: scan.altitude))
            walls += own
            for o in scan.objects {
                let a = flat(o.pose.x)
                items.append(Item(id: UUID(), room: scan.id, kind: o.kind, center: flat(o.pose.center), size: V2(o.size.x, o.size.z), angle: atan2(a.y, a.x), base: o.pose.center.y - o.size.y / 2, height: o.size.y, storey: storey))
            }
        }
        // Origine dans le coin haut gauche du bâtiment, sol du premier niveau à zéro.
        let corners = storeys.map(bounds), low = corners.dropFirst().reduce(corners.first?.min ?? .zero) { pointwiseMin($0, $1.min) }, ground = levels.first ?? 0
        transform(points: { $0 - low }, heights: { $0 - ground }, factor: 1)
    }

    /// Enchaîne les murs bout à bout. Un coin est le croisement des deux murs, ou le milieu de l'écart s'ils sont alignés.
    static func outline(_ walls: [Wall]) -> (points: [V2], isClosed: Bool) {
        guard walls.count > 2 else { return ([], false) }
        var left = walls.map { ($0.start, $0.end) }, chain = [left.removeFirst()], gap = 0.0
        while !left.isEmpty {
            let tail = chain.last!.1
            let (i, flipped, d) = left.indices.flatMap { [($0, false, norm(left[$0].0 - tail)), ($0, true, norm(left[$0].1 - tail))] }.min { $0.2 < $1.2 }!
            gap = max(gap, d)
            let w = left.remove(at: i)
            chain.append(flipped ? (w.1, w.0) : w)
        }
        gap = max(gap, norm(chain[0].0 - chain.last!.1))
        let points = chain.indices.map { i -> V2 in
            let (a, b) = chain[i], (c, d) = chain[(i + 1) % chain.count], u = b - a, v = d - c, k = cross(u, v), middle = (b + c) / 2
            guard abs(k) > 0.2 * norm(u) * norm(v) else { return middle }
            let p = a + u * (cross(c - a, v) / k)
            return norm(p - middle) < 0.6 ? p : middle
        }
        return (points, gap < 0.6)
    }

    private mutating func transform(points f: (V2) -> V2, heights h: (Double) -> Double, factor k: Double) {
        for i in walls.indices { walls[i].start = f(walls[i].start); walls[i].end = f(walls[i].end); walls[i].base = h(walls[i].base); walls[i].height *= k }
        for i in openings.indices { openings[i].start = f(openings[i].start); openings[i].end = f(openings[i].end); openings[i].base = h(openings[i].base); openings[i].height *= k }
        for i in items.indices { items[i].center = f(items[i].center); items[i].size *= k; items[i].base = h(items[i].base); items[i].height *= k }
        for i in rooms.indices { rooms[i].outline = rooms[i].outline.map(f); rooms[i].base = h(rooms[i].base); rooms[i].height *= k }
    }

    // MARK: Retouches

    public mutating func rename(_ room: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = rooms.firstIndex(where: { $0.id == room }) else { return }
        rooms[i].name = String(n.prefix(60))
    }

    public enum CalibrationError: LocalizedError, Equatable {
        case unlikely(Double)
        public var errorDescription: String? {
            guard case .unlikely(let measured) = self else { return nil }
            return "Trop loin de la longueur scannée (\(Units.metres(measured))). Vérifiez l'unité, en mètres, et le mur choisi."
        }
    }
    /// Met tout le plan à l'échelle d'une longueur connue. Corrige une erreur d'échelle, pas une déformation.
    public mutating func calibrate(wall id: UUID, actual: Double, at date: Date = Date()) throws {
        guard let w = walls.first(where: { $0.id == id }) else { return }
        let k = actual / w.length
        guard k.isFinite, 0.85...1.15 ~= k * scale else { throw CalibrationError.unlikely(w.length / scale) }
        reference = Reference(measured: w.length / scale, actual: actual, date: date)
        resize(k)
    }
    public mutating func removeCalibration() { resize(1 / scale); reference = nil; scale = 1 }
    private mutating func resize(_ k: Double) { transform(points: { $0 * k }, heights: { $0 * k }, factor: k); scale *= k }

    // MARK: Marges

    /// Prudente, tirée d'essais publiés : surfaces environ 5 % trop petites, murs à quelques centimètres. Une longueur vérifiée la réduit.
    public func margin(length: Double) -> Double { reference == nil ? max(0.03, 0.025 * length) : max(0.02, 0.01 * length) }
    public func margin(area: Double) -> Double { area * (reference == nil ? 0.05 : 0.02) }

    /// Écart entre deux niveaux qui se suivent : sols relevés par le scan, et baromètre s'il a répondu.
    public func climb(to storey: Int) -> (scan: Double, barometer: Double?)? {
        func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
        let up = rooms.filter { $0.storey == storey }, down = rooms.filter { $0.storey == storey - 1 }
        guard let a = mean(up.map(\.base)), let b = mean(down.map(\.base)) else { return nil }
        let high = mean(up.compactMap(\.altitude)), low = mean(down.compactMap(\.altitude))
        return (a - b, high.flatMap { h in low.map { h - $0 } })
    }
}
func pointwiseMin(_ a: V2, _ b: V2) -> V2 { V2(min(a.x, b.x), min(a.y, b.y)) }
func pointwiseMax(_ a: V2, _ b: V2) -> V2 { V2(max(a.x, b.x), max(a.y, b.y)) }
