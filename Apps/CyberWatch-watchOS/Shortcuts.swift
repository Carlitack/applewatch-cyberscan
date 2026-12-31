import AppIntents

/// Écran demandé par un raccourci, Siri ou le bouton Action.
@Observable
final class WatchRouter {
    enum Screen: String, Identifiable {
        case radar, level, magnet, compass, baro, sound, steps, shake, chrono, sweep, waypoint, diagnostic, heart, map, cyma, survey, plans, outing, settings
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
nonisolated struct SweepIntent: AppIntent {
    static let title: LocalizedStringResource = "Balayer la pièce"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        WatchRouter.shared.screen = .sweep
        return .result()
    }
}
nonisolated struct WaypointIntent: AppIntent {
    static let title: LocalizedStringResource = "Retour au point"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        WatchRouter.shared.screen = .waypoint
        return .result()
    }
}
/// Ouvre l'écran de départ, ou la sortie en cours. Rien ne démarre seul : le bouton Action se presse par accident.
nonisolated struct OutingIntent: AppIntent {
    static let title: LocalizedStringResource = "Sortie GPS"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        WatchRouter.shared.screen = .outing
        return .result()
    }
}
nonisolated struct MetalIntent: AppIntent {
    static let title: LocalizedStringResource = "Détecteur de métal"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        WatchRouter.shared.screen = .magnet
        return .result()
    }
}
/// Télécommande du scan ou du mètre ouvert sur l'iPhone.
nonisolated struct SurveyIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan 3D"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        WatchRouter.shared.screen = .survey
        return .result()
    }
}

/// Les deux mains tiennent l'iPhone : le scan se pilote à la voix. L'app s'ouvre, demande à l'iPhone ce qui est possible, puis transmet.
nonisolated struct StartScanIntent: AppIntent {
    static let title: LocalizedStringResource = "Commencer le scan"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { WatchRouter.shared.screen = .survey; WatchModel.shared.say(.start); return .result() }
}
nonisolated struct PauseScanIntent: AppIntent {
    static let title: LocalizedStringResource = "Mettre le scan en pause"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { WatchRouter.shared.screen = .survey; WatchModel.shared.say(.pause); return .result() }
}
nonisolated struct FinishScanIntent: AppIntent {
    static let title: LocalizedStringResource = "Terminer le scan"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { WatchRouter.shared.screen = .survey; WatchModel.shared.say(.finish); return .result() }
}

nonisolated struct CyberWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SurveyIntent(), phrases: ["Plan 3D avec \(.applicationName)"], shortTitle: "Plan 3D", systemImageName: "viewfinder")
        AppShortcut(intent: StartScanIntent(), phrases: ["Commence le scan avec \(.applicationName)", "Commencer le scan avec \(.applicationName)"], shortTitle: "Commencer le scan", systemImageName: "play.fill")
        AppShortcut(intent: PauseScanIntent(), phrases: ["Pause du scan avec \(.applicationName)"], shortTitle: "Pause du scan", systemImageName: "pause.fill")
        AppShortcut(intent: FinishScanIntent(), phrases: ["Termine le scan avec \(.applicationName)", "Terminer le scan avec \(.applicationName)"], shortTitle: "Terminer le scan", systemImageName: "flag.checkered")
        AppShortcut(intent: OpenRadarIntent(), phrases: ["Ouvrir le radar \(.applicationName)"], shortTitle: "Radar", systemImageName: "dot.radiowaves.left.and.right")
        AppShortcut(intent: SweepIntent(), phrases: ["Balayer la pièce avec \(.applicationName)"], shortTitle: "Balayage", systemImageName: "eye")
        AppShortcut(intent: WaypointIntent(), phrases: ["Retour au point avec \(.applicationName)"], shortTitle: "Retour au point", systemImageName: "mappin")
        AppShortcut(intent: OutingIntent(), phrases: ["Sortie avec \(.applicationName)"], shortTitle: "Sortie", systemImageName: "figure.walk")
        AppShortcut(intent: MetalIntent(), phrases: ["Détecteur de métal \(.applicationName)"], shortTitle: "Métal", systemImageName: "wave.3.right")
    }
}
