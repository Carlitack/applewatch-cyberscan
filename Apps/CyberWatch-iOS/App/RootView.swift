import CyberDesign
import LabScreens
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var services = app.services
        Group {
            // Remplace l'interface au lieu de la recouvrir : une feuille ouverte resterait visible au-dessus d'un calque.
            if app.isLocked { LockView() } else { tabs.labNotices(app.lab) }
        }
        .alert("CYBER WATCH", isPresented: Binding(get: { services.message != nil && !app.isLocked }, set: { if !$0 { services.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(services.message ?? "") }
        // Code QR du serveur du labo. La question n'apparaît qu'une fois l'app déverrouillée.
        .onOpenURL { app.lab.open($0) }
    }

    private var tabs: some View {
        TabView {
            Tab("Centre", systemImage: "shield.lefthalf.filled") { NavigationStack { DashboardView() } }
            Tab("Carte", systemImage: "map") { NavigationStack { MapView() } }
            Tab("Réseau", systemImage: "network") { NavigationStack { NetworkView() } }
            Tab("Radar", systemImage: "dot.radiowaves.left.and.right") { NavigationStack { BluetoothView() } }
            Tab("Outils", systemImage: "wrench.and.screwdriver") { NavigationStack { ToolsView() } }
        }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var prompted = false
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield").font(.system(size: 64)).foregroundStyle(CW.green)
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
    var body: some View {
        List {
            LabRow().cyberRow()
            tool("Plan 3D", "Scan LiDAR, plan coté, mesures", "cube.transparent") { SurveyView() }
            tool("Wi-Fi", "Connexion, latence, DNS", "wifi") { WiFiView() }
            tool("OSINT", "DNS, RDAP, certificats", "globe") { OSINTView() }
            tool("Vulnérabilités", "NVD, CISA KEV, EPSS", "ladybug") { VulnerabilitiesView() }
            tool("Serveurs", "État et commandes SSH", "server.rack") { ServersView() }
            tool("Pentest", "Projets, constats, rapports", "checklist") { PentestView() }
        }
        .navigationTitle("Outils").cyberScreen()
    }
    private func tool(_ title: String, _ detail: String, _ symbol: String, @ViewBuilder _ destination: @escaping () -> some View) -> some View {
        NavigationLink(destination: destination) {
            Label {
                VStack(alignment: .leading) { Text(title).font(.headline); Text(detail).font(.caption).foregroundStyle(CW.secondary) }
            } icon: { Image(systemName: symbol).foregroundStyle(CW.green) }
        }.cyberRow()
    }
}
