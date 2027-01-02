import Foundation

/// Ce que le scan d'une pièce a relevé, avant mise en plan.
public struct RoomScan: Codable, Sendable {
    public struct Surface: Codable, Sendable {
        public enum Kind: Codable, Sendable { case wall, floor, opening(FloorPlan.Opening.Kind) }
        public var id: UUID, kind: Kind, pose: Pose, width: Double, height: Double
        /// Contour dans le plan de la surface ; vide : un rectangle.
        public var corners: [V3], parent: UUID?, isSure: Bool, isCurved: Bool
        public init(id: UUID = UUID(), kind: Kind, pose: Pose, width: Double, height: Double, corners: [V3] = [], parent: UUID? = nil, isSure: Bool = true, isCurved: Bool = false) {
            self.id = id; self.kind = kind; self.pose = pose; self.width = width; self.height = height
            self.corners = corners; self.parent = parent; self.isSure = isSure; self.isCurved = isCurved
        }
    }
    public struct Object: Codable, Sendable {
        public var kind: FloorPlan.Item.Kind, pose: Pose, size: V3, style: FloorPlan.Item.Style?
        public init(kind: FloorPlan.Item.Kind, pose: Pose, size: V3, style: FloorPlan.Item.Style? = nil) { self.kind = kind; self.pose = pose; self.size = size; self.style = style }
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
        /// Ce que l'iPhone précise parfois : fauteuil, canapé d'angle, table ronde…
        public enum Style: String, Codable, Sendable, CaseIterable { case stool, swivel, armchair, cornerSofa, singleSofa, shelf, cabinet, roundTable, cornerTable, coffee }
        public var id: UUID, room: UUID, kind: Kind, center: V2, size: V2, angle: Double, base: Double, height: Double, storey: Int
        public var style: Style? = nil
        /// Posé à la main : son avant est celui qu'on lui a donné.
        public internal(set) var isPlaced: Bool? = nil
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
    /// Vraie mesure, au mètre ou au laser : un mur, ou la hauteur d'une pièce. Tout le plan s'y ajuste.
    public struct Check: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID { target }
        /// Mur, pièce (sa hauteur), porte ou fenêtre (sa largeur).
        public var target: UUID
        /// Ce que le scan seul donnait, et la vraie valeur.
        public var measured: Double, actual: Double, date: Date
        /// Ce qui reste d'écart une fois le plan ajusté à toutes les mesures.
        public var gap: Double
        /// Une mesure qui contredit les autres : à refaire.
        public var isDoubtful: Bool
    }
    /// Deux écarts types. Sur les essais ARKitScenes, l'erreur réelle y tient dans 89 à 98 % des cas selon les lots.
    struct Margins: Codable, Sendable, Equatable { var walls: [UUID: Double] = [:], areas: [UUID: Double] = [:], heights: [UUID: Double] = [:], total = 0.0 }

    private var shape = Shape()
    /// Le plan tel que scanné, avant les vraies mesures : on peut toujours y revenir.
    private var surveyed = Shape()
    private var margins = Margins()
    public private(set) var precision: Precision?
    /// Défauts de chaque mur remesuré, et de chaque sol sous l'identifiant de sa pièce.
    public private(set) var reliefs: [UUID: Relief] = [:]
    /// Hauteurs sous plafond relevées, et ce qu'elles changent : les pièces où le plafond a été assez vu.
    public private(set) var ceilings: [UUID: Ceiling] = [:]
    private(set) var headrooms: [UUID: Ceiling.Headroom] = [:]
    public private(set) var checks: [Check] = []
    /// Endroit de la Terre, si la personne a demandé de le noter.
    public private(set) var place: Georeference?
    /// Comment le repère de l'appareil est devenu celui du plan : gardé pour y poser ce qui a été vu pendant le scan.
    public private(set) var mount: Mount?
    public struct Mount: Codable, Sendable, Equatable {
        /// Angle autour de la verticale, puis coin du plan dans le repère tourné.
        public var turn: Double, corner: V3
        /// Place sur le plan, puis hauteur au-dessus du premier niveau.
        public func spot(_ p: V3) -> V3 { V3(p.x * cos(turn) - p.z * sin(turn) - corner.x, p.x * sin(turn) + p.z * cos(turn) - corner.z, p.y - corner.y) }
    }
    /// Couleurs vues pendant le scan, si elles ont été relevées.
    public var hues: Hues?
    /// Le relevé d'origine, dans le repère de `mount`.
    var scanned: Shape { surveyed }
    /// Erreur d'échelle supposée au départ, et celle déduite des vraies mesures.
    public private(set) var prior = Bias.unknown
    public private(set) var bias = Bias.unknown

