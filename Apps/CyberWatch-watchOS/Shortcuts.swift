import AppIntents

/// Écran demandé par un raccourci, Siri ou le bouton Action.
@Observable
final class WatchRouter {
    enum Screen: String, Identifiable {
        case radar, internet, sites, cve
        case level, magnet, compass, baro, sound, steps, shake, chrono
        var id: String { rawValue }
    }
    static let shared = WatchRouter()
    var screen: Screen?
}

nonisolated struct OpenRadarIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir le radar Bluetooth"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        WatchRouter.shared.screen = .radar
        return .result()
    }
}
nonisolated struct TestConnectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Tester ma connexion"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        await WatchTools.shared.testInternet()
        return .result(dialog: "\(WatchTools.shared.internet?.summary ?? "Test impossible")")
    }
}
nonisolated struct CheckSitesIntent: AppIntent {
    static let title: LocalizedStringResource = "Vérifier mes sites"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = WatchTools.shared
        guard !t.sites.isEmpty else { return .result(dialog: "Ajoutez d'abord un site dans CYBER WATCH.") }
        await t.checkAll()
        let bad = t.sites.filter { $0.report.map { $0.verdict != .good } ?? true }
        return .result(dialog: bad.isEmpty ? "Tous vos sites répondent." : "À regarder : \(bad.map(\.host).joined(separator: ", "))")
    }
}

nonisolated struct CyberWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenRadarIntent(), phrases: ["Ouvrir le radar \(.applicationName)"], shortTitle: "Radar", systemImageName: "dot.radiowaves.left.and.right")
        AppShortcut(intent: TestConnectionIntent(), phrases: ["Tester ma connexion avec \(.applicationName)"], shortTitle: "Connexion", systemImageName: "bolt.horizontal")
        AppShortcut(intent: CheckSitesIntent(), phrases: ["Vérifier mes sites avec \(.applicationName)"], shortTitle: "Sites", systemImageName: "globe")
    }
}
