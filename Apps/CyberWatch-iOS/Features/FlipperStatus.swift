import Foundation
import WatchBridge

/// Dernier état du Flipper lu, conservé pour l'alimenter dans le tableau de bord (iPhone et Watch).
struct FlipperStatus: Codable {
    var name: String
    var firmware: String?
    var custom: String?
    var battery: String?
    var date: Date

    static let key = "flipper.lastStatus"
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) } }
    static func load() -> FlipperStatus? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(FlipperStatus.self, from: d)
    }
    var item: DashboardSnapshot.Item {
        let detail = [custom ?? firmware, battery].compactMap { $0 }.joined(separator: " · ")
        return .init(id: "flipper", title: name, detail: detail.isEmpty ? "Lu \(date.formatted(.relative(presentation: .named)))" : detail, severity: nil)
    }
}
