import CyberDesign
import Database
import LabScreens
import SwiftData
import SwiftUI

@main
struct CyberWatchApp: App {
    @State private var launch = Launch()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                switch launch.state {
                case .ready(let app):
                    RootView().environment(app).lab(app.lab).modelContainer(app.container)
                case .failed(let reason):
                    // Ne jamais effacer une base illisible à l'insu de l'utilisateur.
                    ContentUnavailableView("Base de données inaccessible", systemImage: "externaldrive.badge.xmark", description: Text(reason))
                }
            }
            .preferredColorScheme(.dark)
            .tint(CW.green)
        }
        .onChange(of: phase) { _, new in
            guard case .ready(let app) = launch.state else { return }
            app.scenePhaseChanged(to: new)
        }
        .backgroundTask(.appRefresh(AppModel.refreshTaskID)) {
            await launch.backgroundRefresh()
        }
    }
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
    func backgroundRefresh() async {
        if case .ready(let app) = state { await app.backgroundRefresh() }
    }
}
