import BluetoothAnalyzer
import CyberCore
import CyberDesign
import SwiftUI
import WatchBridge
import WatchKit

struct HomeScreen: View {
    @Environment(WatchModel.self) private var model
    @Environment(RadarModel.self) private var radar
    @Environment(WatchRouter.self) private var router
    var body: some View {
        @Bindable var model = model
        @Bindable var router = router
        List {
            // En haut pendant un scan : c'est ce qu'on cherche du doigt à ce moment-là.
            if let v = model.survey, v.stage != .closed { NavigationLink { SurveyScreen() } label: { Label("Plan 3D en cours", systemImage: "cube.transparent").foregroundStyle(CW.tint) } }
            Section {
                NavigationLink { SurveyScreen() } label: { Label("Plan 3D", systemImage: "viewfinder") }
                NavigationLink { PlansScreen() } label: {
                    HStack {
                        Label("Mes plans", systemImage: "square.stack.3d.up")
                        Spacer()
                        if !model.snapshot.plans.isEmpty { Text("\(model.snapshot.plans.count)").font(.body.monospaced().bold()).foregroundStyle(CW.ink) }
                    }
                }
            } header: {
                Text(model.link.isReachable ? "iPhone connecté" : "iPhone absent").foregroundStyle(model.link.isReachable ? CW.tint : CW.orange)
            }
            Section("Sur la montre") {
                NavigationLink { MapScreen() } label: { Label("Carte", systemImage: "map.fill") }
                NavigationLink { OutingScreen() } label: {
                    HStack {
                        Label("Sortie", systemImage: "figure.walk")
                        Spacer()
                        if let o = OutingModel.shared.outing { Image(systemName: o.isPaused ? "pause.circle.fill" : "record.circle").foregroundStyle(CW.orange).accessibilityLabel(o.isPaused ? "En pause" : "En cours") }
                    }
                }
                NavigationLink { CymaScreen() } label: { Label("Cymatique", systemImage: "circle.hexagongrid.fill") }
                NavigationLink { RadarScreen() } label: { Label("Radar", systemImage: "dot.radiowaves.left.and.right") }
                NavigationLink { ToolsScreen() } label: { Label("Outils", systemImage: "wrench.and.screwdriver") }
            }
            NavigationLink { SettingsScreen() } label: { Label("Réglages", systemImage: "gearshape") }
        }
        .navigationTitle("CYBER")
        // Aussi en bas de la liste, mais il fallait tout dérouler pour l'atteindre.
        .toolbar { ToolbarItem(placement: .topBarLeading) { NavigationLink { SettingsScreen() } label: { Image(systemName: "gearshape").foregroundStyle(.white) }.accessibilityLabel("Ouvrir les réglages") } }
        // Retour à l'accueil : le radar rend la radio.
        .onAppear { if router.screen == nil { radar.stop() } }
        .navigationDestination(item: $router.screen) { s in
            switch s {
            case .radar: RadarScreen(); case .level: LevelScreen(); case .magnet: MagnetScreen(); case .compass: CompassScreen(); case .baro: BaroScreen()
            case .sound: SoundScreen(); case .steps: StepScreen(); case .shake: ShakeScreen(); case .chrono: ChronoScreen()
            case .sweep: SweepScreen(); case .waypoint: WaypointScreen(); case .diagnostic: DiagnosticScreen(); case .heart: HeartScreen()
            case .map: MapScreen(); case .cyma: CymaScreen(); case .survey: SurveyScreen(); case .plans: PlansScreen(); case .outing: OutingScreen(); case .settings: SettingsScreen()
            }
        }
        .alert("Erreur", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) { Button("OK") {} } message: { Text(model.message ?? "") }
    }
}

/// Plans gardés sur l'iPhone. La montre en montre la surface ; le dessin se regarde sur l'iPhone.
struct PlansScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        List {
            if model.snapshot.plans.isEmpty { Text("Aucun plan. Sur l'iPhone, ouvrez l'onglet Scanner.").font(.caption).foregroundStyle(CW.secondary) }
            ForEach(model.snapshot.plans) { p in
                VStack(alignment: .leading) {
                    Text(p.name).font(.headline).lineLimit(2)
                    Text(p.detail).font(.caption2.monospacedDigit()).foregroundStyle(CW.ink)
                }
            }
        }.navigationTitle("Mes plans")
    }
}

