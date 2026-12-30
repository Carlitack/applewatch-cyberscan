import Foundation

extension FloorPlan {
    /// Porte, fenêtre ou passage posé ou corrigé à la main, compté depuis le début du mur.
    public struct Hole: Codable, Sendable, Equatable {
        public var wall: UUID, kind: Opening.Kind, along: Double, width: Double, sill: Double, height: Double
        /// `along` : du début du mur au bord le plus proche. `sill` : du sol au bas de l'ouverture.
        public init(wall: UUID, kind: Opening.Kind, along: Double, width: Double, sill: Double, height: Double) {
            self.wall = wall; self.kind = kind; self.along = along; self.width = width; self.sill = sill; self.height = height
        }
    }

    /// Équipement ajouté à la main : électricité, eau, chauffage. Le scan n'en repère aucun.
    public struct Fixture: Codable, Sendable, Equatable, Identifiable {
        public enum Kind: String, Codable, Sendable, CaseIterable {
            case socket, light, sconce, lightSwitch, panel, data, television, radiator, thermostat, water, drain, vent, smoke
            /// Abréviation écrite dans le symbole.
            public var mark: String {
                switch self {
                case .socket: "PC"; case .light: "L"; case .sconce: "AP"; case .lightSwitch: "INT"; case .panel: "TE"; case .data: "RJ"; case .television: "TV"
                case .radiator: "RAD"; case .thermostat: "TH"; case .water: "EAU"; case .drain: "EV"; case .vent: "VMC"; case .smoke: "DF"
                }
            }
            public var title: String {
                switch self {
                case .socket: "Prise"; case .light: "Point lumineux"; case .sconce: "Applique"; case .lightSwitch: "Interrupteur"; case .panel: "Tableau électrique"
                case .data: "Prise réseau (RJ45)"; case .television: "Prise TV"; case .radiator: "Radiateur"; case .thermostat: "Thermostat"
                case .water: "Arrivée d'eau"; case .drain: "Évacuation"; case .vent: "Bouche d'aération"; case .smoke: "Détecteur de fumée"
                }
            }
            /// Se pose au plafond ou au sol plutôt que sur un mur.
            public var isFree: Bool { self == .light || self == .smoke || self == .drain }
            /// Hauteur habituelle, du sol à l'axe. À corriger sur place.
            public var usualHeight: Double {
                switch self {
                case .socket, .data, .television: 0.3; case .lightSwitch, .thermostat: 1.1; case .sconce: 1.8; case .panel: 1.4
                case .radiator: 0.4; case .water: 0.5; case .vent: 2.2; case .drain: 0; case .light, .smoke: 2.5
                }
            }
        }
        public var id: UUID, kind: Kind, room: UUID, wall: UUID? = nil
        /// Sur un mur : distance depuis son début. Sinon : place dans le plan non corrigé.
        var along = 0.0, spot = V2.zero
        public var height: Double, note = ""
        /// Place sur le plan affiché.
        public internal(set) var position = V2.zero, storey = 0
    }

    /// Tout ce qui a été changé à la main. Le relevé d'origine n'est jamais touché.
    public struct Edits: Codable, Sendable, Equatable {
        /// De combien chaque face de mur s'éloigne de sa pièce.
        var pushes: [UUID: Double] = [:]
        var holes: [UUID: Hole] = [:]
        /// Ouvertures et meubles effacés.
        var removed: Set<UUID> = []
        var fixtures: [Fixture] = []
        /// Épaisseur des murs dont l'autre face n'a pas été scannée.
        var thickness: [UUID: Double] = [:]
        public init() {}
        public var isEmpty: Bool { self == Edits() }
    }

    public enum EditError: LocalizedError, Equatable {
        case tooSmall, hidesOpening, doesNotFit
        public var errorDescription: String? {
            switch self {
            case .tooSmall: "Impossible : la pièce deviendrait trop petite."
            case .hidesOpening: "Impossible : une porte ou une fenêtre du mur voisin n'aurait plus sa place."
            case .doesNotFit: "L'ouverture ne tient pas dans ce mur."
            }
        }
    }

    /// Une autre face du même mur, vue depuis la pièce d'à côté.
    public struct Back: Sendable, Equatable {
        public var wall: UUID, thickness: Double
        /// Partie commune, comptée depuis le début du mur regardé.
        var from: Double, to: Double
    }

