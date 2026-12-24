import CyberDesign
import SwiftUI

@main
struct CyberWatchWatchApp: App {
    @State private var model = WatchModel()
    @State private var radar = RadarModel()
    @State private var tools = WatchTools.shared
    @State private var router = WatchRouter.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            NavigationStack { DashboardScreen() }
                .environment(model).environment(radar).environment(tools).environment(router).tint(CW.green)
                .task {
                    _ = ToolTrace.previous
                    model.start()
                    #if DEBUG
                    // Captures automatiques : « -cwScreen sites -cwSites exemple.fr ».
                    let d = UserDefaults.standard
                    d.string(forKey: "cwSites")?.split(separator: ",").forEach { _ = tools.add(String($0)) }
                    router.screen = d.string(forKey: "cwScreen").flatMap(WatchRouter.Screen.init(rawValue:))
                    if router.screen == .cve { await tools.loadExploited() }
                    #endif
                }
        }
        .onChange(of: phase) { _, p in
            if p == .active { model.refresh() }
            // watchOS suspend l'app : inutile de garder la radio ouverte.
            if p == .background { radar.stop(); ToolTrace.clear() }
        }
    }
}