    /// Retouches faites à la main, appliquées par-dessus le relevé.
    public internal(set) var edits = Edits()
    public private(set) var fixtures: [Fixture] = []
    /// Autres faces de chaque mur, et murs dont la longueur dépend d'un mur déplacé.
    private(set) var backs: [UUID: [Back]] = [:]
    private(set) var stretched: Set<UUID> = []
    /// Ce que les cloisons ajoutées ou enlevées ont changé.
    private(set) var traces = Traces()

    public var walls: [Wall] { shape.walls }
    public var openings: [Opening] { shape.openings }
    public var items: [Item] { shape.items }
    public var rooms: [Room] { shape.rooms }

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

    /// `precision` vient de `Refiner`, avec les mêmes pièces corrigées. Sans elle, les murs sont ceux du scan d'Apple.
    public init(scans: [RoomScan], precision: Precision? = nil, reliefs: [UUID: Relief] = [:], ceilings: [UUID: Ceiling] = [:], bias: Bias = .unknown, place: Georeference? = nil) {
        // Plan redressé : la direction dominante des murs devient horizontale. Angle × 4 : un mur et sa perpendiculaire comptent pareil.
        let turn = Self.turn(scans), ct = cos(turn), st = sin(turn)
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
                case .opening(let k): shape.openings.append(Opening(id: x.id, room: scan.id, kind: k, start: a, end: b, base: bottom, height: x.height, storey: storey, wall: x.parent))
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
            shape.rooms.append(Room(id: scan.id, name: used[title]! > 1 || scan.name == nil ? "\(title) \(used[title]!)" : title,
                              outline: ground.isEmpty ? chained.points : ground, base: base, height: total > 0 ? own.reduce(0) { $0 + $1.height * $1.length } / total : 0,
                              storey: storey, isComplete: !ground.isEmpty || chained.isClosed, altitude: scan.altitude))
            shape.walls += own
            for o in scan.objects {
                let a = flat(o.pose.x)
                shape.items.append(Item(id: UUID(), room: scan.id, kind: o.kind, center: flat(o.pose.center), size: V2(o.size.x, o.size.z), angle: atan2(a.y, a.x), base: o.pose.center.y - o.size.y / 2, height: o.size.y, storey: storey, style: o.style))
            }
        }
        // Origine dans le coin haut gauche du bâtiment, sol du premier niveau à zéro.
        let corners = storeys.map(bounds), low = corners.dropFirst().reduce(corners.first?.min ?? .zero) { pointwiseMin($0, $1.min) }, ground = levels.first ?? 0
        shape.transform(points: { $0 - low }, heights: { $0 - ground }, factor: 1)
        // Murs et contours disent la même chose : chaque coin est le croisement de deux murs.
        surveyed = Frame(shape).shape(shape.walls.map { ($0.start, 0, 0) })
        self.precision = precision
        if let precision { for i in precision.walls.indices { let p = precision.walls[i].pivot; self.precision!.walls[i].pivot = flat(V3(p.x, 0, p.y)) - low } }
        self.reliefs = reliefs
        self.ceilings = ceilings
        for r in shape.rooms { self.reliefs[r.id]?.origin -= low; self.ceilings[r.id]?.origin -= low }
        if var g = place?.turned(turn) { g.spot -= V3(low.x, ground, low.y); self.place = g }
        mount = Mount(turn: turn, corner: V3(low.x, ground, low.y))
        prior = bias
        adjust()
    }

    static func turn(_ scans: [RoomScan]) -> Double {
        var c = 0.0, s = 0.0
        for scan in scans { for w in scan.surfaces where w.isWall { let a = atan2(w.pose.x.z, w.pose.x.x) * 4; c += w.width * cos(a); s += w.width * sin(a) } }
        return -atan2(s, c) / 4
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

    // MARK: Fichiers

    private enum Key: String, CodingKey { case surveyed, precision, reliefs, ceilings, checks, prior, edits, place, mount, hues }
    /// Plans enregistrés avant les vraies mesures multiples.
    private enum OldKey: String, CodingKey { case walls, openings, items, rooms, reference }
    /// Seul le plan scanné est gardé, avec ce qui permet de l'ajuster : le reste se recalcule.
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: Key.self)
        try c.encode(surveyed, forKey: .surveyed); try c.encodeIfPresent(precision, forKey: .precision); try c.encode(reliefs, forKey: .reliefs); try c.encode(checks, forKey: .checks); try c.encode(prior, forKey: .prior)
        if !edits.isEmpty { try c.encode(edits, forKey: .edits) }
        if !ceilings.isEmpty { try c.encode(ceilings, forKey: .ceilings) }
        try c.encodeIfPresent(place, forKey: .place)
        try c.encodeIfPresent(mount, forKey: .mount)
        try c.encodeIfPresent(hues, forKey: .hues)
    }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        if c.contains(.surveyed) {
            surveyed = try c.decode(Shape.self, forKey: .surveyed); precision = try c.decodeIfPresent(Precision.self, forKey: .precision)
            if let p = precision, p.covariance.count != p.walls.count * p.walls.count * 4 { precision = nil }
            // Absents des plans d'avant ; un relief abîmé ne fait pas perdre le plan.
            reliefs = ((try? c.decodeIfPresent([UUID: Relief].self, forKey: .reliefs)) ?? [:]).filter { $0.value.isValid }
            ceilings = ((try? c.decodeIfPresent([UUID: Ceiling].self, forKey: .ceilings)) ?? [:]).filter { $0.value.isValid }
            checks = try c.decode([Check].self, forKey: .checks); prior = try c.decode(Bias.self, forKey: .prior)
            edits = (try? c.decodeIfPresent(Edits.self, forKey: .edits)) ?? Edits()
            place = (try? c.decodeIfPresent(Georeference.self, forKey: .place)) ?? nil
            mount = (try? c.decodeIfPresent(Mount.self, forKey: .mount)) ?? nil
            hues = (try? c.decodeIfPresent(Hues.self, forKey: .hues)) ?? nil
        } else {
            let o = try d.container(keyedBy: OldKey.self)
            surveyed = Shape(walls: try o.decode([Wall].self, forKey: .walls), openings: try o.decode([Opening].self, forKey: .openings), items: try o.decode([Item].self, forKey: .items), rooms: try o.decode([Room].self, forKey: .rooms))
            // Ce plan était déjà à l'échelle d'une vraie mesure.
            if o.contains(.reference), try !o.decodeNil(forKey: .reference) { prior = Bias(scale: 0, sigma: 0.003) }
        }
        adjust()
    }

    /// Suit l'échelle du scan d'où vient ce plan, une fois réglé au mètre ruban. Sans réglage, celle apprise de cet iPhone.
    public mutating func calibrate(_ factor: Double?, otherwise learned: Bias = .unknown) {
        prior = factor.map { Bias(scale: $0 - 1, sigma: 0.003) } ?? learned
        adjust()
    }

    /// Oublie l'endroit : les fichiers partagés ensuite ne le portent plus.
    public mutating func forgetPlace() { place = nil }
    /// Pose le plan sur la Terre à la main. Le point zéro du plan est son coin en haut à gauche, au sol du premier niveau.
    public mutating func setPlace(_ g: Georeference) { place = g }

    // MARK: Retouches

    public mutating func rename(_ room: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = rooms.firstIndex(where: { $0.id == room }) else { return }
        shape.rooms[i].name = String(n.prefix(60))
        // Une pièce née d'une cloison n'existe pas dans le relevé.
        if let k = surveyed.rooms.firstIndex(where: { $0.id == room }) { surveyed.rooms[k].name = shape.rooms[i].name } else { edits.names[room] = shape.rooms[i].name }
    }

    public enum CheckError: LocalizedError, Equatable {
        case unlikely(Double)
        public var errorDescription: String? {
            guard case .unlikely(let measured) = self else { return nil }
            return "Trop loin de la longueur scannée (\(Units.metres(measured))). Vérifiez l'unité, en mètres, et ce que vous avez mesuré."
        }
    }
    /// Ajuste tout le plan à une vraie mesure. L'écart se répartit selon ce qui est le moins sûr : l'échelle de l'iPhone d'abord, puis les murs mal vus.
    public mutating func check(_ target: UUID, actual: Double, at date: Date = Date()) throws {
        if try fit(target, to: actual) { return }
        let hole = surveyed.openings.first { $0.id == target }?.width
        guard let scanned = hole ?? surveyed.walls.first(where: { $0.id == target })?.length ?? surveyed.rooms.first(where: { $0.id == target })?.height, scanned > 0 else { return }
        // Une porte est courte : l'erreur de ses bords y pèse plus que sur un mur.
        guard actual.isFinite, (hole == nil ? 0.85...1.15 : 0.7...1.4) ~= actual / scanned else { throw CheckError.unlikely(scanned) }
        checks.removeAll { $0.target == target }
        checks.append(Check(target: target, measured: scanned, actual: actual, date: date, gap: 0, isDoubtful: false))
        adjust()
    }
    public mutating func removeCheck(_ target: UUID) { checks.removeAll { $0.target == target }; adjust() }
    public mutating func removeChecks() { checks = []; adjust() }

    /// Écarts types, tirés des essais ARKitScenes : ce que le calcul des murs ne voit pas (murs pas droits, plinthes), recul commun des faces, mètre ruban.
    private static let hidden = 0.006, inset = 0.004, tape = 0.003

    /// Inconnues : angle et décalage de chaque mur, recul commun, échelle. Repart toujours du plan scanné.
    mutating func adjust() {
        let frame = Frame(surveyed), w = surveyed.walls, pushes = w.indices.map { (edits.pushes[w[$0].id] ?? 0) * (frame.inward[$0] == 0 ? 1 : frame.inward[$0]) }, n = w.count * 2 + 2, known = precision
        var covariance = [Double](repeating: 0, count: n * n), pivots = w.map { ($0.start + $0.end) / 2 }
        let index = Dictionary(zip((known?.walls ?? []).map(\.id), 0...), uniquingKeysWith: { a, _ in a }), rows = w.map { x in index[x.id].flatMap { known!.walls[$0].views > 0 ? $0 : nil } }
        for i in w.indices {
            guard let a = rows[i], let known else {
                // Mur jamais remesuré : tel que l'a vu Apple, à 2 cm et 0,5° près.
                covariance[2 * i * n + 2 * i] = 0.009 * 0.009; covariance[(2 * i + 1) * n + 2 * i + 1] = 0.02 * 0.02
                continue
            }
            pivots[i] = known.walls[a].pivot
            let m = known.walls.count * 2
            for j in w.indices { if let b = rows[j] { for r in 0..<2 { for c in 0..<2 {
                let to = (2 * i + r) * n + 2 * j + c, from = (2 * a + r) * m + 2 * b + c
                covariance[to] = 2 * known.covariance[from]
            } } } }
            let doubt = known.walls[a].doubt, own = (2 * i + 1) * n + 2 * i + 1
            covariance[own] += Self.hidden * Self.hidden + doubt * doubt
        }
        covariance[(n - 2) * n + n - 2] = Self.inset * Self.inset
        // Sans remesure, l'échelle est moins sûre : les surfaces de RoomPlan sont publiées 5 à 6 % trop petites.
        covariance[(n - 1) * n + n - 1] = pow(known == nil && prior == .unknown ? 0.0125 : prior.sigma, 2)
        // Les vraies mesures ont été prises sur les murs tels qu'ils sont : elles se comparent au plan sans les murs déplacés à la main.
        var isPushed = false
        func built(_ x: [Double]) -> Shape { frame.shape(w.indices.map { (pivots[$0], x[2 * $0], x[2 * $0 + 1] - (isPushed ? pushes[$0] / (1 + x[n - 1]) : 0)) }, inset: x[n - 2], scale: 1 + x[n - 1]) }
        /// Toutes les longueurs, surfaces et hauteurs du plan, dans un ordre fixe.
        func values(_ s: Shape) -> [Double] { s.walls.map(\.length) + s.rooms.map(\.area) + s.rooms.map(\.height) + [s.rooms.reduce(0) { $0 + $1.area }] }
        var x = [Double](repeating: 0, count: n); x[n - 1] = prior.scale
        func slopes(_ v: [Double]) -> [[Double]] {
            var j = [[Double]](repeating: [Double](repeating: 0, count: n), count: v.count)
            for c in 0..<n { var y = x; y[c] += 1e-5; for (r, u) in values(built(y)).enumerated() { j[r][c] = (u - v[r]) / 1e-5 } }
            return j
        }
        let rooms = surveyed.rooms, targets = checks.map { c in w.firstIndex { $0.id == c.target } ?? rooms.firstIndex { $0.id == c.target }.map { w.count + rooms.count + $0 } }
        var left = covariance
        let start = x
        if !checks.isEmpty {
            // Deux passes : la première suffit presque, la seconde rattrape l'arrondi des coins.
            for _ in 0..<2 {
                let v = values(built(x)), j = slopes(v), used = checks.indices.filter { targets[$0] != nil }
                let gaps = used.map { k in checks[k].actual - v[targets[k]!] + zip(j[targets[k]!], zip(x, start)).reduce(0) { $0 + $1.0 * ($1.1.0 - $1.1.1) } }
                // Un bout de mur libre n'est connu qu'à 3 cm près.
                let sigmas = used.map { k in targets[k]! < w.count ? (Self.tape * Self.tape + Double(frame.loose[targets[k]!]) * 0.03 * 0.03).squareRoot() : 0.012 }
                let rows = used.map { j[targets[$0]!] }, free = Update.loosened(covariance, jacobian: rows, gap: gaps, sigma: sigmas, offsets: w.indices.map { 2 * $0 + 1 })
                guard let u = Update.apply(free, jacobian: rows, gap: gaps, sigma: sigmas) else { break }
                x = zip(start, u.step).map(+); left = u.covariance
                for (i, k) in used.enumerated() { checks[k].isDoubtful = abs(gaps[i]) > 4 * (Update.variance(covariance, j[targets[k]!]) + sigmas[i] * sigmas[i]).squareRoot() }
            }
        }
        let asScanned = checks.isEmpty ? [] : values(built(x))
        isPushed = true
        shape = built(x)
        // Une porte mesurée prend sa vraie largeur. Trop courte pour dire quoi que ce soit du reste du plan.
        for c in checks { if let i = shape.openings.firstIndex(where: { $0.id == c.target }), shape.openings[i].width > 0 {
            let o = shape.openings[i], middle = (o.start + o.end) / 2, half = (o.end - o.start) / o.width * (c.actual / 2)
            shape.openings[i].start = middle - half; shape.openings[i].end = middle + half
        } }
        let whole = shape
        var covers: [UUID: Cover] = [:]
        for (i, r) in shape.rooms.enumerated() { covers[r.id] = ceilings[r.id].map { Cover(ceiling: $0, scale: rooms[i].height > 0 ? r.height / rooms[i].height : 1) } }
        let site = Site(shape, edits, scale: 1 + x[n - 1], covers: covers)
        shape = site.shape; fixtures = site.fixtures; traces = site.traces
        stretched = Set(w.indices.filter { i in [frame.corners[i].start, frame.corners[i].end].contains { $0.map { pushes[$0] != 0 } == true } }.map { w[$0].id })
        backs = [:]
        backs = pairs()
        let v = values(whole), j = slopes(v), sd = j.map { Update.variance(left, $0) }, r = rooms.count
        for k in checks.indices { if let t = targets[k] { checks[k].gap = asScanned[t] - checks[k].actual } }
        margins = Margins()
        for i in w.indices { margins.walls[w[i].id] = 2 * (sd[i] + Double(frame.loose[i]) * 0.03 * 0.03 + (w[i].isSure ? 0 : 0.03 * 0.03)).squareRoot() }
        for i in 0..<r {
            let room = rooms[i], h = known?.heights[room.id]
            // Contour fermé sans mur : la surface est alors nettement moins sûre.
            margins.areas[room.id] = 2 * (sd[w.count + i] + (room.isComplete ? 0 : pow(0.05 * room.area, 2))).squareRoot()
            margins.heights[room.id] = 2 * (sd[w.count + r + i] + (h.map { 2 * $0 * $0 + 0.01 * 0.01 } ?? 0.03 * 0.03)).squareRoot()
        }
        margins.total = 2 * (sd[w.count + 2 * r] + rooms.filter { !$0.isComplete }.reduce(0) { $0 + pow(0.05 * $1.area, 2) }).squareRoot()
        bias = Bias(scale: x[n - 1], sigma: Update.variance(left, (0..<n).map { $0 == n - 1 ? 1 : 0 }).squareRoot())
        headrooms = [:]
        for r in shape.rooms { headrooms[r.id] = traces.covers[r.id].flatMap { $0.ceiling.headroom(in: r.outline, scale: $0.scale) } }
    }

    /// « Mur 2, Salon », comme dans la liste de la pièce.
    public func title(of target: UUID) -> String {
        if let r = rooms.first(where: { $0.id == target }) { return "Hauteur, \(r.name)" }
        if let o = openings.first(where: { $0.id == target }), let r = rooms.first(where: { $0.id == o.room }) { return "\(o.kind.title), \(r.name)" }
        guard let w = walls.first(where: { $0.id == target }), let r = rooms.first(where: { $0.id == w.room }), let i = walls(of: r.id).firstIndex(where: { $0.id == target }) else { return "Mur" }
        return "Mur \(i + 1), \(r.name)"
    }

    /// Ce que le LiDAR a donné sur un mur.
    public enum Survey: Sendable, Equatable {
        /// Tel que l'a vu le scan d'Apple.
        case asScanned
        case remeasured
        /// Une autre grande surface parallèle, à cette distance : placard, renfoncement. Le mur retenu est peut-être le mauvais.
        case ambiguous(Double)
    }
    public func survey(of wall: UUID) -> Survey {
        guard let w = precision?.walls.first(where: { $0.id == root(wall) }), w.views > 0 else { return .asScanned }
        return w.rival.map { .ambiguous($0) } ?? .remeasured
    }

    /// De combien le haut du mur avance (positif) ou recule par rapport à son pied, et la marge. `nil` : pas assez vu.
    /// Compté par rapport aux autres murs du scan : un bâtiment entier qui penche ne se voit pas.
    public func lean(of wall: UUID) -> (value: Double, margin: Double)? {
        guard let w = walls.first(where: { $0.id == wall }), let r = reliefs[wall], let s = r.slopeSigma else { return nil }
        return (r.slope.y * w.height, 2 * s * w.height)
    }

    /// Plafond en pente ou sol sous 1,80 m. Vide : plafond plat, ou pas assez vu.
    public func headroom(of room: UUID) -> Ceiling.Headroom? { headrooms[room].flatMap { $0.isSloped ? $0 : nil } }
    public func volume(of room: Room) -> Double { headroom(of: room.id)?.volume ?? room.volume }
    /// Sol sous au moins 1,80 m de plafond, et ce qui a été retiré.
    public func tallArea(storey: Int? = nil) -> (area: Double, low: Double, margin: Double) {
        rooms.filter { storey == nil || $0.storey == storey }.reduce((0, 0, 0)) { s, r in
            let h = headroom(of: r.id)
            return (s.0 + r.area - (h?.low ?? 0), s.1 + (h?.low ?? 0), s.2 + (h?.margin ?? 0))
        }
    }
    /// Plafonds, trois points par triangle, vus d'en dessous : avec leurs pentes là où elles ont été relevées.
    public var ceilingTriangles: [V3] { ceilingTriangles(storey: nil) }
    func ceilingTriangles(storey: Int?) -> [V3] {
        rooms.filter { storey == nil || $0.storey == storey }.flatMap { r -> [V3] in
            if headroom(of: r.id) != nil, let c = traces.covers[r.id] { return c.ceiling.sheet(in: r.outline, scale: c.scale).map { V3($0.x, $0.y + r.base, $0.z) } }
            return Polygon.triangles(r.outline).flatMap { a, b, c -> [V3] in
                let isDown = cross(b - a, c - a) > 0
                return (isDown ? [a, b, c] : [a, c, b]).map { V3($0.x, r.base + r.height, $0.y) }
            }
        }
    }
    /// Hauteur moyenne d'un mur jusqu'au plafond : sous un rampant, un pignon n'est pas un rectangle.
    func meanHeight(of w: Wall) -> Double {
        guard headroom(of: w.room) != nil, let c = traces.covers[w.room], let out = outward(w.id) else { return w.height }
        let h = c.ceiling.profile(from: w.start, to: w.end, inward: -out)
        return h.isEmpty ? w.height : h.reduce(0, +) / Double(h.count) * c.scale
    }

    /// Ce que les vraies mesures de ce plan, à elles seules, disent de l'échelle de l'iPhone.
    public var observedBias: Bias? {
        guard precision != nil, !checks.isEmpty, !checks.contains(where: \.isDoubtful), prior.sigma > 0, bias.sigma > 0 else { return nil }
        let after = 1 / (bias.sigma * bias.sigma), before = 1 / (prior.sigma * prior.sigma), w = after - before
        // Des mesures trop courtes n'apprennent presque rien sur l'échelle.
        guard w > 0.2 * before else { return nil }
        return Bias(scale: (bias.scale * after - prior.scale * before) / w, sigma: (1 / w).squareRoot())
    }

    // MARK: Marges

    public func margin(wall id: UUID) -> Double { margins.walls[id] ?? margin(length: walls.first { $0.id == id }?.length ?? 1) }
    public func margin(area room: UUID) -> Double { margins.areas[room] ?? 0 }
    public func margin(height room: UUID) -> Double { margins.heights[room] ?? 0.06 }
    public var areaMargin: Double { margins.total }
    public func margin(opening o: Opening) -> Double { checks.contains { $0.target == o.id } ? 2 * Self.tape : margin(length: o.width) }
    /// Vrai si une mesure de mur ou de hauteur ajuste tout le plan.
    public var isScaled: Bool { checks.contains { c in !openings.contains { $0.id == c.target } } }
    /// Pour une longueur quelconque, comme une porte : ses bords viennent du scan d'Apple, à 2 cm près chacun.
    public func margin(length: Double) -> Double { 2 * (2 * 0.02 * 0.02 + pow(bias.sigma * length, 2)).squareRoot() }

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
