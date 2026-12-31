import AppIntents

/// Écran demandé par Siri, l'app Raccourcis ou le bouton Action de l'iPhone. `RootView` l'ouvre dès que l'app est déverrouillée.
@Observable
final class PhoneRouter {
    static let shared = PhoneRouter()
    var wanted: Door.Kind?
}

/// Ouvre l'écran, sans rien démarrer : le bouton Action se presse par accident.
nonisolated struct FreeScanIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan 3D libre"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { PhoneRouter.shared.wanted = .scan; return .result() }
}
nonisolated struct FloorPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan d'un bâtiment"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { PhoneRouter.shared.wanted = .plan; return .result() }
}
nonisolated struct MeterIntent: AppIntent {
    static let title: LocalizedStringResource = "Mesurer"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { PhoneRouter.shared.wanted = .meter; return .result() }
}

nonisolated struct PhoneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FreeScanIntent(), phrases: ["Scanner avec \(.applicationName)", "Scan 3D avec \(.applicationName)"], shortTitle: "Scan 3D", systemImageName: "cube.transparent")
        AppShortcut(intent: FloorPlanIntent(), phrases: ["Plan avec \(.applicationName)", "Scanner un bâtiment avec \(.applicationName)"], shortTitle: "Plan", systemImageName: "house.lodge")
        AppShortcut(intent: MeterIntent(), phrases: ["Mesurer avec \(.applicationName)", "Mètre \(.applicationName)"], shortTitle: "Mesurer", systemImageName: "ruler")
    }
}
