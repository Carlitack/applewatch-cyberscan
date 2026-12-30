import BluetoothAnalyzer
import CyberCore
import CyberDesign
import SwiftUI
import WatchBridge
import WatchKit

struct DashboardScreen: View {
    @Environment(WatchModel.self) private var model
    @Environment(RadarModel.self) private var radar
    @Environment(WatchTools.self) private var tools
    @Environment(WatchRouter.self) private var router
    var body: some View {
        @Bindable var model = model
        @Bindable var tools = tools
        @Bindable var router = router
        let s = model.snapshot
        List {
            HStack(spacing: 8) {
                ScoreRing(score: s.score, caption: "score").frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.link.isReachable ? "iPhone connecté" : "iPhone absent").foregroundStyle(model.link.isReachable ? CW.green : CW.orange)
                    Text(model.hasData ? "Reçu \(s.date.formatted(.relative(presentation: .named)))" : "Rien reçu").foregroundStyle(CW.secondary)
                    Text(s.lastAnalysis.map { "Analyse \($0.formatted(.relative(presentation: .named)))" } ?? "Aucune analyse").foregroundStyle(CW.secondary)
                }.font(.caption2).minimumScaleFactor(0.8)
            }.listRowBackground(Color.clear)
            if let e = model.latest { CommandRow(entry: e) }
            // En haut pendant un scan : c'est ce qu'on cherche du doigt à ce moment-là.
            if let v = model.survey, v.stage != .closed { NavigationLink { SurveyScreen() } label: { Label("Plan 3D en cours", systemImage: "cube.transparent").foregroundStyle(CW.green) } }
            Section("Sur la montre") {
                link("Carte", "map.fill", nil) { MapScreen() }
                NavigationLink { OutingScreen() } label: {
                    HStack {
                        Label("Sortie", systemImage: "figure.walk")
                        Spacer()
                        if let o = OutingModel.shared.outing { Image(systemName: o.isPaused ? "pause.circle.fill" : "record.circle").foregroundStyle(CW.orange).accessibilityLabel(o.isPaused ? "En pause" : "En cours") }
                    }
                }
                link("Cymatique", "circle.hexagongrid.fill", nil) { CymaScreen() }
                link("Radar", "dot.radiowaves.left.and.right", nil) { RadarScreen() }
                link("Connexion", "bolt.horizontal.fill", nil) { InternetScreen() }
                NavigationLink { SitesScreen() } label: {
                    HStack {
                        Label("Sites", systemImage: "globe")
                        Spacer()
                        if !tools.sites.isEmpty { Text("\(tools.sites.count)").font(.body.monospaced().bold()).foregroundStyle(tools.sitesInTrouble > 0 ? CW.orange : CW.green) }
                    }
                }
                link("CVE", "ladybug.fill", s.vulnerabilityCount) { CVEScreen() }
                NavigationLink { ToolsScreen() } label: { Label("Outils", systemImage: "wrench.and.screwdriver") }
            }
            Section("Avec l'iPhone") {
                link("Plan 3D", "cube.transparent", nil) { SurveyScreen() }
                link("Alertes", "bell.fill", s.alertCount, warn: s.alertCount > 0) { AlertsScreen() }
                link("Réseau", "network", s.deviceCount) { NetworkScreen() }
                if let risk = s.networkRisk {
                    NavigationLink { NetworkScreen() } label: {
                        HStack { Label("Risques", systemImage: "exclamationmark.shield.fill"); Spacer()
                            Text("\(s.networkRiskCount)").font(.body.monospaced().bold()).foregroundStyle(risk >= .high ? CW.red : CW.orange) }
                    }
                }
                if let f = s.flipper {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.horizontal.circle").foregroundStyle(CW.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.title).font(.caption).lineLimit(1)
                            Text(f.detail).font(.caption2).foregroundStyle(CW.secondary).lineLimit(1)
                        }
                    }
                }
                link("Serveurs", "server.rack", s.servers.count, warn: s.serversWithIssues > 0) { ServersScreen() }
                link("Pentest", "checklist", s.projects.count) { ProjectsScreen() }
                if let l = model.lab.snapshot {
                    NavigationLink { LabScreen() } label: {
                        HStack { Label("Labo", systemImage: "server.rack"); Spacer()
                            Text("\(l.grave)").font(.body.monospaced().bold()).foregroundStyle(l.grave > 0 ? CW.orange : CW.green) }
                    }
                }
                link("Réglages", "gearshape", nil) { SettingsScreen() }
                Button { model.perform(.stopAll) } label: { Label("Tout arrêter", systemImage: "stop.circle.fill").foregroundStyle(CW.red) }
            }
        }
        .navigationTitle("CYBER")
        // Aussi en bas de la liste, mais il fallait tout dérouler pour l'atteindre.
        .toolbar { ToolbarItem(placement: .topBarLeading) { NavigationLink { SettingsScreen() } label: { Image(systemName: "gearshape") }.accessibilityLabel("Ouvrir les réglages") } }
        // Retour au tableau de bord : le radar rend la radio.
        .onAppear { if router.screen == nil { radar.stop(); model.leaveLab() } }
        .navigationDestination(item: $router.screen) { s in
            switch s { case .radar: RadarScreen(); case .internet: InternetScreen(); case .sites: SitesScreen(); case .cve: CVEScreen()
            case .level: LevelScreen(); case .magnet: MagnetScreen(); case .compass: CompassScreen(); case .baro: BaroScreen()
            case .sound: SoundScreen(); case .steps: StepScreen(); case .shake: ShakeScreen(); case .chrono: ChronoScreen()
            case .sweep: SweepScreen(); case .waypoint: WaypointScreen(); case .diagnostic: DiagnosticScreen(); case .heart: HeartScreen(); case .map: MapScreen(); case .cyma: CymaScreen(); case .survey: SurveyScreen(); case .outing: OutingScreen()
            case .lab: LabScreen(); case .labStop: LabStopScreen(); case .settings: SettingsScreen() }
        }
        .alert("Impossible", isPresented: Binding(get: { tools.message != nil }, set: { if !$0 { tools.message = nil } })) { Button("OK") {} } message: { Text(tools.message ?? "") }
        .alert("Erreur", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) { Button("OK") {} } message: { Text(model.message ?? "") }
    }
    private func link(_ title: String, _ symbol: String, _ count: Int?, warn: Bool = false, @ViewBuilder _ destination: @escaping () -> some View) -> some View {
        NavigationLink(destination: destination) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                if let count, model.hasData { Text("\(count)").font(.body.monospaced().bold()).foregroundStyle(warn ? CW.orange : CW.green) }
            }
        }
    }
}