    // MARK: Murs

    /// Toutes les faces du même mur, celle-ci comprise : un mur de couloir en a souvent plusieurs.
    public func faces(of wall: UUID) -> Set<UUID> {
        var seen: Set<UUID> = [wall], left = [wall]
        while let w = left.popLast() { for b in backs[w] ?? [] where seen.insert(b.wall).inserted { left.append(b.wall) } }
        return seen
    }
    /// Épaisseur mesurée entre deux pièces, ou saisie.
    public func thickness(of wall: UUID) -> Double? { backs[wall]?.map(\.thickness).min() ?? edits.thickness[wall] }

    /// Déplace un mur vers l'extérieur de sa pièce (positif) ou vers l'intérieur. `whole` : toutes ses faces suivent.
    public mutating func push(_ wall: UUID, by d: Double, whole: Bool = true) throws {
        guard let out = outward(wall) else { return }
        let faces = whole ? faces(of: wall) : [wall]
        try change { e, p in
            for f in faces { if let o = p.outward(f) { e.pushes[f, default: 0] += d * (dotted(o, out) < 0 ? -1 : 1) } }
            e.pushes = e.pushes.filter { abs($0.value) > 5e-4 }
        }
    }
    /// Entre deux pièces, chaque face recule ou avance de moitié. Sinon l'épaisseur est seulement dessinée.
    public mutating func setThickness(_ wall: UUID, _ t: Double) throws {
        guard t >= 0.01, t <= 1.5 else { throw EditError.tooSmall }
        guard let b = backs[wall]?.min(by: { $0.thickness < $1.thickness }) else { return try change { e, _ in e.thickness[wall] = t } }
        try change { e, _ in for f in [wall, b.wall] { e.pushes[f, default: 0] -= (t - b.thickness) / 2 } }
    }
    /// Donne la même épaisseur à tous les murs dont on ne connaît qu'une face.
    public mutating func setOuterThickness(_ t: Double) throws {
        guard t >= 0.01, t <= 1.5 else { throw EditError.tooSmall }
        try change { e, p in for w in p.walls where p.backs[w.id] == nil && !w.isCurved { e.thickness[w.id] = t } }
    }

    // MARK: Ouvertures

    public func hole(_ opening: UUID) -> Hole? {
        guard let o = openings.first(where: { $0.id == opening }), let w = walls.first(where: { $0.id == o.wall }), w.length > 0 else { return nil }
        let u = (w.end - w.start) / w.length
        return Hole(wall: w.id, kind: o.kind, along: min(dotted(o.start - w.start, u), dotted(o.end - w.start, u)), width: o.width, sill: max(0, o.base - w.base), height: o.height)
    }
    /// La même ouverture, vue depuis la pièce d'à côté.
    public func counterpart(of opening: UUID) -> UUID? {
        guard let o = openings.first(where: { $0.id == opening }), let w = o.wall, o.width > 0 else { return nil }
        let u = (o.end - o.start) / o.width, others = Set((backs[w] ?? []).map(\.wall))
        return openings.first { q in
            guard let own = q.wall, others.contains(own) else { return false }
            let a = dotted(q.start - o.start, u), b = dotted(q.end - o.start, u)
            return min(o.width, max(a, b)) - max(0, min(a, b)) > 0.5 * min(o.width, q.width)
        }?.id
    }
    /// Pose une ouverture, ou corrige celle-ci. L'autre côté du mur suit.
    @discardableResult
    public mutating func place(_ h: Hole, as id: UUID? = nil) throws -> UUID {
        guard let w = walls.first(where: { $0.id == h.wall }), h.width >= 0.2, h.height >= 0.2, h.along >= -1e-6, h.along + h.width <= w.length + 1e-6, h.sill >= 0, h.sill + h.height <= w.height + 0.05 else { throw EditError.doesNotFit }
        let known = id.flatMap { counterpart(of: $0) }, own = id ?? UUID()
        let u = (w.end - w.start) / w.length, a = w.start + u * h.along, b = a + u * h.width
        var other: (UUID, Hole)?
        // Même place sur la face opposée, si elle y tient.
        for q in backs[h.wall] ?? [] {
            guard let v = walls.first(where: { $0.id == q.wall }), v.length > 0 else { continue }
            let t = (v.end - v.start) / v.length, from = min(dotted(a - v.start, t), dotted(b - v.start, t))
            if from >= -0.02, from + h.width <= v.length + 0.02 { other = (known ?? UUID(), Hole(wall: v.id, kind: h.kind, along: max(0, from), width: h.width, sill: h.sill, height: h.height)); break }
        }
        try change { e, _ in
            e.holes[own] = h
            if let other { e.holes[other.0] = other.1 } else if let known { e.holes[known] = nil; e.removed.insert(known) }
        }
        return own
    }
    /// Efface une ouverture et son autre côté, ou un meuble.
    public mutating func remove(_ id: UUID) {
        let ids = [id, counterpart(of: id)].compactMap { $0 }
        try? change { e, _ in for i in ids { e.holes[i] = nil; e.removed.insert(i) }; e.fixtures.removeAll { $0.id == id } }
    }

