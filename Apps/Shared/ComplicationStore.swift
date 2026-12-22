import CyberCore
import Foundation
import WatchBridge

/// Partage du dernier instantané entre l'app Watch et ses complications, via l'App Group.
enum ComplicationStore {
    static let group = "group.com.carlitack.cyberwatch"
    private static let key = "snapshot"
    static func save(_ s: DashboardSnapshot) {
        UserDefaults(suiteName: group)?.set(try? JSONEncoder().encode(s), forKey: key)
    }
    static func load() -> DashboardSnapshot? {
        UserDefaults(suiteName: group)?.data(forKey: key).flatMap { try? JSONDecoder().decode(DashboardSnapshot.self, from: $0) }
    }
}