struct RadarScreen: View {
    @Environment(\.scenePhase) private var phase
    @Environment(RadarModel.self) private var radar
    @State private var wasInBackground = false
    var body: some View {
        List {
            RadarView(blips: radar.devices.filter { $0.isRecent(at: .now) }.prefix(30).map { .init(id: $0.id, strength: $0.strength, highlighted: false, color: $0.attention.color) }, isActive: radar.isScanning)
                .frame(maxWidth: .infinity).listRowBackground(Color.clear)
            Button(radar.isScanning ? "Arrêter" : "Démarrer", systemImage: radar.isScanning ? "stop.fill" : "play.fill") { radar.isScanning ? radar.stop() : radar.start() }
            if radar.isScanning, radar.devices.isEmpty {
                Text(radar.isListening ? "En écoute…" : "Autorisez le Bluetooth si la montre le demande.").font(.caption2).foregroundStyle(CW.secondary)
            }
            if let p = radar.problem { Text(p).font(.caption2).foregroundStyle(CW.orange) }
            Section("\(radar.devices.count) appareils, \(radar.devices.count { !$0.isIdentified }) anonymes") {
                ForEach(radar.devices.filter(\.isIdentified).prefix(25)) { p in
                    NavigationLink { FinderScreen(id: p.id) } label: {
                        HStack {
                            if p.notice != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(CW.orange).accessibilityLabel("À regarder") }
                            Text(p.displayName).font(.caption).lineLimit(1)
                            Spacer()
                            Text("\(Int(p.smoothedRSSI))").font(.caption.monospaced()).foregroundStyle(CW.ink)
                        }
                    }
                }
            }
        }.navigationTitle("Radar").task { radar.start() }
        .onChange(of: phase) { old, p in if p == .active, wasInBackground { wasInBackground = false; radar.resume() } else if p == .background { wasInBackground = radar.isScanning } }
    }
}

/// Guide « chaud / froid » au poignet, sans l'iPhone.
struct FinderScreen: View {
    @Environment(\.scenePhase) private var phase
    @Environment(RadarModel.self) private var radar
    let id: UUID
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let p = radar.device(id), heard = p?.isRecent(at: t.date) == true, s = heard ? p?.strength ?? 0 : 0
            VStack(spacing: 6) {
                Gauge(value: s) { Text("Signal") } currentValueLabel: { Text(heard ? "\(Int(s * 100))" : "—") }
                    .gaugeStyle(.accessoryCircular).tint(CW.tint).scaleEffect(1.5).padding(18)
                Text(!heard ? "Signal perdu" : s > 0.75 ? "Très proche" : s > 0.5 ? "Vous chauffez" : "Encore loin").font(.headline)
                if let n = p?.notice { Text(n).font(.system(size: 10)).foregroundStyle(CW.orange).multilineTextAlignment(.center) }
            }.frame(maxWidth: .infinity)
        }
        .navigationTitle(radar.device(id)?.displayName ?? "Localiser")
        // Le radar s'arrête en arrière-plan : sans reprise, le guide resterait muet.
        .onChange(of: phase) { _, p in if p == .active { radar.resume() } }
        .task {
            radar.resume()
            while !Task.isCancelled {
                let p = radar.device(id), heard = p?.isRecent(at: .now) == true
                if heard { WKInterfaceDevice.current().play(.click) }
                try? await Task.sleep(for: .seconds(heard ? max(0.4, 2 * (1 - (p?.strength ?? 0))) : 1.5))
            }
        }
    }
}

struct SettingsScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        List {
            LabeledContent("iPhone", value: model.link.isReachable ? "Joignable" : "Injoignable")
            LabeledContent("App iPhone", value: model.link.isCounterpartInstalled ? "Installée" : "Absente")
            LabeledContent("Dernière synchro", value: model.hasData ? model.snapshot.date.formatted(.relative(presentation: .named)) : "Jamais")
            Section { Button("Synchroniser", systemImage: "arrow.triangle.2.circlepath") { model.refresh() }.disabled(!model.link.isReachable) } footer: { Text("Les réglages détaillés se trouvent sur l'iPhone.") }
        }.font(.caption).navigationTitle("Réglages")
    }
}
