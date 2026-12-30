import Foundation

public struct Building: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, name: String, createdAt: Date, plan: FloorPlan
    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), plan: FloorPlan) { self.id = id; self.name = name; self.createdAt = createdAt; self.plan = plan }
}

public struct KeptMeasure: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, name: String, date: Date, measure: Measure
    public init(id: UUID = UUID(), name: String, date: Date = Date(), measure: Measure) { self.id = id; self.name = name; self.date = date; self.measure = measure }
}

/// Scan 3D libre : la surface en couleurs est dans un fichier à côté.
public struct Capture: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, name: String, createdAt: Date
    /// Largeur, hauteur et profondeur, surface totale, nombre de points, et finesse choisie, en mètres.
    public var size: V3, area: Double, points: Int, voxel: Double
    /// Angle dont la surface a été tournée pour s'aligner sur les murs.
    public var turn: Float?
    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), skin: Skin, voxel: Double, turn: Float? = nil) {
        self.id = id; self.name = name; self.createdAt = createdAt; self.voxel = voxel; self.turn = turn
        let b = skin.bounds, d = b.max - b.min
        size = V3(Double(d.x), Double(d.y), Double(d.z)); area = skin.area; points = skin.positions.count
    }
}

/// Plans gardés sur l'iPhone, un dossier par bâtiment. Illisibles tant que l'iPhone est verrouillé.
public struct SurveyArchive: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    private func folder(_ id: UUID) -> URL { directory.appending(path: id.uuidString) }
    /// Modèle 3D d'Apple, avec le mobilier.
    public func model(_ id: UUID) -> URL { folder(id).appending(path: "batiment.usdz") }
    public func hasModel(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: model(id).path) }

    private func raw(_ id: UUID) -> URL { folder(id).appending(path: "releve.cwscan") }
    public func hasRecording(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: raw(id).path) }
    public func recording(_ id: UUID) throws -> Data { try Data(contentsOf: raw(id)) }
    /// Volumineux, et inutile pour lire le plan : absent des sauvegardes iCloud.
    public func save(_ r: Recording, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        try write(r.data, to: raw(id))
        try keepLocal(raw(id))
    }

    /// Du plus récent au plus ancien. Un plan illisible est laissé en place, sans cacher les autres.
    public func load() throws -> [Building] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .compactMap { try? JSONDecoder().decode(Building.self, from: Data(contentsOf: $0.appending(path: "plan.json"))) }
            .sorted { $0.createdAt > $1.createdAt }
    }
    public func save(_ b: Building) throws {
        try FileManager.default.createDirectory(at: folder(b.id), withIntermediateDirectories: true)
        try write(JSONEncoder().encode(b), to: folder(b.id).appending(path: "plan.json"))
    }
    public func delete(_ id: UUID) throws {
        guard FileManager.default.fileExists(atPath: folder(id).path) else { return }
        try FileManager.default.removeItem(at: folder(id))
    }

    // MARK: Scans 3D

    private var captures: URL { directory.appending(path: "Scans") }
    public func skin(_ id: UUID) -> URL { captures.appending(path: id.uuidString).appending(path: "scan.ply") }
    public func thumbnail(_ id: UUID) -> URL { captures.appending(path: id.uuidString).appending(path: "apercu.jpg") }
    public func save(thumbnail: Data, for id: UUID) throws { try write(thumbnail, to: self.thumbnail(id)) }
    /// La surface d'abord : la fiche n'existe que si le scan est entier.
    public func save(_ c: Capture, _ skin: Skin) throws {
        try FileManager.default.createDirectory(at: captures.appending(path: c.id.uuidString), withIntermediateDirectories: true)
        try write(skin.data(.ply), to: self.skin(c.id))
        try save(c)
    }
    public func save(_ c: Capture) throws { try write(JSONEncoder().encode(c), to: captures.appending(path: c.id.uuidString).appending(path: "scan.json")) }
    public func loadCaptures() throws -> [Capture] {
        guard FileManager.default.fileExists(atPath: captures.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: captures, includingPropertiesForKeys: nil)
            .compactMap { try? JSONDecoder().decode(Capture.self, from: Data(contentsOf: $0.appending(path: "scan.json"))) }
            .sorted { $0.createdAt > $1.createdAt }
    }
    public func loadSkin(_ id: UUID) throws -> Skin { try Skin(ply: Data(contentsOf: skin(id), options: .mappedIfSafe)) }
    public func deleteCapture(_ id: UUID) throws {
        let f = captures.appending(path: id.uuidString)
        if FileManager.default.fileExists(atPath: f.path) { try FileManager.default.removeItem(at: f) }
    }

    // MARK: Photos d'un scan

    private func home(_ id: UUID) -> URL { captures.appending(path: id.uuidString) }
    static func number(_ i: Int) -> String { let s = String(i); return String(repeating: "0", count: max(0, 4 - s.count)) + s }
    public func photo(_ id: UUID, _ i: Int) -> URL { home(id).appending(path: "photo-\(Self.number(i)).jpg") }
    public func viewpoints(_ id: UUID) -> [Viewpoint] { (try? JSONDecoder().decode([Viewpoint].self, from: Data(contentsOf: home(id).appending(path: "photos.json")))) ?? [] }
    public func save(_ v: [Viewpoint], for id: UUID) throws { try write(JSONEncoder().encode(v), to: home(id).appending(path: "photos.json")) }
    /// Range les photos prises pendant le scan, dans l'ordre de leurs positions. Volumineuses : absentes des sauvegardes iCloud.
    public func take(photos: [URL], _ v: [Viewpoint], for id: UUID) throws {
        for (i, u) in photos.enumerated() { try FileManager.default.moveItem(at: u, to: photo(id, i)); try keepLocal(photo(id, i)) }
        try save(v, for: id)
    }
    /// Une copie retouchée garde les photos, et la surface d'avant : elle seule dit ce qui cachait quoi.
    public func copyPhotos(from a: UUID, to b: UUID, before skin: Skin) throws {
        let v = viewpoints(a)
        guard !v.isEmpty else { return }
        for i in v.indices { try FileManager.default.copyItem(at: photo(a, i), to: photo(b, i)); try keepLocal(photo(b, i)) }
        try write(skin.data(.ply), to: home(b).appending(path: "decor.ply"))
        try save(v, for: b)
    }
    public func isRetouched(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: home(id).appending(path: "decor.ply").path) }
    /// Surface entière au moment des photos, si le scan a été retouché depuis.
    public func decor(_ id: UUID) -> Skin? { try? Skin(ply: Data(contentsOf: home(id).appending(path: "decor.ply"))) }

    private func painted(_ id: UUID) -> URL { home(id).appending(path: "habillage.bin") }
    private func page(_ id: UUID, _ i: Int) -> URL { home(id).appending(path: "page-\(i).jpg") }
    public func hasPainting(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: painted(id).path) }
    /// Photos gardées mais pas encore posées : le calcul a été interrompu.
    public func awaitsPainting(_ id: UUID) -> Bool { !hasPainting(id) && viewpoints(id).count >= Painter.few }
    /// Les images d'abord : l'habillage n'existe que s'il est entier.
    public func save(_ p: Painting, pages: [Data], for id: UUID) throws {
        for (i, d) in pages.enumerated() { try write(d, to: page(id, i)) }
        try write(p.data, to: painted(id))
    }
    public func painting(_ id: UUID) throws -> (painting: Painting, pages: [Data]) {
        let p = try Painting(data: Data(contentsOf: painted(id)))
        return (p, try p.pages.indices.map { try Data(contentsOf: page(id, $0)) })
    }

    /// Fichier à partager. `to` : son emplacement.
    public func export(_ id: UUID, _ f: PhotoFormat, to url: URL) throws {
        if f == .photos { return try Zip.write(Viewpoint.bundle(viewpoints(id), cloud: loadSkin(id)) { [self] in try Data(contentsOf: photo(id, $0)) }, to: url) }
        let (p, pages) = try painting(id)
        switch f {
        case .glb: try write(p.glb(pages), to: url)
        case .obj: try Zip.write(p.obj(pages), to: url)
        default: try Zip.write(p.usdz(pages), to: url, align: 64)
        }
    }
    private func keepLocal(_ u: URL) throws {
        #if canImport(Darwin)
        var url = u, v = URLResourceValues()
        v.isExcludedFromBackup = true
        try url.setResourceValues(v)
        #endif
    }

    private var kept: URL { directory.appending(path: "mesures.json") }
    public func measures() throws -> [KeptMeasure] {
        guard FileManager.default.fileExists(atPath: kept.path) else { return [] }
        return try JSONDecoder().decode([KeptMeasure].self, from: Data(contentsOf: kept))
    }
    public func save(_ m: [KeptMeasure]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(JSONEncoder().encode(m), to: kept)
    }

    func write(_ d: Data, to url: URL) throws {
        #if canImport(Darwin)
        try d.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try d.write(to: url, options: .atomic)
        #endif
    }
}
