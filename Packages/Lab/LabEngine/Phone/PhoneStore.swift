#if canImport(SwiftData)
import LabClient
import Foundation
import SwiftData

@Model
final class KeptAnswer {
    @Attribute(.unique) var key: String
    @Attribute(.externalStorage) var data: Data
    var at: Date

    init(key: String, data: Data, at: Date) {
        self.key = key
        self.data = data
        self.at = at
    }
}

@Model
final class WaitingFile {
    @Attribute(.unique) var id: UUID
    var workspace: String
    var name: String
    var note: String
    var collectedAt: Date
    @Attribute(.externalStorage) var content: Data
    var refusal: String?

    init(_ u: PendingUpload) {
        id = u.id
        workspace = u.workspace
        name = u.name
        note = u.note
        collectedAt = u.collectedAt
        content = u.content
        refusal = u.refusal
    }

    var value: PendingUpload { PendingUpload(id: id, workspace: workspace, name: name, note: note, collectedAt: collectedAt, content: content, refusal: refusal) }
}

/// What the phone keeps to work without the server. Signing out erases it.
@ModelActor
public actor PhoneStore: LocalStore {
    /// Older answers than this many are forgotten.
    private static let limit = 400

    /// The phone encrypts the files until its first unlock after a start, and
    /// they are in no backup.
    public static func open(inMemory: Bool = false) throws -> PhoneStore {
        let folder = URL.applicationSupportDirectory.appending(path: "Lab")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var place = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try place.setResourceValues(values)
        let settings = inMemory ? ModelConfiguration(isStoredInMemoryOnly: true)
            : ModelConfiguration(url: folder.appending(path: "store.sqlite"), cloudKitDatabase: .none)
        return PhoneStore(modelContainer: try ModelContainer(for: KeptAnswer.self, WaitingFile.self, configurations: settings))
    }

    // An answer that cannot be kept only costs a request later.
    public func keep(_ data: Data, at: Date, for key: String) {
        do {
            if let old = try answer(key) {
                old.data = data
                old.at = at
            } else {
                modelContext.insert(KeptAnswer(key: key, data: data, at: at))
            }
            try modelContext.save()
            // Counted once saved: an offset ignores what is not, and the new answer went away with the old ones.
            let extra = try modelContext.fetchCount(FetchDescriptor<KeptAnswer>()) - Self.limit
            guard extra > 0 else { return }
            var oldest = FetchDescriptor<KeptAnswer>(sortBy: [SortDescriptor(\.at)])
            oldest.fetchLimit = extra
            for old in try modelContext.fetch(oldest) { modelContext.delete(old) }
            try modelContext.save()
        } catch { modelContext.rollback() }
    }

    private func answer(_ key: String) throws -> KeptAnswer? {
        try modelContext.fetch(FetchDescriptor<KeptAnswer>(predicate: #Predicate { $0.key == key })).first
    }

    public func kept(_ key: String) -> (data: Data, at: Date)? {
        guard let a = try? answer(key) else { return nil }
        return (a.data, a.at)
    }

    public func save(_ upload: PendingUpload) throws {
        if let old = try file(upload.id) { old.refusal = upload.refusal } else { modelContext.insert(WaitingFile(upload)) }
        try modelContext.save()
    }

    private func file(_ id: UUID) throws -> WaitingFile? {
        try modelContext.fetch(FetchDescriptor<WaitingFile>(predicate: #Predicate { $0.id == id })).first
    }

    public func uploads() -> [PendingUpload] {
        ((try? modelContext.fetch(FetchDescriptor<WaitingFile>(sortBy: [SortDescriptor(\.collectedAt)]))) ?? []).map(\.value)
    }

    public func remove(upload id: UUID) throws {
        if let old = try file(id) { modelContext.delete(old) }
        try modelContext.save()
    }

    public func erase() throws {
        for a in try modelContext.fetch(FetchDescriptor<KeptAnswer>()) { modelContext.delete(a) }
        for f in try modelContext.fetch(FetchDescriptor<WaitingFile>()) { modelContext.delete(f) }
        try modelContext.save()
    }
}
#endif
