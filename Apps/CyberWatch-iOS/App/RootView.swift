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
            Image(systemName: "lock.fill").font(.system(size: 52)).foregroundStyle(CW.ink)
            Text("CYBER WATCH").font(.title.bold())
            Button("Déverrouiller") { Task { await app.unlock() } }.buttonStyle(.borderedProminent)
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
            Section("Instruments") {
                NavigationRow(title: "Niveau", detail: "Pente, horizon sur l'image, zéro au choix", symbol: "level") { LevelView() }
                NavigationRow(title: "Détecteur de métal", detail: "Vis et rails dans un mur, avec repères", symbol: "wave.3.right") { MetalView() }
                NavigationRow(title: "Sonomètre", detail: "Décibels, graves et aigus, courbe", symbol: "waveform") { SoundView() }
                NavigationRow(title: "Vibrations", detail: "Force et fréquence d'une machine", symbol: "waveform.path") { VibrationView() }
                NavigationRow(title: "Baromètre", detail: "Hauteur entre deux étages, météo", symbol: "barometer") { PressureView() }
                NavigationRow(title: "Boussole", detail: "Cap et visée à la caméra", symbol: "location.north.line") { CompassView() }
                NavigationRow(title: "Podomètre", detail: "Pas, distance, semaine et trajet", symbol: "figure.walk") { StepView() }
                NavigationRow(title: "Secousse", detail: "Coups, force et rythme", symbol: "iphone.radiowaves.left.and.right") { ShakeView() }
                NavigationRow(title: "Balayage", detail: "Balises et caméras Bluetooth d'une pièce", symbol: "sensor.tag.radiowaves.forward") { SweepView() }
                NavigationRow(title: "Retour au point", detail: "Une flèche vers votre voiture ou l'entrée", symbol: "mappin.and.ellipse") { WaypointView() }
                NavigationRow(title: "Mesures gardées", detail: "Partager en image ou en tableau", symbol: "tray") { JournalView() }
            }
            NavigationRow(title: "Radar Bluetooth", detail: "Appareils proches, retrouver un objet", symbol: "dot.radiowaves.left.and.right") { BluetoothView() }
            NavigationRow(title: "Réglages", detail: "Face ID, historique, Apple Watch", symbol: "gearshape") { SettingsView() }
            NavigationRow(title: "Diagnostic", detail: "Relevé technique à partager", symbol: "stethoscope") { DiagnosticView() }
        }
        .navigationTitle("Outils").cyberScreen()
        // Retour à la liste : le radar rend la radio.
        .onAppear { app.bluetooth.stop() }
    }
}
