import CyberCore
import CyberDesign
import Database
import LabScreens
import SecurityEngine
import SwiftData
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<SecurityAlertRecord> { !$0.isAcknowledged }, sort: \.date, order: .reverse) private var alerts: [SecurityAlertRecord]
    @Query(filter: #Predicate<DeviceRecord> { $0.respondedLastScan }) private var devices: [DeviceRecord]
    @Query(filter: #Predicate<VulnerabilityEntry> { !$0.isDismissed && $0.verdict != nil }) private var matches: [VulnerabilityEntry]
    @Query private var servers: [ServerRecord]
    @Query(sort: \ScanSessionRecord.finishedAt, order: .reverse) private var sessions: [ScanSessionRecord]

    var body: some View {
        List {
            Section {
                NavigationLink { PostureView() } label: {
                    HStack(spacing: 16) {
                        ScoreRing(score: app.posture.score, caption: "/ 100").frame(width: 96, height: 96)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Score de sécurité").font(.headline)
                            Text(app.posture.score == nil ? "Trop peu d'indicateurs mesurés (\(app.posture.coveragePercent) %)." : "\(app.posture.coveragePercent) % des indicateurs mesurés")
                                .font(.caption).foregroundStyle(CW.secondary)
                        }
                    }.padding(.vertical, 4)
                }.cyberRow()
                if app.lab.isPaired { LabRow().cyberRow() }
            }
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(title: "Appareils", value: "\(devices.count)", symbol: "desktopcomputer")
                    StatTile(title: "Alertes", value: "\(alerts.count)", symbol: "bell", color: alerts.isEmpty ? CW.green : CW.orange)
                    StatTile(title: "CVE à vérifier", value: "\(matches.count)", symbol: "ladybug", color: matches.contains(where: \.isExploited) ? CW.red : CW.green)
                    StatTile(title: "Serveurs en anomalie", value: "\(servers.count { $0.condition().issue != nil })/\(servers.count)", symbol: "server.rack",
                             color: servers.contains { $0.condition().issue != nil } ? CW.orange : CW.green)
                }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section("Agir") {
                QuickScanButton()
                action("Écouter le Bluetooth autour de moi", "dot.radiowaves.left.and.right") { BluetoothView() }
                action("Tester ma connexion", "speedometer") { WiFiView() }
                action("Vérifier un site ou une IP", "globe") { OSINTView() }
                action("Chercher une faille connue", "ladybug") { VulnerabilitiesView() }
                action("Analyser une app (.ipa)", "app.badge.checkmark") { AppAuditView() }
                action("Mon Flipper Zero", "bolt.horizontal.circle") { FlipperView() }
                action("Analyser une capture (Wi-Fi / Sub-GHz / NFC)", "doc.text.magnifyingglass") { CaptureView() }
            }
            if !app.services.operations.running.isEmpty {
                Section("En cours") { ForEach(ModuleID.allCases) { RunningRow(module: $0) } }
            }
            Section("Alertes") {
                if alerts.isEmpty { Text("Aucune alerte en attente").foregroundStyle(CW.secondary).cyberRow() }
                ForEach(alerts.prefix(5)) { AlertRow(alert: $0) }
                if alerts.count > 5 { NavigationLink("Toutes les alertes (\(alerts.count))") { AlertsView() }.cyberRow() }
            }
            Section("État") {
                LabeledContent("Dernière analyse réseau") {
                    if let d = sessions.first?.finishedAt { Text(d, format: .relative(presentation: .named)) } else { Text("Jamais") }
                }.cyberRow()
                LabeledContent("Apple Watch", value: app.watch.link.isReachable ? "Joignable" : app.watch.link.isCounterpartInstalled ? "App installée" : "Non détectée").cyberRow()
                NavigationLink("Journal des opérations") { HistoryView() }.cyberRow()
                NavigationLink("Historique des alertes") { AlertsView() }.cyberRow()
            }
        }
        .navigationTitle("CYBER WATCH").cyberScreen()
        .toolbar { NavigationLink { SettingsView() } label: { Label("Réglages", systemImage: "gearshape") } }
        .task { app.refreshPosture() }
    }
    private func action(_ title: String, _ symbol: String, @ViewBuilder _ destination: @escaping () -> some View) -> some View {
        NavigationLink(destination: destination) { Label(title, systemImage: symbol) }.cyberRow()
    }
}