/// État réel d'une commande : « en attente » tant que l'iPhone n'a pas répondu.
struct CommandRow: View {
    @Environment(WatchModel.self) private var model
    let entry: PendingCommands.Entry
    var body: some View {
        let o = entry.operation
        NavigationLink { CommandScreen(id: entry.id) } label: {
            VStack(alignment: .leading) {
                Label(o.action, systemImage: o.status.symbol).font(.caption.bold()).foregroundStyle(o.status.color).lineLimit(1)
                Text(o.result ?? (entry.acknowledged ? o.status.title : model.link.isReachable ? "Envoi…" : "En attente de l'iPhone")).font(.caption2).foregroundStyle(CW.secondary).lineLimit(2)
            }
        }
    }
}

struct CommandScreen: View {
    @Environment(WatchModel.self) private var model
    let id: UUID
    var body: some View {
        if let e = model.entry(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Label(e.operation.status.title, systemImage: e.operation.status.symbol).foregroundStyle(e.operation.status.color)
                    if let r = e.operation.result { Text(r).font(.caption) }
                    if let o = e.operation.output, !o.isEmpty { Text(o).font(.system(size: 10, design: .monospaced)).foregroundStyle(CW.secondary) }
                    if e.acknowledged && !e.operation.status.isFinal { Button("Annuler", role: .destructive) { model.perform(.cancel(operationID: id)) } }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle(e.operation.action)
        }
    }
}

