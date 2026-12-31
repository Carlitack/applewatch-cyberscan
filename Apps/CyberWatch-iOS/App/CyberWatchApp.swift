import CyberDesign
import Database
import SwiftData
import SwiftUI

@main
struct CyberWatchApp: App {
    @State private var launch = Launch()
    @Environment(\.scenePhase) private var phase
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    var body: some Scene {
        WindowGroup {
            Group {
                switch launch.state {
                case .ready(let app):
                    RootView().environment(app).modelContainer(app.container)
                case .failed(let reason):
                    // Ne jamais effacer une base illisible à l'insu de l'utilisateur.
                    ContentUnavailableView("Base de données inaccessible", systemImage: "externaldrive.badge.xmark", description: Text(reason))
                }
            }
            .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
            .tint(CW.tint)
        }
        .onChange(of: phase) { _, new in
            guard case .ready(let app) = launch.state else { return }
            app.scenePhaseChanged(to: new)
        }
    }
}

/// Clair ou sombre : comme l'iPhone, sauf si l'on préfère fixer l'un des deux.
enum Appearance: String, CaseIterable {
    static let key = "appearance"
    case system, light, dark
    var title: String { switch self { case .system: "Automatique"; case .light: "Clair"; case .dark: "Sombre" } }
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

@Observable
final class Launch {
    enum State { case ready(AppModel), failed(String) }
    let state: State

    init() {
        do {
            let testing = ProcessInfo.processInfo.arguments.contains("-uiTesting")
            let app = try AppModel(container: CyberDatabase.container(inMemory: testing), testing: testing)
            // Activation dès le lancement : la montre peut réveiller l'app en arrière-plan, sans interface.
            app.start()
            state = .ready(app)
        } catch { state = .failed(error.localizedDescription) }
    }
}
