import CyberDesign
import SwiftUI

@main
struct CyberWatchWatchApp: App {
    @State private var model = WatchModel()
    @State private var radar = RadarModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            NavigationStack { DashboardScreen() }
                .environment(model).environment(radar).tint(CW.green)
                .task { model.start() }
        }
        .onChange(of: phase) { _, p in
            if p == .active { model.refresh() }
            // watchOS suspend l'app : inutile de garder la radio ouverte.
            if p == .background { radar.stop() }
        }
    }
}