    // MARK: Équipements

    /// Ajoute un équipement au point touché : contre le mur le plus proche de la pièce, ou librement pour un plafonnier.
    @discardableResult
    public mutating func add(_ kind: Fixture.Kind, at p: V2, storey: Int) -> UUID? {
        guard let near = walls.filter({ $0.storey == storey && $0.length > 0.05 }).map({ ($0, Self.gap(p, $0)) }).min(by: { $0.1 < $1.1 }) else { return nil }
        let inside = rooms.first { $0.storey == storey && Polygon.contains($0.outline, p) }
        if kind.isFree {
            guard let r = inside else { return nil }
            var f = Fixture(id: UUID(), kind: kind, room: r.id, height: min(kind.usualHeight, r.height))
            if kind != .drain { f.height = r.height }
            f.spot = p / scale
            try? change { e, _ in e.fixtures.append(f) }
            return f.id
        }
        // Entre deux pièces, le mur de celle où l'on a touché.
        let w = walls.filter { $0.room == inside?.id && $0.length > 0.05 }.min { Self.gap(p, $0) < Self.gap(p, $1) } ?? near.0
        var f = Fixture(id: UUID(), kind: kind, room: w.room, wall: w.id, height: min(kind.usualHeight, w.height))
        f.along = Self.along(p, w)
        try? change { e, _ in e.fixtures.append(f) }
        return f.id
    }
    /// Glisse un équipement jusqu'au point touché, sans changer de mur ni de pièce.
    public mutating func move(_ fixture: UUID, to p: V2) {
        guard let f = fixtures.first(where: { $0.id == fixture }) else { return }
        let w = walls.first { $0.id == f.wall }, k = scale
        if w == nil, let r = rooms.first(where: { $0.id == f.room }), !Polygon.contains(r.outline, p) { return }
        try? change { e, _ in
            guard let i = e.fixtures.firstIndex(where: { $0.id == fixture }) else { return }
            if let w { e.fixtures[i].along = Self.along(p, w) } else { e.fixtures[i].spot = p / k }
        }
    }
    public mutating func set(_ fixture: UUID, height: Double? = nil, note: String? = nil) {
        try? change { e, _ in
            guard let i = e.fixtures.firstIndex(where: { $0.id == fixture }) else { return }
            if let height, height >= 0, height < 20 { e.fixtures[i].height = height }
            if let note { e.fixtures[i].note = String(note.prefix(80)) }
        }
    }
    /// Distance au coin le plus proche, comme on la mesure sur place. `nil` : pas sur un mur.
    public func corner(of f: Fixture) -> Double? {
        guard let w = walls.first(where: { $0.id == f.wall }) else { return nil }
        let a = min(max(0, f.along), w.length)
        return min(a, w.length - a)
    }

    /// Vraie longueur d'un mur ou d'une ouverture déjà changés à la main : c'est la retouche qui s'ajuste, pas l'échelle du scan.
    mutating func fit(_ target: UUID, to actual: Double) throws -> Bool {
        if var h = hole(target), edits.holes[target] != nil {
            guard actual.isFinite else { throw EditError.doesNotFit }
            h.along += (h.width - actual) / 2; h.width = actual
            try place(h, as: target)
            return true
        }
        guard stretched.contains(target), let w = walls.first(where: { $0.id == target }), w.length > 0 else { return false }
        guard actual.isFinite, 0.5...2 ~= actual / w.length else { throw CheckError.unlikely(w.length) }
        let u = (w.end - w.start) / w.length
        // Le mur déplacé qui ferme celui-ci.
        guard let end = walls.filter({ $0.room == w.room && $0.id != target && edits.pushes[$0.id] != nil }).min(by: { min(Self.gap(w.start, $0), Self.gap(w.end, $0)) < min(Self.gap(w.start, $1), Self.gap(w.end, $1)) }),
              let out = outward(end.id), abs(dotted(out, u)) > 0.2 else { return false }
        try push(end.id, by: (actual - w.length) / abs(dotted(out, u)))
        return true
    }

