import CyberDesign
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        @Bindable var services = app.services
        Group {
            // Remplace l'interface au lieu de la recouvrir : une feuille ouverte resterait visible au-dessus d'un calque.
            if app.isLocked { LockView() } else {
                TabView(selection: $app.page) {
                    Tab("Projets", systemImage: "square.stack.3d.up", value: .projects) { NavigationStack { ProjectsView() } }
                    Tab("Scanner", systemImage: "viewfinder", value: .scanner) { NavigationStack(path: $app.scannerPath) { ScannerView() } }
                    Tab("Carte", systemImage: "map", value: .map) { NavigationStack { MapView() } }
                    Tab("Outils", systemImage: "wrench.and.screwdriver", value: .tools) { NavigationStack { ToolsView() } }
                }
                // Une demande faite pendant que l'app était verrouillée attend ici.
                .onChange(of: PhoneRouter.shared.wanted, initial: true) { _, k in
                    guard let k else { return }
                    PhoneRouter.shared.wanted = nil
                    _ = app.open(Door(k))
                }
            }
        }
        .alert("CYBER WATCH", isPresented: Binding(get: { services.message != nil && !app.isLocked }, set: { if !$0 { services.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(services.message ?? "") }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var prompted = false
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.fill").font(.system(size: 64)).foregroundStyle(CW.green)
            Text("CYBER WATCH").font(.system(.title, design: .monospaced).bold())
            Button("Déverrouiller") { Task { await app.unlock() } }.buttonStyle(.borderedProminent).foregroundStyle(.black)
            if let e = app.unlockError { Text(e).font(.caption).foregroundStyle(CW.orange).multilineTextAlignment(.center).padding(.horizontal) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(CW.background)
        // Une seule demande automatique par retour au premier plan : la feuille Face ID rend elle-même l'app inactive.
        .onChange(of: phase, initial: true) { _, p in
            if p == .background { prompted = false }
            if p == .active, !prompted { prompted = true; Task { await app.unlock() } }
        }
    }
}

struct ToolsView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        List {
            NavigationRow(title: "Radar Bluetooth", detail: "Appareils proches, retrouver un objet", symbol: "dot.radiowaves.left.and.right") { BluetoothView() }
            NavigationRow(title: "Réglages", detail: "Face ID, historique, Apple Watch", symbol: "gearshape") { SettingsView() }
            NavigationRow(title: "Diagnostic", detail: "Relevé technique à partager", symbol: "stethoscope") { DiagnosticView() }
        }
        .navigationTitle("Outils").cyberScreen()
        // Retour à la liste : le radar rend la radio.
        .onAppear { app.bluetooth.stop() }
    }
}
