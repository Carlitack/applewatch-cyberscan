import Charts
import CoreLocation
import CyberCore
import CyberDesign
import Database
import NetworkScanner
import SwiftData
import SwiftUI
import WiFiAnalyzer

@Observable
final class WiFiModel {
    struct Change: Identifiable { let id = UUID(); let date: Date; let text: String }
    private let services: AppServices
    private(set) var current: ConnectionSnapshot?
    private(set) var changes: [Change] = []
    private(set) var checks: [ConnectivityCheck] = []
    @ObservationIgnored private var observer: Task<Void, Never>?
    /// Appelé à chaque relevé réseau (branché par AppModel pour l'analyse automatique).
    @ObservationIgnored var onConnect: ((ConnectionSnapshot) -> Void)?
    @ObservationIgnored private let location = CLLocationManager()

    init(_ s: AppServices) { services = s }

    /// nil quand iOS ne communique pas le type de sécurité.
    var isEncrypted: Bool? {
        guard current?.interface == .wifi, let s = current?.security else { return nil }
        return !(s.hasPrefix("Ouvert") || s.hasPrefix("WEP"))
    }
    var locationStatus: CLAuthorizationStatus { location.authorizationStatus }

    func start() {
        observer?.cancel()
        observer = Task { [weak self] in
            for await s in ConnectionMonitor.snapshots() { self?.apply(s) }
        }
    }
    private func apply(_ s: ConnectionSnapshot) {
        if let old = current { changes.insert(contentsOf: s.changes(since: old).map { Change(date: s.date, text: $0) }, at: 0) }
        if changes.count > 100 { changes.removeLast(changes.count - 100) }
        current = s
        services.onDataChange?()
        onConnect?(s)
    }
    func refresh() async { if let s = await ConnectionMonitor.current() { apply(s) } }

    /// Le SSID est considéré par Apple comme une donnée de localisation.
    func requestSSIDAccess() { location.requestWhenInUseAuthorization() }

    func measureLatency(_ host: String) async {
        services.report(await services.operations.run(module: .wifi, action: "Mesure de latence", scope: host) { [self] _ in
            let policy = try services.repository.policy(), gateway = current?.gateway
            if host != gateway, let ip = IPv4(host), let n = IPv4Network(address: ip, prefix: 32) { try await services.verifyPresence(on: n) }
            guard let s = try await LatencyMeter(prober: TCPProbe()).measure(host: host, gateway: gateway, policy: policy) else { throw CyberError.unavailable("\(host) ne répond sur aucun port testé (443, 80, 53).") }
            services.repository.context.insert(LatencySampleRecord(target: host, ssid: current?.ssid, averageMS: s.averageMS, jitterMS: s.jitterMS, lossPercent: s.lossPercent))
            try services.repository.save()
            return String(format: "%.1f ms en moyenne, gigue %.1f ms, pertes %.0f %%", s.averageMS, s.jitterMS, s.lossPercent)
        })
    }
    func testConnectivity() async {
        await services.operations.run(module: .wifi, action: "Test de connectivité") { [self] _ in
            checks = await ConnectivityTester(http: services.http, prober: TCPProbe()).run()
            try Task.checkCancellation()
            return "\(checks.count(where: \.passed)) test(s) réussi(s) sur \(checks.count)"
        }
    }
}

struct WiFiView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Query(sort: \LatencySampleRecord.date, order: .reverse) private var samples: [LatencySampleRecord]
    @State private var target = "1.1.1.1"

    var body: some View {
        let m = app.wifi, c = m.current
        List {
            Section {
                row("Interface", c?.interface.title)
                row("Réseau (SSID)", c?.ssid)
                row("Point d'accès (BSSID)", c?.bssid)
                row("Sécurité", c?.security)
                row("Adresse IP", c?.ip?.description)
                row("Sous-réseau", c?.network?.description)
                row("Passerelle", c?.gateway)
                row("Serveurs DNS", c.flatMap { $0.dnsServers.isEmpty ? nil : $0.dnsServers.joined(separator: "\n") })
                if let c { LabeledContent("IPv6", value: c.supportsIPv6 ? "Oui" : "Non").cyberRow() }
                if c?.interface == .wifi, c?.ssid == nil {
                    if m.locationStatus == .notDetermined { Button("Autoriser l'accès au nom du réseau", systemImage: "location") { m.requestSSIDAccess() }.cyberRow() }
                    else { Text("SSID indisponible : il faut la localisation précise et la capacité « Access Wi-Fi Information » (compte développeur payant).").font(.caption).foregroundStyle(CW.secondary).cyberRow() }
                }
            } header: { Text("Connexion") } footer: { Text("iOS ne permet ni la liste des réseaux voisins, ni le mode moniteur.") }

            Section("Connectivité") {
                ForEach(m.checks) { k in
                    LabeledContent { Text(k.detail).font(.caption) } label: {
                        Label(k.title, systemImage: k.passed ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(k.passed ? CW.green : CW.red)
                    }.cyberRow()
                }
                Button("Tester la connexion", systemImage: "bolt") { Task { await m.testConnectivity() } }.disabled(app.services.operations.isRunning(.wifi)).cyberRow()
            }

            Section("Latence TCP") {
                HStack {
                    TextField("Hôte", text: $target).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced())
                    if let g = c?.gateway { Button("Passerelle") { target = g }.buttonStyle(.bordered).controlSize(.small) }
                }.cyberRow()
                RunningRow(module: .wifi)
                Button("Mesurer", systemImage: "timer") { Task { await m.measureLatency(target) } }.disabled(app.services.operations.isRunning(.wifi)).cyberRow()
                let history = Array(samples.filter { $0.target == target }.prefix(30))
                if let last = history.first {
                    Text(String(format: "%.1f ms · gigue %.1f ms · pertes %.0f %%", last.averageMS, last.jitterMS, last.lossPercent)).font(.callout.monospaced()).cyberRow()
                }
                if history.count > 1 {
                    Chart(history) { LineMark(x: .value("Date", $0.date), y: .value("Latence (ms)", $0.averageMS)); PointMark(x: .value("Date", $0.date), y: .value("Latence (ms)", $0.averageMS)) }
                        .chartYAxisLabel("ms").foregroundStyle(CW.green).frame(height: 150).cyberRow()
                }
            }
            Section("Changements de connexion") {
                if m.changes.isEmpty { Text("Aucun changement depuis l'ouverture").foregroundStyle(CW.secondary).cyberRow() }
                ForEach(m.changes) { x in LabeledContent(x.text) { Text(x.date, format: .dateTime.hour().minute().second()) }.font(.caption).cyberRow() }
            }
        }
        .navigationTitle("Wi-Fi").cyberScreen()
        .task { await m.refresh() }
        .onChange(of: phase) { _, p in if p == .active { Task { await m.refresh() } } }
        .refreshable { await m.refresh() }
    }
    private func row(_ title: String, _ value: String?) -> some View {
        LabeledContent(title) { Text(value ?? "Non accessible").foregroundStyle(value == nil ? CW.secondary : .white).textSelection(.enabled) }.cyberRow()
    }
}