struct ItemList: View {
    let items: [DashboardSnapshot.Item]
    let empty: String
    var body: some View {
        if items.isEmpty { Text(empty).font(.caption).foregroundStyle(CW.secondary) }
        ForEach(items) { i in
            HStack {
                VStack(alignment: .leading) { Text(i.title).font(.caption.bold()).lineLimit(1); Text(i.detail).font(.caption2).foregroundStyle(CW.secondary).lineLimit(2) }
                Spacer()
                if let s = i.severity { Image(systemName: s.symbol).foregroundStyle(s.color).accessibilityLabel(s.title) }
            }
        }
    }
}

struct NetworkScreen: View {
    @Environment(WatchModel.self) private var model
    @State private var command: UUID?
    var body: some View {
        List {
            ForEach(model.snapshot.scopes) { s in
                Button { command = model.perform(.scanNetwork(scopeID: s.id)) } label: {
                    VStack(alignment: .leading) { Label("Analyser \(s.label)", systemImage: "play.fill").foregroundStyle(CW.green); Text(s.network).font(.caption2).foregroundStyle(CW.secondary) }
                }.disabled(!model.link.isReachable)
            }
            if model.snapshot.scopes.isEmpty { Text("Autorisez d'abord un réseau sur l'iPhone.").font(.caption).foregroundStyle(CW.secondary) }
            if let e = model.entry(command) { CommandRow(entry: e) }
            Section("Présents") {
                if let d = model.snapshot.networkDate { NetworkOrigin(name: model.snapshot.networkName, date: d) }
                ItemList(items: model.snapshot.devices, empty: "Aucun appareil")
                let hidden = model.snapshot.deviceCount - model.snapshot.devices.count
                if hidden > 0 { Text("Et \(hidden) autre(s), à voir sur l'iPhone.").font(.caption2).foregroundStyle(CW.secondary) }
            }
        }.navigationTitle("Réseau")
    }
}

