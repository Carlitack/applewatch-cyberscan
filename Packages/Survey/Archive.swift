import Foundation

public struct Building: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, name: String, createdAt: Date, plan: FloorPlan
    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), plan: FloorPlan) { self.id = id; self.name = name; self.createdAt = createdAt; self.plan = plan }
}

public struct KeptMeasure: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, name: String, date: Date, measure: Measure
    public init(id: UUID = UUID(), name: String, date: Date = Date(), measure: Measure) { self.id = id; self.name = name; self.date = date; self.measure = measure }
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
        #if canImport(Darwin)
        var url = raw(id), v = URLResourceValues()
        v.isExcludedFromBackup = true
        try url.setResourceValues(v)
        #endif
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

    private var kept: URL { directory.appending(path: "mesures.json") }
    public func measures() throws -> [KeptMeasure] {
        guard FileManager.default.fileExists(atPath: kept.path) else { return [] }
        return try JSONDecoder().decode([KeptMeasure].self, from: Data(contentsOf: kept))
    }
    public func save(_ m: [KeptMeasure]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(JSONEncoder().encode(m), to: kept)
    }

    private func write(_ d: Data, to url: URL) throws {
        #if canImport(Darwin)
        try d.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try d.write(to: url, options: .atomic)
        #endif
    }
}
