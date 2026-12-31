import Foundation

/// Note épinglée à un endroit précis d'un plan ou d'un scan, avec ses photos et ses mémos vocaux.
public struct Pin: Codable, Sendable, Equatable, Identifiable {
    public struct Memo: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID, date: Date, seconds: Double
        public init(id: UUID = UUID(), date: Date = Date(), seconds: Double) { self.id = id; self.date = date; self.seconds = seconds }
    }
    public var id: UUID, title: String, note: String, date: Date
    /// Sur un plan : x et y non corrigés, puis la hauteur au-dessus du sol. Sur un scan : la surface gardée, sans le réglage au mètre ruban.
    public var place: V3, storey: Int?
    public var photos: [UUID], memos: [Memo]
    public init(id: UUID = UUID(), title: String = "", note: String = "", date: Date = Date(), place: V3, storey: Int? = nil, photos: [UUID] = [], memos: [Memo] = []) {
        self.id = id; self.title = title; self.note = note; self.date = date; self.place = place; self.storey = storey; self.photos = photos; self.memos = memos
    }
    /// Ce qu'on lit dans une liste : le titre, sinon le début de la note.
    public func name(_ number: Int) -> String {
        for t in [title] + note.split(whereSeparator: \.isNewline).map(String.init) { let s = t.trimmingCharacters(in: .whitespacesAndNewlines); if !s.isEmpty { return String(s.prefix(60)) } }
        return "Note \(number)"
    }
    var files: [String] { photos.map { SurveyArchive.name($0, .photo) } + memos.map { SurveyArchive.name($0.id, .memo) } }
}

extension FloorPlan {
    /// Où dessiner cette note sur le plan affiché : elle suit les corrections au mètre.
    public func spot(of p: Pin) -> V2 { V2(p.place.x, p.place.y) * scale }
    /// Épingle à cet endroit du plan affiché.
    public func pinned(at p: V2, storey: Int, height: Double = 0) -> Pin { Pin(place: V3(p.x / scale, p.y / scale, height), storey: storey) }
    /// Épingle à un endroit vu pendant le scan, dans le repère de l'appareil. Vide pour un plan d'avant, ou sans pièce.
    public func pinned(seen p: V3) -> Pin? {
        guard let mount else { return nil }
        let q = mount.spot(p), flat = V2(q.x, q.y)
        // Le sol sous ce point : la pièce qui l'entoure, sinon le niveau juste en dessous.
        let below = rooms.filter { $0.base <= q.z + 0.3 }, around = below.filter { Polygon.contains($0.outline, flat) }
        guard let r = (around.isEmpty ? below : around).max(by: { $0.base < $1.base }) ?? rooms.min(by: { $0.base < $1.base }) else { return nil }
        return Pin(place: V3(q.x, q.y, max(0, q.z - r.base)), storey: r.storey)
    }
    /// Pièce où se trouve cette note.
    public func room(of p: Pin) -> Room? { let s = spot(of: p); return rooms.first { $0.storey == p.storey && Polygon.contains($0.outline, s) } }
}
extension Capture {
    public func spot(of p: Pin) -> V3 { p.place * factor }
    /// Épingle à cet endroit du scan affiché, à sa taille réglée.
    public func pinned(at p: V3) -> Pin { Pin(place: p / factor) }
}
extension Pin {
    /// Suit une surface tournée autour de la verticale, de l'axe x vers l'axe z.
    public func turned(_ a: Double) -> Pin {
        var p = self
        p.place = V3(place.x * cos(a) - place.z * sin(a), place.y, place.x * sin(a) + place.z * cos(a))
        return p
    }
}

extension SurveyArchive {
    /// Où sont rangées des notes : avec un plan, ou avec un scan 3D.
    public enum Shelf: Sendable, Equatable { case plan(UUID), scan(UUID) }
    public enum Attachment: String, Sendable, CaseIterable { case photo = "jpg", memo = "m4a" }
    static let pinFile = "reperes.json"

    static func name(_ id: UUID, _ a: Attachment) -> String { "repere-\(id.uuidString).\(a.rawValue)" }
    /// Seuls un identifiant et une terminaison connus font une pièce jointe.
    static func isAttachment(_ n: String) -> Bool {
        guard n.hasPrefix("repere-") else { return false }
        return Attachment.allCases.contains { a in
            guard n.hasSuffix(".\(a.rawValue)"), let id = UUID(uuidString: String(n.dropFirst(7).dropLast(a.rawValue.count + 1))) else { return false }
            return n == name(id, a)
        }
    }
    private func shelf(_ s: Shelf) -> URL { switch s { case .plan(let id): directory.appending(path: id.uuidString); case .scan(let id): home(id) } }
    public func attachment(_ id: UUID, _ a: Attachment, on s: Shelf) -> URL { shelf(s).appending(path: Self.name(id, a)) }

    /// De la plus ancienne à la plus récente : leur numéro ne change pas quand on en ajoute.
    public func pins(on s: Shelf) -> [Pin] { ((try? JSONDecoder().decode([Pin].self, from: Data(contentsOf: shelf(s).appending(path: Self.pinFile)))) ?? []).sorted { $0.date < $1.date } }
    /// Écrit la liste, puis efface les pièces jointes que plus rien ne montre.
    public func save(_ pins: [Pin], on s: Shelf) throws {
        let folder = shelf(s), used = Set(pins.flatMap(\.files))
        try write(JSONEncoder().encode(pins), to: folder.appending(path: Self.pinFile))
        for n in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where Self.isAttachment(n) && !used.contains(n) { try? FileManager.default.removeItem(at: folder.appending(path: n)) }
    }
    public func save(photo d: Data, _ id: UUID, on s: Shelf) throws { try write(d, to: attachment(id, .photo, on: s)) }

    /// Copie des notes vers un autre scan. `move` donne leur nouvelle place, ou rien si elles n'y sont plus.
    public func copyPins(from a: UUID, to b: UUID, _ move: (V3) -> V3?) throws {
        let m = FileManager.default
        var out = pins(on: .scan(b))
        for var p in pins(on: .scan(a)) {
            guard let q = move(p.place) else { continue }
            p.place = q
            // Un nouvel identifiant : les deux scans gardent chacun leurs notes.
            p.id = UUID()
            for f in p.files where m.fileExists(atPath: home(a).appending(path: f).path) && !m.fileExists(atPath: home(b).appending(path: f).path) { try m.copyItem(at: home(a).appending(path: f), to: home(b).appending(path: f)) }
            out.append(p)
        }
        if !out.isEmpty { try save(out, on: .scan(b)) }
    }
    /// Le scan montré n'est plus le même, relevé ou redressé : chaque note rejoint le même endroit de la surface.
    public func movePins(_ id: UUID, from a: Capture.Shape, to b: Capture.Shape) throws {
        var p = pins(on: .scan(id))
        guard !p.isEmpty, a != b else { return }
        let old = try loadSkin(id, a), new = try loadSkin(id, b)
        for i in p.indices { if let q = new.counterpart(of: p[i].place, on: old) { p[i].place = q } }
        try save(p, on: .scan(id))
    }
}