/// De quel réseau parle-t-on, et de quand ? Un relevé ancien ne décrit plus l'endroit où l'on se trouve.
struct NetworkOrigin: View {
    let name: String?
    let date: Date
    var body: some View {
        let isOld = Date().timeIntervalSince(date) > 86400
        Text("« \(name ?? "Réseau") », \(date.formatted(.relative(presentation: .named)))\(isOld ? ". Relancez l'analyse." : "")")
            .font(.caption2).foregroundStyle(isOld ? CW.orange : CW.secondary)
    }
}

struct RadarScreen: View {
    @Environment(WatchModel.self) private var model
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
            if model.lab.snapshot != nil, !radar.devices.isEmpty { LabKeepButton(heard: radar.devices) }
            Section("\(radar.devices.count) appareils, \(radar.devices.count { !$0.isIdentified }) anonymes") {
                ForEach(radar.devices.filter(\.isIdentified).prefix(25)) { p in
                    NavigationLink { FinderScreen(id: p.id) } label: {
                        HStack {
                            if p.notice != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(CW.orange).accessibilityLabel("À regarder") }
                            Text(p.displayName).font(.caption).lineLimit(1)
                            Spacer()
                            Text("\(Int(p.smoothedRSSI))").font(.caption.monospaced()).foregroundStyle(CW.green)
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
                    .gaugeStyle(.accessoryCircular).tint(CW.green).scaleEffect(1.5).padding(18)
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

struct ServersScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        List {
            if model.snapshot.servers.isEmpty { Text("Ajoutez un serveur sur l'iPhone.").font(.caption).foregroundStyle(CW.secondary) }
            ForEach(model.snapshot.servers) { s in
                NavigationLink { ServerScreen(id: s.id) } label: {
                    HStack {
                        Text(s.name).lineLimit(1)
                        Spacer()
                        Image(systemName: s.checkedAt == nil ? "questionmark.circle" : s.issue == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(s.checkedAt == nil ? CW.secondary : s.issue == nil ? CW.green : CW.orange)
                    }
                }
            }
        }.navigationTitle("Serveurs")
    }
}

struct ServerScreen: View {
    @Environment(WatchModel.self) private var model
    let id: UUID
    @State private var command: UUID?
    @State private var confirming: DashboardSnapshot.CommandItem?
    var body: some View {
        if let s = model.snapshot.servers.first(where: { $0.id == id }) {
            List {
                HStack {
                    gauge("CPU", s.cpu); gauge("RAM", s.memory); gauge("Disque", s.disk.map(Double.init))
                }.listRowBackground(Color.clear)
                Text(s.issue ?? (s.checkedAt.map { "Vérifié \($0.formatted(.relative(presentation: .named)))" } ?? "Jamais vérifié")).font(.caption2).foregroundStyle(s.issue == nil ? CW.secondary : CW.orange)
                Button("Vérifier", systemImage: "arrow.clockwise") { command = model.perform(.checkServer(id: id)) }.disabled(!model.link.isReachable)
                if let e = model.entry(command) { CommandRow(entry: e) }
                Section("Actions") {
                    ForEach(model.snapshot.commands) { c in
                        Button { if c.sensitive { confirming = c } else { run(c, false) } } label: { Label(c.title, systemImage: c.symbol).foregroundStyle(c.sensitive ? CW.red : .white) }.disabled(!model.link.isReachable)
                    }
                }
            }
            .navigationTitle(s.name)
            .confirmationDialog(confirming.map { "\($0.title) ?" } ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { c in
                Button("Confirmer", role: .destructive) { run(c, true) }
            }
        }
    }
    private func run(_ c: DashboardSnapshot.CommandItem, _ confirmed: Bool) { command = model.perform(.runCommand(serverID: id, commandID: c.id, confirmed: confirmed)) }
    private func gauge(_ title: String, _ v: Double?) -> some View {
        Gauge(value: min(v ?? 0, 100), in: 0...100) { Text(title) } currentValueLabel: { Text(v.map { "\(Int($0))" } ?? "—") }
            .gaugeStyle(.accessoryCircularCapacity).tint((v ?? 0) >= 90 ? CW.red : CW.green).frame(maxWidth: .infinity)
    }
}

struct ProjectsScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View { List { ItemList(items: model.snapshot.projects, empty: "Aucun projet") }.navigationTitle("Pentest") }
}

struct AlertsScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        List {
            if model.snapshot.alerts.isEmpty { Label("Aucune alerte", systemImage: "checkmark.shield").foregroundStyle(CW.green) }
            ForEach(model.snapshot.alerts) { a in
                VStack(alignment: .leading, spacing: 3) {
                    Label(a.title, systemImage: a.severity.symbol).font(.caption.bold()).foregroundStyle(a.severity.color)
                    Text(a.detail).font(.caption2)
                    Text(a.date, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(CW.secondary)
                }.swipeActions { Button("Acquitter", systemImage: "checkmark") { model.acknowledge(a) }.tint(CW.green) }
            }
        }.navigationTitle("Alertes")
    }
}

struct SettingsScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        List {
            LabeledContent("iPhone", value: model.link.isReachable ? "Joignable" : "Injoignable")
            LabeledContent("App iPhone", value: model.link.isCounterpartInstalled ? "Installée" : "Absente")
            LabeledContent("Couverture", value: "\(model.snapshot.coverage) %")
            Button("Synchroniser", systemImage: "arrow.triangle.2.circlepath") { model.refresh() }.disabled(!model.link.isReachable)
            Section { ForEach(model.pending.entries) { CommandRow(entry: $0) } } header: { Text("Commandes") } footer: { Text("Les réglages détaillés se trouvent sur l'iPhone.") }
        }.font(.caption).navigationTitle("Réglages")
    }
}