    // MARK: Affichage

    /// Du coin gauche au bord gauche de l'ouverture, face au mur depuis la pièce.
    public func fromLeft(_ h: Hole) -> Double { startsLeft(h.wall) ? h.along : (walls.first { $0.id == h.wall }?.length ?? 0) - h.along - h.width }
    public func moved(_ h: Hole, fromLeft d: Double) -> Hole {
        var h = h
        h.along = startsLeft(h.wall) ? d : (walls.first { $0.id == h.wall }?.length ?? 0) - d - h.width
        return h
    }
    private func startsLeft(_ wall: UUID) -> Bool {
        guard let w = walls.first(where: { $0.id == wall }), let o = outward(wall) else { return true }
        return cross(w.end - w.start, o) < 0
    }
    /// « ± 3 cm », ou « modifié » : la marge du scan ne dit plus rien d'un mur déplacé à la main.
    public func marginText(wall id: UUID) -> String { isEdited(id) ? "modifié" : "± " + Units.centimetres(margin(wall: id)) }
    public func marginText(area room: UUID) -> String { isEdited(room) ? "modifié" : "± " + Units.squareMetres(margin(area: room)) }
    public func marginText(opening o: Opening) -> String { isEdited(o.id) ? "saisi" : "± " + Units.centimetres(margin(opening: o)) }
    public var areaMarginText: String { edits.pushes.isEmpty ? "± " + Units.squareMetres(areaMargin) : "avec des murs déplacés à la main" }
    /// Nombre de choses changées ou ajoutées à la main.
    public var editCount: Int { edits.pushes.count + edits.holes.count + edits.removed.count + edits.fixtures.count + edits.thickness.count }

    // MARK: Annuler

    public mutating func restore(_ e: Edits) { edits = e; adjust() }

    /// Vrai si cette longueur ou cette surface dépend d'un mur déplacé à la main : la marge du scan ne vaut plus.
    public func isEdited(_ target: UUID) -> Bool {
        if rooms.contains(where: { $0.id == target }) { return walls.contains { $0.room == target && edits.pushes[$0.id] != nil } }
        if openings.contains(where: { $0.id == target }) { return edits.holes[target] != nil }
        return stretched.contains(target)
    }

    // MARK: Calcul

    private static func along(_ p: V2, _ w: Wall) -> Double { min(w.length, max(0, dotted(p - w.start, (w.end - w.start) / w.length))) }
    private static func gap(_ p: V2, _ w: Wall) -> Double { norm(p - w.start - (w.end - w.start) / w.length * along(p, w)) }
    private var scale: Double { 1 + bias.scale }

    /// Direction qui sort de la pièce, pour tirer un mur au doigt.
    public func outward(of wall: UUID) -> V2? { outward(wall) }
    func outward(_ wall: UUID) -> V2? {
        guard let w = walls.first(where: { $0.id == wall }), w.length > 0, let r = rooms.first(where: { $0.id == w.room }) else { return nil }
        let u = (w.end - w.start) / w.length, n = V2(-u.y, u.x), m = (w.start + w.end) / 2
        return Polygon.contains(r.outline, m + n * 0.1) ? -n : n
    }

