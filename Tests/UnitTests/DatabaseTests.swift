#if canImport(SwiftData)
@testable import Database
import SwiftData
import XCTest

@MainActor
final class DatabaseTests: XCTestCase {
    func testPurgeForgetsOldDevicesOnly() throws {
        let r = Repository(container: try CyberDatabase.container(inMemory: true)), old = Date.now.addingTimeInterval(-200 * 86400)
        for (name, seen) in [("ancien", old), ("récent", .now)] {
            r.context.insert(BluetoothDeviceRecord(uuid: UUID(), name: name, services: [], company: nil, lastRSSI: -60, seen: seen))
        }
        try r.save()
        try r.purge()
        XCTAssertEqual(try r.fetch(nil as Predicate<BluetoothDeviceRecord>?).map(\.name), ["récent"])
        XCTAssertEqual(try r.settings().retentionDays, 90)
    }
    /// La mise à jour travaille sur une copie, une seule fois : l'ancien fichier n'est jamais modifié.
    func testPreviousDatabaseIsCopiedOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func read(_ n: String) -> String? { try? String(contentsOf: folder.appending(path: n), encoding: .utf8) }
        func write(_ n: String, _ t: String) throws { try Data(t.utf8).write(to: folder.appending(path: n)) }
        try CyberDatabase.adoptPrevious(in: folder)
        XCTAssertNil(read("Carnet.store"), "rien à reprendre")
        try write("CyberWatch.store", "base"); try write("CyberWatch.store-wal", "journal")
        // Reste d'une copie interrompue.
        try write("Carnet.store-shm", "périmé")
        try CyberDatabase.adoptPrevious(in: folder)
        XCTAssertEqual([read("Carnet.store"), read("Carnet.store-wal"), read("Carnet.store-shm")], ["base", "journal", nil])
        try write("Carnet.store", "nouvelle")
        try CyberDatabase.adoptPrevious(in: folder)
        XCTAssertEqual(read("Carnet.store"), "nouvelle")
        XCTAssertEqual(read("CyberWatch.store"), "base")
    }
}
#endif
