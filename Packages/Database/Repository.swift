#if canImport(SwiftData)
import Foundation
import SwiftData

/// Réglages et appareils Bluetooth déjà entendus. Les plans, la carte et les trajets ont leurs propres fichiers.
/// Seuls des ajouts optionnels ou dotés d'une valeur par défaut sont permis (migration légère automatique) :
/// `Scripts/upgrade-test.sh` vérifie la mise à jour réelle.
public enum SchemaV2: VersionedSchema {
    public static let versionIdentifier = Schema.Version(2, 0, 0)
    public static var models: [any PersistentModel.Type] { [BluetoothDevice.self, ApplicationSettings.self] }

    @Model public final class BluetoothDevice {
        /// Identifiant CoreBluetooth, propre à cet iPhone.
        @Attribute(.unique) public var uuid: UUID
        public var name: String
        public var services: [String]
        public var company: String?
        public var lastRSSI: Int
        public var firstSeen: Date
        public var lastSeen: Date
        public init(uuid: UUID, name: String, services: [String], company: String?, lastRSSI: Int, seen: Date) {
            self.uuid = uuid; self.name = name; self.services = services; self.company = company
            self.lastRSSI = lastRSSI; firstSeen = seen; lastSeen = seen
        }
    }

    @Model public final class ApplicationSettings {
        @Attribute(.unique) public var key: String
        public var appLock: Bool
        public var retentionDays: Int
        public init() { key = "default"; appLock = false; retentionDays = 90 }
    }
}
public typealias BluetoothDeviceRecord = SchemaV2.BluetoothDevice
public typealias SettingsRecord = SchemaV2.ApplicationSettings

public enum CyberDatabase {
    /// Jusqu'à la version 2137, ce fichier portait aussi le réseau, les serveurs et le pentest. Il n'est plus jamais ouvert ni modifié.
    public static let previousName = "CyberWatch"
    static let name = "Carnet"

    public static func container(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV2.self), folder = URL.applicationSupportDirectory
        if !inMemory {
            // Absent au tout premier lancement : CoreData s'en remet, mais après une longue série d'erreurs.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try adoptPrevious(in: folder)
        }
        let configuration = ModelConfiguration(name, schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        // Sans plan : la migration légère automatique retire d'elle-même les tables qui ne servent plus.
        return try ModelContainer(for: schema, configurations: configuration)
    }

    /// Reprend réglages et historique Bluetooth sur une copie : l'original reste intact, une version précédente saurait encore le lire.
    static func adoptPrevious(in folder: URL) throws {
        let files = FileManager.default, target = folder.appending(path: "\(name).store"), old = folder.appending(path: "\(previousName).store")
        guard !files.fileExists(atPath: target.path), files.fileExists(atPath: old.path) else { return }
        // Le fichier principal en dernier : sa présence veut dire que la copie est complète.
        for suffix in ["-wal", "-shm", ""] {
            let from = folder.appending(path: "\(previousName).store\(suffix)"), to = folder.appending(path: "\(name).store\(suffix)")
            try? files.removeItem(at: to)
            if files.fileExists(atPath: from.path) { try files.copyItem(at: from, to: to) }
        }
    }
}

/// Toutes les écritures passent ici ; les vues lisent avec `@Query`.
@MainActor
public final class Repository {
    public let context: ModelContext
    /// Retenu explicitement : `mainContext` ne garde pas son conteneur en vie.
    private let container: ModelContainer
    public init(container: ModelContainer) { self.container = container; context = container.mainContext }

    public func fetch<T: PersistentModel>(_ predicate: Predicate<T>? = nil, sort: [SortDescriptor<T>] = [], limit: Int? = nil) throws -> [T] {
        var d = FetchDescriptor(predicate: predicate, sortBy: sort)
        d.fetchLimit = limit
        return try context.fetch(d)
    }
    public func save() throws { if context.hasChanges { try context.save() } }

    public func settings() throws -> SettingsRecord {
        if let s = try fetch(nil as Predicate<SettingsRecord>?, limit: 1).first { return s }
        let s = SettingsRecord()
        context.insert(s)
        try save()
        return s
    }

    /// Oublie les appareils Bluetooth non revus depuis la durée choisie. Les plans et la carte ne sont jamais purgés.
    public func purge(now: Date = Date()) throws {
        let limit = now.addingTimeInterval(-Double(try settings().retentionDays) * 86400)
        try fetch(#Predicate<BluetoothDeviceRecord> { $0.lastSeen < limit }).forEach(context.delete)
        try save()
    }
}
#endif
