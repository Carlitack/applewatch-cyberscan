import CyberDesign
import SwiftUI

@main
struct CyberWatchWatchApp: App {
    @State private var model = WatchModel.shared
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
                    if d.string(forKey: "cwDemo").map({ $0 != "aucune" }) == true { OutingModel.shared.demo() }
                    d.string(forKey: "cwSites")?.split(separator: ",").forEach { _ = tools.add(String($0)) }
                    d.string(forKey: "cwSurvey").map(model.demonstrateSurvey)
                    router.screen = d.string(forKey: "cwScreen").flatMap(WatchRouter.Screen.init(rawValue:))
                    // À part : ce téléchargement retardait la preuve de vie, et l'écran passait pour figé.
                    if router.screen == .cve { Task { await tools.loadExploited() } }
                    // Preuve de vie du fil principal, lue par Scripts/watch-smoke.sh : une app figée reste « vivante ».
                    while router.screen != nil || d.string(forKey: "cwScreen") != nil {
                        try? Data().write(to: URL.temporaryDirectory.appending(path: "battement"))
                        do { try await Task.sleep(for: .seconds(1)) } catch { break }
                    }
                    #endif
                }
        }
        .onChange(of: phase) { _, p in
            if p == .active { model.refresh(); model.resumeLab(); model.resumeSurvey() }
            // watchOS suspend l'app : inutile de garder la radio ouverte.
            if p == .background { radar.stop(); model.lab.rest(); ToolTrace.clear() }
        }
    }
}
