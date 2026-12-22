import CyberDesign
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var services = app.services
        TabView {
            Tab("Centre", systemImage: "shield.lefthalf.filled") { NavigationStack { DashboardView() } }
            Tab("Réseau", systemImage: "network") { NavigationStack { NetworkView() } }
            Tab("Radar", systemImage: "dot.radiowaves.left.and.right") { NavigationStack { BluetoothView() } }
            Tab("Outils", systemImage: "wrench.and.screwdriver") { NavigationStack { ToolsView() } }
            Tab("Réglages", systemImage: "gearshape") { NavigationStack { SettingsView() } }
        }
        // Masque aussi le contenu dans le sélecteur d'apps.
        .overlay { if app.isLocked { LockView() } }
        .alert("CYBER WATCH", isPresented: Binding(get: { services.message != nil }, set: { if !$0 { services.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(services.message ?? "") }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield").font(.system(size: 64)).foregroundStyle(CW.green)
            Text("CYBER WATCH").font(.system(.title, design: .monospaced).bold())
            Button("Déverrouiller") { Task { await app.unlock() } }.buttonStyle(.borderedProminent).foregroundStyle(.black)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(CW.background)
        .task { await app.unlock() }
    }
}

struct ToolsView: View {
    var body: some View {
        List {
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