    /// Applique un changement, ou n'en fait rien s'il rend le plan absurde.
    private mutating func change(_ body: (inout Edits, FloorPlan) -> Void) throws {
        let old = self
        body(&edits, old)
        adjust()
        if let e = flaw(since: old) { self = old; throw e }
    }
    private func flaw(since old: FloorPlan) -> EditError? {
        for (a, b) in zip(old.walls, walls) where !a.isCurved && a.length > 0.05 {
            // Un mur retourné ou réduit à rien : la pièce s'est refermée sur elle-même.
            if dotted(b.end - b.start, a.end - a.start) / a.length < min(0.3, a.length - 1e-6) { return .tooSmall }
        }
        for (a, b) in zip(old.rooms, rooms) where a.area > 0.1 && (b.area < 0.3 || Polygon.signedArea(a.outline) * Polygon.signedArea(b.outline) < 0) { return .tooSmall }
        for o in openings {
            guard let w = walls.first(where: { $0.id == o.wall }), w.length > 0, let h = hole(o.id), let before = old.hole(o.id), let v = old.walls.first(where: { $0.id == o.wall }) else { continue }
            func out(_ h: Hole, _ l: Double) -> Double { max(0, -h.along) + max(0, h.along + h.width - l) }
            if out(h, w.length) > out(before, v.length) + 0.02 { return .hidesOpening }
        }
        return nil
    }

    /// Ouvertures, meubles et équipements d'après les retouches, une fois les murs en place.
    static func dress(_ s: inout Shape, _ e: Edits, scale: Double) -> [Fixture] {
        s.openings.removeAll { e.removed.contains($0.id) }
        s.items.removeAll { e.removed.contains($0.id) }
        for (id, h) in e.holes.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let w = s.walls.first(where: { $0.id == h.wall }), w.length > 0 else { continue }
            let u = (w.end - w.start) / w.length, a = w.start + u * h.along
            let o = Opening(id: id, room: w.room, kind: h.kind, start: a, end: a + u * h.width, base: w.base + h.sill, height: h.height, storey: w.storey, wall: w.id)
            if let i = s.openings.firstIndex(where: { $0.id == id }) { s.openings[i] = o } else { s.openings.append(o) }
        }
        return e.fixtures.compactMap { f in
            var f = f
            if let id = f.wall {
                guard let w = s.walls.first(where: { $0.id == id }), w.length > 0 else { return nil }
                f.position = w.start + (w.end - w.start) / w.length * min(max(0, f.along), w.length); f.storey = w.storey
            } else {
                guard let r = s.rooms.first(where: { $0.id == f.room }) else { return nil }
                f.position = f.spot * scale; f.storey = r.storey
            }
            return f
        }
    }

    /// Repère les faces qui se tournent le dos : c'est là que l'épaisseur d'un mur se mesure.
    func pairs() -> [UUID: [Back]] {
        var out: [UUID: [Back]] = [:]
        let w = walls.filter { !$0.isCurved && $0.length > 0.2 }, way = w.map { outward($0.id) ?? .zero }
        for i in w.indices {
            let u = (w[i].end - w[i].start) / w[i].length
            for j in w.indices where w[j].room != w[i].room && w[j].storey == w[i].storey && dotted(way[i], way[j]) < -0.995 {
                let gap = dotted((w[j].start + w[j].end) / 2 - w[i].start, way[i]), a = dotted(w[j].start - w[i].start, u), b = dotted(w[j].end - w[i].start, u)
                let from = max(0, min(a, b)), to = min(w[i].length, max(a, b))
                if gap > 0.01, gap < 0.6, to - from > 0.3 { out[w[i].id, default: []].append(Back(wall: w[j].id, thickness: gap, from: from, to: to)) }
            }
        }
        return out
    }

    /// Matière des murs d'un niveau : contours à remplir entre deux faces, ou derrière une face d'épaisseur connue.
    public func solids(storey: Int) -> [[V2]] {
        var out: [[V2]] = []
        for w in walls where w.storey == storey && w.length > 0 {
            let u = (w.end - w.start) / w.length
            guard let n = outward(w.id) else { continue }
            for b in backs[w.id] ?? [] where w.id.uuidString < b.wall.uuidString {
                let p = w.start + u * b.from, q = w.start + u * b.to
                out.append([p, q, q + n * b.thickness, p + n * b.thickness])
            }
            guard backs[w.id] == nil, let t = edits.thickness[w.id], let r = rooms.first(where: { $0.id == w.room }) else { continue }
            // Aux coins saillants, le mur continue jusqu'à la face extérieure du voisin.
            let before = Polygon.contains(r.outline, w.start - u * 0.05 - n * 0.02) ? 0 : t, after = Polygon.contains(r.outline, w.end + u * 0.05 - n * 0.02) ? 0 : t
            let p = w.start - u * before, q = w.end + u * after
            out.append([p, q, q + n * t, p + n * t])
        }
        return out
    }
}
