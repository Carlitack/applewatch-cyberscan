import CyberDesign
import SwiftUI

@main
struct CyberWatchWatchApp: App {
    @State private var model = WatchModel.shared
    @State private var radar = RadarModel()
    @State private var router = WatchRouter.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            NavigationStack { HomeScreen() }
                .environment(model).environment(radar).environment(router).tint(CW.green)
                .task {
                    _ = ToolTrace.previous
                    model.start()
                    #if DEBUG
                    // Captures automatiques : « -cwScreen level ».
                    let d = UserDefaults.standard
                    if d.string(forKey: "cwDemo").map({ $0 != "aucune" }) == true { OutingModel.shared.demo() }
                    d.string(forKey: "cwSurvey").map(model.demonstrateSurvey)
                    router.screen = d.string(forKey: "cwScreen").flatMap(WatchRouter.Screen.init(rawValue:))
                    // Preuve de vie du fil principal, lue par Scripts/watch-smoke.sh : une app figée reste « vivante ».
                    while router.screen != nil || d.string(forKey: "cwScreen") != nil {
                        try? Data().write(to: URL.temporaryDirectory.appending(path: "battement"))
                        do { try await Task.sleep(for: .seconds(1)) } catch { break }
                    }
                    #endif
                }
        }
        .onChange(of: phase) { _, p in
            if p == .active { model.refresh(); model.resumeSurvey() }
            // watchOS suspend l'app : inutile de garder la radio ouverte.
            if p == .background { radar.stop(); ToolTrace.clear() }
        }
    }
}