struct PostureView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        List {
            Section {
                ScoreRing(score: app.posture.score, caption: "\(app.posture.coveragePercent) % mesuré").frame(width: 140, height: 140).frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } footer: {
                Text("Score = points obtenus ÷ poids des indicateurs mesurés. Un indicateur non mesuré est exclu, jamais supposé bon. Aucun score sous \(Posture.minimumCoverage) % de couverture.")
            }
            Section("Indicateurs") {
                ForEach(app.posture.indicators) { i in
                    let (symbol, color, label): (String, Color, String) = switch i.state {
                    case .good: ("checkmark.circle.fill", CW.green, "Bon")
                    case .partial: ("exclamationmark.circle.fill", CW.orange, "Partiel")
                    case .bad: ("xmark.circle.fill", CW.red, "À corriger")
                    case .unknown: ("questionmark.circle", CW.secondary, "Non mesuré")
                    }
                    HStack(alignment: .top) {
                        Image(systemName: symbol).foregroundStyle(color).accessibilityLabel(label)
                        VStack(alignment: .leading) {
                            Text(i.title).font(.subheadline.bold())
                            Text(i.explanation).font(.caption).foregroundStyle(CW.secondary)
                        }
                        Spacer()
                        Text("poids \(i.weight)").font(.caption.monospaced()).foregroundStyle(CW.secondary)
                    }.cyberRow()
                }
            }
        }.navigationTitle("Score").cyberScreen()
    }
}

struct AlertRow: View {
    @Environment(AppModel.self) private var app
    let alert: SecurityAlertRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SeverityBadge(alert.level)
                Spacer()
                Text(alert.date, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(CW.secondary)
            }
            Text(alert.title).font(.subheadline.bold())
            Text(alert.detail).font(.caption).foregroundStyle(CW.secondary)
        }
        .cyberRow()
        .swipeActions {
            if !alert.isAcknowledged {
                Button("Acquitter", systemImage: "checkmark") {
                    app.services.attempt { alert.isAcknowledged = true; try app.services.repository.save() }
                }.tint(CW.green)
            }
        }
    }
}

struct AlertsView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \SecurityAlertRecord.date, order: .reverse) private var alerts: [SecurityAlertRecord]
    @State private var module: ModuleID?
    var body: some View {
        List(alerts.filter { module == nil || $0.moduleID == module }) { a in AlertRow(alert: a).opacity(a.isAcknowledged ? 0.5 : 1) }
            .overlay { if alerts.isEmpty { ContentUnavailableView("Aucune alerte", systemImage: "bell.slash") } }
            .navigationTitle("Alertes").cyberScreen()
            .toolbar {
                Menu("Options", systemImage: "line.3.horizontal.decrease.circle") {
                    Picker("Module", selection: $module) {
                        Text("Tous").tag(ModuleID?.none)
                        ForEach(ModuleID.allCases) { Text($0.title).tag(ModuleID?.some($0)) }
                    }
                    Button("Tout acquitter", systemImage: "checkmark.circle") {
                        app.services.attempt { alerts.forEach { $0.isAcknowledged = true }; try app.services.repository.save() }
                    }
                }
            }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \CommandHistoryRecord.sequence, order: .reverse) private var entries: [CommandHistoryRecord]
    @State private var export: ExportFile?
    var body: some View {
        List(entries) { e in
            let status = OperationStatus(rawValue: e.status) ?? .failed
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Label(e.action, systemImage: status.symbol).font(.subheadline.bold()).foregroundStyle(status.color)
                    Spacer()
                    Text(e.date, format: .dateTime.day().month().hour().minute()).font(.caption2).foregroundStyle(CW.secondary)
                }
                if let s = e.scope { Text(s).font(.caption.monospaced()) }
                if let r = e.result { Text(r).font(.caption).foregroundStyle(CW.secondary).lineLimit(3) }
            }.cyberRow()
        }
        .overlay { if entries.isEmpty { ContentUnavailableView("Journal vide", systemImage: "list.bullet.rectangle") } }
        .navigationTitle("Journal").cyberScreen()
        .toolbar {
            Menu("Actions", systemImage: "ellipsis.circle") {
                Button("Vérifier l'intégrité", systemImage: "checkmark.seal") {
                    app.services.attempt {
                        let broken = try app.services.repository.firstTamperedSequence()
                        app.services.message = broken.map { "Incohérence détectée à partir de l'entrée n° \($0)." } ?? "Journal intact : \(entries.count) entrée(s) vérifiée(s)."
                    }
                }
                Button("Exporter en JSON", systemImage: "square.and.arrow.up") {
                    export = app.services.attempt { try ExportFile(name: "cyberwatch-journal.json", data: app.services.repository.exportHistory()) }
                }
            }
        }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }
}
