import CyberCore
import Foundation
import LabCore
import WatchBridge

/// Partage du dernier instantané entre l'app Watch et ses complications, via l'App Group.
enum ComplicationStore {
    private static let declared = "group.com.carlitack.cyberwatch"
    /// AltStore renomme l'App Group et inscrit le nouveau nom dans Info.plist sous « ALTAppGroups ».
    static let group = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first { $0.hasPrefix(declared) } ?? declared
    private static let key = "snapshot"
    static func save(_ s: DashboardSnapshot) {
        UserDefaults(suiteName: group)?.set(try? JSONEncoder().encode(s), forKey: key)
    }
    /// Dernier état du labo, sous une autre clé. Des noms et des nombres, aucun secret.
    static func save(lab s: WristSnapshot?) {
        UserDefaults(suiteName: group)?.set(s.flatMap { try? JSONEncoder().encode($0) }, forKey: "lab")
    }
    static func loadLab() -> WristSnapshot? {
        UserDefaults(suiteName: group)?.data(forKey: "lab").flatMap { try? JSONDecoder().decode(WristSnapshot.self, from: $0) }
    }
    static func load() -> DashboardSnapshot? {
        UserDefaults(suiteName: group)?.data(forKey: key).flatMap { try? JSONDecoder().decode(DashboardSnapshot.self, from: $0) }
    }
}
