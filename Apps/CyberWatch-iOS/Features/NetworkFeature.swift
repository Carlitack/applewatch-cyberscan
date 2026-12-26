import CyberCore
import CyberDesign
import Database
import NetworkScanner
import PentestManager
import SecurityEngine
import SwiftData
import SwiftUI
import UIKit
import WiFiAnalyzer

@Observable
final class NetworkModel {
    fileprivate let services: AppServices
    private let engine: ScanEngine
    private(set) var lastDiff: ScanDiff?
    private(set) var lastReport: ScanReport?
    private(set) var autoScanNote: String?
    /// Dernière connexion observée.
    private(set) var link: ConnectionSnapshot?
    @ObservationIgnored private var lastAutoScan: [UUID: Date] = [:]

    init(_ s: AppServices) {
        services = s
        let types = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String] ?? []
        var options = ScanEngine.Options()
        options.permissionGrace = .seconds(30)
        engine = ScanEngine(prober: TCPProbe(), resolver: SystemNameResolver(), browser: BonjourBrowser(types: types), options: options)
    }

    /// Le réseau Wi-Fi actuel, ramené au /24 de l'iPhone s'il est trop vaste.
    static func scannable(ip: IPv4, network: IPv4Network) -> IPv4Network {
        network.addressCount <= ScanEngine.maxAddresses ? network : IPv4Network(address: ip, prefix: 24) ?? network
    }
    private func scopeIDs(covering n: IPv4Network) -> [UUID] {
        ((try? services.repository.policy())?.scopes ?? []).filter {
            if case .network(let s) = $0.target { !$0.isExpired(at: Date()) && s.contains(n) && s.addressCount <= ScanEngine.maxAddresses } else { false }
        }.map(\.id)
    }
    /// Périmètre du réseau `n`. Dès que le réseau est identifiable, il doit avoir été déclaré comme tel.
    func scopeID(covering n: IPv4Network, on identity: NetworkIdentity = .init()) -> UUID? {
        let ids = scopeIDs(covering: n)
        return identity.isEmpty ? ids.first : services.bindings.declared(identity, among: ids)
    }
    /// Périmètres de même adresse que l'utilisateur peut reconnaître comme étant le réseau actuel.
    func candidates(for n: IPv4Network) -> [AuthorizedScope] {
        let ids = Set(scopeIDs(covering: n))
        return ((try? services.repository.policy())?.scopes ?? []).filter { ids.contains($0.id) }
    }
    /// L'utilisateur confirme que le réseau actuel est un réseau déjà déclaré (préfixe changé, ancienne déclaration).
    func recognize(_ scope: UUID, on identity: NetworkIdentity) { services.bindings.bind(identity, to: scope) }

    /// Inscrit le réseau dans la liste blanche, après que l'utilisateur a déclaré le posséder ou y être autorisé.
    @discardableResult
    func authorizeOwned(_ n: IPv4Network, on identity: NetworkIdentity = .init()) throws -> UUID {
        if let id = scopeID(covering: n, on: identity) {
            services.bindings.bind(identity, to: id)
            return id
        }
        // Un périmètre par réseau : deux box en 192.168.1.0/24 ne mélangent pas leurs appareils.
        let taken = candidates(for: n).count
        let label = identity.point?.ssid ?? (taken == 0 ? "Mon Wi-Fi" : "Mon Wi-Fi \(taken + 1)")
        let s = try AuthorizedScope(label: label, target: .network(n), justification: "Propriété ou autorisation déclarée par l'utilisateur dans l'app")
        services.repository.context.insert(ScopeRecord(s))
        try services.repository.save()
        services.bindings.bind(identity, to: s.id)
        services.onDataChange?()
        return s.id
    }

    /// Réseau Wi-Fi du moment, ramené à une taille analysable.
    var currentSubnet: IPv4Network? {
        LocalInterface.wifi().map { NetworkModel.scannable(ip: $0.ip, network: $0.network) }
    }
    /// Réseau autorisé auquel l'iPhone est connecté en ce moment, s'il y en a un.
    func currentAuthorizedScopeID() -> UUID? { currentSubnet.flatMap { scopeID(covering: $0, on: identity) } }
    var identity: NetworkIdentity { link?.identity ?? .init() }
    /// Vrai si ce réseau précis n'a pas encore été déclaré.
    var needsDeclaration: Bool {
        guard let n = currentSubnet else { return false }
        if identity.isEmpty { return scopeID(covering: n) == nil }
        return services.bindings.automatic(identity, among: scopeIDs(covering: n)) == nil
    }

    /// Vrai si l'iPhone est sur un réseau de même adresse que ce périmètre, sans qu'il lui ait été rattaché.
    func needsConfirmation(_ scope: UUID) -> Bool {
        guard let n = currentSubnet, !identity.isEmpty, scopeIDs(covering: n).contains(scope) else { return false }
        return services.bindings.declared(identity, among: [scope]) == nil && services.bindings.allows(scope, on: identity)
    }

    func connected(_ s: ConnectionSnapshot) {
        if link?.identity != s.identity || link?.network != s.network { autoScanNote = nil }
        link = s
        autoScan(s)
    }
    /// Analyse automatique du réseau connecté, uniquement sur un réseau que l'utilisateur a déclaré.
    private func autoScan(_ snapshot: ConnectionSnapshot) {
        // En arrière-plan (réveil par la montre), iOS couperait l'analyse ; elle repart au retour au premier plan.
        guard UIApplication.shared.applicationState != .background else { return }
        guard (try? services.repository.settings())?.autoScanKnownNetworks == true, let net = snapshot.network, let ip = snapshot.ip else { return }
        let n = NetworkModel.scannable(ip: ip, network: net)
        guard let id = services.bindings.automatic(snapshot.identity, among: scopeIDs(covering: n)), !services.operations.isRunning(.network) else { return }
        // Une seule analyse automatique par réseau toutes les 10 minutes.
        if let last = lastAutoScan[id], Date().timeIntervalSince(last) < 600 { return }
        lastAutoScan[id] = Date()
        let label = (try? services.repository.policy())?.scopes.first { $0.id == id }?.label ?? n.description
        autoScanNote = "Analyse automatique de « \(label) »…"
        Task {
            let o = await scan(scopeID: id, profile: .common)
            autoScanNote = o.status == .completed ? "Analysé automatiquement : « \(label) »" : nil
        }
    }

    @discardableResult
    func scan(scopeID: UUID, profile: PortProfile, id: UUID = UUID(), origin: AppServices.Origin = .phone) async -> CyberOperation {
        let scope = (try? services.repository.policy())?.scopes.first { $0.id == scopeID }
        return await services.operations.run(id: id, module: .network, action: "Analyse réseau (\(profile.title.lowercased()))", scope: scope?.target.description) { [self] progress in
            guard let scope, case .network(let network) = scope.target else { throw CyberError.notFound("périmètre réseau") }
            try await services.verifyPresence(on: network, scope: scopeID, origin: origin)
            let report = try await engine.scan(network, ports: profile.ports, policy: services.repository.policy()) { await progress($0) }
            // Conserver ce relevé vide ferait passer un réseau muet, ou une permission manquante, pour un réseau sain.
            guard !report.hosts.isEmpty else {
                throw CyberError.unavailable("Aucun appareil n'a répondu sur \(network). Vérifiez le Wi-Fi et l'accès au réseau local (Réglages iOS › Confidentialité › Réseau local).")
            }
            // Cible retirée pendant l'analyse : enregistrer recréerait ce que sa suppression vient d'effacer.
            guard try services.repository.policy().scopes.contains(where: { $0.id == scope.id }) else { throw CyberError.notFound("périmètre réseau") }
            lastReport = report
            let outcome = try services.repository.store(report, scope: scope)
            lastDiff = outcome.diff
            for d in outcome.newDevices {
                services.raise(SecurityEvent(module: .network, severity: .medium, title: "Nouvel appareil", detail: "\(d.displayName) (\(d.ip)) sur \(scope.label)", key: "device|\(d.key)"))
            }
            services.onDataChange?()
            return "\(report.hosts.count) appareil(s) ont répondu, \(outcome.newDevices.count) nouveau(x)"
        }
    }

    /// Test de ports ciblé sur un appareil du périmètre.
    func testPorts(of device: DeviceRecord, ports: [UInt16] = PortProfile.extended.ports) async {
        guard let ip = IPv4(device.ip), let target = IPv4Network(address: ip, prefix: 32) else { return }
        services.report(await services.operations.run(module: .network, action: "Test de ports", scope: device.ip) { [self] progress in
            try await services.verifyPresence(on: target, scope: device.key.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) })
            let report = try await engine.scan(target, ports: ports, policy: services.repository.policy()) { await progress($0) }
            guard let h = report.hosts.first else { throw CyberError.unavailable("\(device.ip) n'a répondu sur aucun des \(report.ports.count) ports testés.") }
            guard device.modelContext != nil else { throw CyberError.notFound("appareil") } // effacé pendant le test
            try services.repository.update(device, with: h, tested: report.ports)
            return "\(h.openPorts.count) port(s) ouvert(s) sur \(report.ports.count) testés"
        })
    }

    /// Transforme le dernier scan en constats de risque (services dangereux exposés).
    func riskFindings() -> [NetworkFinding] { lastReport.map(NetworkRisk.assess) ?? [] }
    func addRisks(to project: PentestProjectRecord) throws -> Int {
        var added = 0
        for f in riskFindings() where f.severity > .info {
            let title = "\(f.title) — \(f.host)"
            guard !project.findings.contains(where: { $0.title == title }) else { continue }
            let rec = PentestFindingRecord(title: title, category: PentestCategory.networkExposure.rawValue, severity: f.severity)
            rec.target = f.host; rec.details = f.detail; rec.recommendation = f.recommendation
            services.repository.context.insert(rec); rec.project = project; added += 1
        }
        project.updatedAt = Date(); try services.repository.save(); services.onDataChange?()
        return added
    }
}

/// Analyse du Wi-Fi actuel en un geste. La déclaration d'autorisation n'est demandée qu'une fois par réseau.
struct QuickScanButton: View {
    @Environment(AppModel.self) private var app
    @State private var asking: IPv4Network?
    var body: some View {
        if app.services.operations.isRunning(.network) { RunningRow(module: .network) }
        else {
            Button {
                guard let i = LocalInterface.wifi() else { app.services.message = "Connectez l'iPhone à un réseau Wi-Fi."; return }
                let n = NetworkModel.scannable(ip: i.ip, network: i.network)
                if app.network.needsDeclaration { asking = n } else { scan(n) }
            } label: { Label("Analyser mon Wi-Fi", systemImage: "wifi").fontWeight(.semibold) }
                .cyberRow()
                .declareNetwork($asking)
        }
    }
    private func scan(_ n: IPv4Network) {
        guard let id = app.services.attempt({ try app.network.authorizeOwned(n, on: app.network.identity) }) else { return }
        app.network.start(id)
    }
}

extension NetworkModel {
    func start(_ id: UUID) {
        Task {
            services.report(await scan(scopeID: id, profile: .common))
        }
    }
}

extension View {
    /// Déclaration du réseau actuel, puis analyse. Rien n'est autorisé sans ce choix explicite.
    func declareNetwork(_ asking: Binding<IPv4Network?>) -> some View { modifier(DeclareNetwork(asking: asking)) }
}

struct DeclareNetwork: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var asking: IPv4Network?
    func body(content: Content) -> some View {
        content.confirmationDialog("Le réseau \(app.wifi.current?.ssid ?? asking?.description ?? "") est-il à vous, ou êtes-vous autorisé à l'analyser ?",
                                   isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { n in
            let known = app.network.candidates(for: n)
            ForEach(known) { s in
                Button("Oui, c'est « \(s.label) »") { app.network.recognize(s.id, on: app.network.identity); app.network.start(s.id) }
            }
            Button(known.isEmpty ? "Oui, analyser" : "Oui, c'est un autre réseau") {
                guard let id = app.services.attempt({ try app.network.authorizeOwned(n, on: app.network.identity) }) else { return }
                app.network.start(id)
            }
        }
    }
}

struct NetworkView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \ScopeRecord.createdAt) private var scopes: [ScopeRecord]
    @Query(sort: \DeviceRecord.sortKey) private var devices: [DeviceRecord]
    @Environment(\.scenePhase) private var phase
    @State private var selection: UUID?
    @State private var profile = PortProfile.common
    @State private var addingScope = false
    @State private var confirming: IPv4Network?
    @State private var search = ""

    private var networks: [AuthorizedScope] {
        scopes.compactMap(\.value).filter { if case .network = $0.target { !$0.isExpired(at: Date()) } else { false } }
    }
    private var selected: AuthorizedScope? { networks.first { $0.id == selection } ?? networks.first }
    private var visible: [DeviceRecord] {
        guard let id = selected?.id.uuidString else { return [] }
        return devices.filter { d in
            d.key.hasPrefix(id) && (search.isEmpty || [d.ip, d.displayName, d.declaredModel ?? ""].contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    private var currentIsSelected: Bool { selected != nil && selected?.id == app.network.currentAuthorizedScopeID() }

    var body: some View {
        List {
            if let note = app.network.autoScanNote { Label(note, systemImage: "wifi").font(.caption).foregroundStyle(CW.green).cyberRow() }
            CurrentNetworkBanner()
            if currentIsSelected, let c = app.wifi.current {
                Section("Réseau connecté") {
                    diag("Nom (SSID)", c.ssid)
                    diag("Reconnu par", c.accessPoint != nil ? "Borne Wi-Fi" : c.ipv6Prefixes.isEmpty ? nil : "Préfixe IPv6")
                    if c.identity.isEmpty {
                        Text("Sans nom de Wi-Fi ni IPv6, l'app ne peut pas distinguer deux réseaux de même adresse : lancez l'analyse à la main.").font(.caption).foregroundStyle(CW.orange).cyberRow()
                        if app.wifi.locationStatus == .notDetermined { Button("Autoriser l'accès au nom du réseau", systemImage: "location") { app.wifi.requestSSIDAccess() }.cyberRow() }
                    }
                    if let enc = app.wifi.isEncrypted { Label(enc ? "Chiffré" : "Non chiffré", systemImage: enc ? "lock.fill" : "lock.open.fill").foregroundStyle(enc ? CW.green : CW.red).cyberRow() }
                    diag("Sécurité", c.security)
                    diag("Passerelle", c.gateway)
                    diag("DNS", c.dnsServers.isEmpty ? nil : c.dnsServers.joined(separator: ", "))
                }
            }
            Section {
                if networks.isEmpty {
                    QuickScanButton()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Autre réseau").font(.headline)
                        Text("Déclarez un réseau précis que vous possédez ou êtes autorisé à analyser.").font(.caption).foregroundStyle(CW.secondary)
                        Button("Autoriser un réseau", systemImage: "plus") { addingScope = true }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                    }.cyberRow()
                } else {
                    Picker("Réseau", selection: Binding(get: { selected?.id }, set: { selection = $0 })) {
                        ForEach(networks) { Text("\($0.label) · \($0.target.description)").tag(UUID?.some($0.id)) }
                    }.cyberRow()
                    Picker("Ports", selection: $profile) { ForEach(PortProfile.allCases) { Text("\($0.title) (\($0.ports.count))").tag($0) } }.cyberRow()
                    if app.services.operations.isRunning(.network) { RunningRow(module: .network) }
                    else {
                        Button("Lancer l'analyse", systemImage: "play.fill") {
                            guard let s = selected else { return }
                            if app.network.needsConfirmation(s.id) { confirming = app.network.currentSubnet } else { Task { app.services.report(await app.network.scan(scopeID: s.id, profile: profile)) } }
                        }.fontWeight(.semibold).cyberRow()
                    }
                }
            } footer: { if !networks.isEmpty { Text("Connexions TCP standard et annonces Bonjour. Un appareil totalement silencieux reste invisible.") } }

            if let d = app.network.lastDiff, !d.isEmpty { Section("Depuis l'analyse précédente") { DiffRows(diff: d) } }

            let online = visible.filter(\.respondedLastScan)
            if !online.isEmpty {
                Section {
                    RadarView(blips: online.prefix(80).map { .init(id: $0.radarID, strength: $0.radarStrength, highlighted: false, color: $0.risk.color) },
                              isActive: app.services.operations.isRunning(.network), label: "Radar du réseau")
                        .frame(maxHeight: 240).frame(maxWidth: .infinity).listRowBackground(Color.clear)
                    ForEach([Severity.critical, .high, .medium, .low], id: \.self) { s in
                        let n = online.count { $0.risk == s }
                        if n > 0 { Label("\(n) appareil(s) · \(s == .low ? "rien de sensible parmi les ports testés" : "risque " + s.title.lowercased())", systemImage: s.symbol).font(.caption).foregroundStyle(s.color).cyberRow() }
                    }
                } footer: { Text("Plus un point est proche du centre, plus l'appareil répond vite. La couleur vient des services exposés : c'est une exposition à vérifier, pas une faille prouvée.") }
            }
            Section("Appareils (\(visible.count { $0.respondedLastScan }) en ligne)") {
                ForEach(visible) { d in NavigationLink { DeviceView(device: d) } label: { DeviceRow(device: d) }.cyberRow() }
                if visible.isEmpty && !networks.isEmpty { Text("Lancez une analyse pour découvrir les appareils.").foregroundStyle(CW.secondary).cyberRow() }
            }
            if !app.network.riskFindings().isEmpty {
                Section("Sécurité") {
                    NavigationLink { NetworkRiskView() } label: {
                        let f = app.network.riskFindings()
                        Label("Audit de risques (\(f.count))", systemImage: "exclamationmark.shield.fill").foregroundStyle(NetworkRisk.level(f) >= .high ? CW.red : CW.orange)
                    }.cyberRow()
                }
            }
        }
        .task { await app.wifi.refresh(); if selection == nil { selection = app.network.currentAuthorizedScopeID() } }
        .onChange(of: app.network.currentAuthorizedScopeID()) { _, id in if let id { selection = id } }
        .onChange(of: phase) { _, p in if p == .active { Task { await app.wifi.refresh() } } }
        .searchable(text: $search, prompt: "IP, nom, modèle")
        .navigationTitle("Réseau").cyberScreen()
        .toolbar {
            NavigationLink { ScanHistoryView() } label: { Label("Historique", systemImage: "clock.arrow.circlepath") }
            Button("Autoriser un réseau", systemImage: "plus") { addingScope = true }
        }
        .sheet(isPresented: $addingScope) { ScopeEditor(suggestion: LocalInterface.wifi()?.network.description) }
        .declareNetwork($confirming)
    }

    private func diag(_ title: String, _ value: String?) -> some View {
        LabeledContent(title) { Text(value ?? "Non accessible").foregroundStyle(value == nil ? CW.secondary : .white) }.font(.callout).cyberRow()
    }
}

/// Proposée seulement quand l'iPhone est sur un Wi-Fi hors périmètre : un geste pour le déclarer sien et l'analyser.
struct CurrentNetworkBanner: View {
    @Environment(AppModel.self) private var app
    @State private var asking: IPv4Network?
    var body: some View {
        if app.network.needsDeclaration, let n = app.network.currentSubnet {
            let name = app.wifi.current?.ssid ?? n.description
            VStack(alignment: .leading, spacing: 6) {
                Label("Nouveau réseau : \(name)", systemImage: "wifi.exclamationmark").font(.subheadline.weight(.semibold))
                Text("Ce réseau n'a pas été déclaré. Rien n'est analysé tant que vous ne le déclarez pas vôtre.").font(.caption).foregroundStyle(CW.secondary)
                Button("C'est mon réseau, l'analyser", systemImage: "checkmark.shield") { asking = n }.buttonStyle(.borderedProminent).foregroundStyle(.black)
            }.cyberRow()
            .declareNetwork($asking)
        }
    }
}

struct DiffRows: View {
    let diff: ScanDiff
    var body: some View {
        Group {
            if !diff.appeared.isEmpty { Label("Apparus : " + diff.appeared.map(\.description).joined(separator: ", "), systemImage: "plus.circle").foregroundStyle(CW.green) }
            if !diff.silent.isEmpty { Label("Sans réponse : " + diff.silent.map(\.description).joined(separator: ", "), systemImage: "minus.circle").foregroundStyle(CW.secondary) }
            ForEach(diff.portChanges, id: \.ip) { c in
                Label(c.ip.description + (c.opened.isEmpty ? "" : " · ouverts \(c.opened.map(String.init).joined(separator: ", "))")
                    + (c.closed.isEmpty ? "" : " · fermés \(c.closed.map(String.init).joined(separator: ", "))"), systemImage: "arrow.left.arrow.right").foregroundStyle(CW.orange)
            }
        }.font(.caption).cyberRow()
    }
}

extension DeviceRecord {
    var findings: [NetworkFinding] { lastObservation.map { NetworkRisk.assess(hosts: [$0]) } ?? [] }
    /// `low` : rien de sensible parmi les ports testés, ce qui ne prouve pas l'absence de faille.
    var risk: Severity { max(NetworkRisk.level(findings), .low) }
    /// Position stable sur le radar, tirée de l'adresse.
    var radarID: UUID { let v = UInt32(truncatingIfNeeded: sortKey) &* 2_654_435_769; return UUID(uuid: (UInt8(v >> 24), UInt8(v >> 16 & 255), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(sortKey >> 24 & 255), UInt8(sortKey >> 16 & 255), UInt8(sortKey >> 8 & 255), UInt8(sortKey & 255))) }
    /// 1 ms ou moins au centre, 1 s au bord ; sans mesure, à mi-distance.
    var radarStrength: Double { lastObservation?.latencyMS.map { 1 - min(max(log10(max($0, 1)) / 3, 0), 1) } ?? 0.5 }
}

struct DeviceRow: View {
    let device: DeviceRecord
    var body: some View {
        HStack {
            Image(systemName: device.respondedLastScan ? "circle.fill" : "circle").font(.caption2)
                .foregroundStyle(device.respondedLastScan ? device.risk.color : CW.secondary)
                .accessibilityLabel(device.respondedLastScan ? "Présent" : "Sans réponse")
            VStack(alignment: .leading) {
                Text(device.displayName).font(.subheadline.bold()).lineLimit(1)
                Text(device.ip).font(.caption.monospaced()).foregroundStyle(CW.secondary)
            }
            Spacer()
            if device.respondedLastScan, device.risk > .low { SeverityBadge(device.risk) }
            else if !device.isAcknowledged { Text("À identifier").font(.caption2).foregroundStyle(CW.orange) }
        }
    }
}

struct DeviceView: View {
    @Environment(AppModel.self) private var app
    @Bindable var device: DeviceRecord
    private static func page(_ ip: String, _ port: UInt16) -> URL? {
        switch port {
        case 80, 3000, 8080, 8123: URL(string: "http://\(ip):\(port)")
        case 443, 8006, 8443: URL(string: "https://\(ip):\(port)")
        default: nil
        }
    }
    private func test(_ ports: [UInt16]) { Task { await app.network.testPorts(of: device, ports: ports) } }
    var body: some View {
        let o = device.lastObservation
        List {
            Section("Identité") {
                TextField("Nom personnalisé", text: Binding(get: { device.customName ?? "" }, set: { device.customName = $0.isEmpty ? nil : $0 })).cyberRow()
                LabeledContent("Adresse IP", value: device.ip).cyberRow()
                LabeledContent("Nom DNS", value: device.hostname ?? "Non publié").cyberRow()
                if let m = device.declaredModel { LabeledContent("Modèle (déclaré)", value: m).cyberRow() }
                if let v = device.declaredVendor { LabeledContent("Constructeur (déclaré)", value: v).cyberRow() }
                LabeledContent("Adresse MAC", value: "Inaccessible sur iOS").cyberRow()
                Toggle("Appareil reconnu", isOn: $device.isAcknowledged).cyberRow()
            }
            Section {
                ForEach(device.findings) { f in
                    VStack(alignment: .leading, spacing: 4) {
                        SeverityBadge(f.severity, text: f.title)
                        Text(f.detail).font(.caption)
                        Text(f.recommendation).font(.caption).foregroundStyle(CW.secondary)
                    }.cyberRow()
                }
                if device.findings.isEmpty { Text("Rien de sensible parmi les ports testés").foregroundStyle(CW.secondary).cyberRow() }
            } header: { Text("Risque") }
            let ways = ConnectionGuide.ways(o?.openPorts.map(\.port) ?? [], ip: device.ip)
            if !ways.isEmpty {
                Section {
                    ForEach(ways) { w in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(w.title).font(.subheadline.bold())
                            Text(w.how).font(.caption).foregroundStyle(CW.secondary).textSelection(.enabled)
                        }.cyberRow()
                    }
                } header: { Text("Comment s'y connecter") } footer: { Text("Avec vos propres identifiants. L'app n'en essaie aucun.") }
            }
            Section("Présence") {
                LabeledContent("État", value: device.respondedLastScan ? "A répondu" : "Sans réponse").cyberRow()
                LabeledContent("Vu la première fois", value: device.firstSeen.formatted(date: .abbreviated, time: .shortened)).cyberRow()
                LabeledContent("Vu la dernière fois", value: device.lastSeen.formatted(date: .abbreviated, time: .shortened)).cyberRow()
                if let l = o?.latencyMS { LabeledContent("Latence TCP", value: String(format: "%.1f ms", l)).cyberRow() }
            }
            Section {
                ForEach(o?.openPorts ?? []) { p in
                    HStack {
                        Text("\(p.port)").font(.body.monospaced()).foregroundStyle(WellKnownPorts.cleartext.contains(p.port) ? CW.orange : CW.green)
                        Spacer()
                        Text(p.usualService.map { "\($0) (supposé)" } ?? "Service inconnu").font(.caption).foregroundStyle(CW.secondary)
                        if let u = Self.page(device.ip, p.port) { Link(destination: u) { Image(systemName: "safari") }.accessibilityLabel("Ouvrir dans Safari") }
                    }.cyberRow()
                }
                if o?.openPorts.isEmpty != false { Text("Aucun port ouvert parmi ceux testés").foregroundStyle(CW.secondary).cyberRow() }
                if app.services.operations.isRunning(.network) { RunningRow(module: .network) }
                else {
                    Menu {
                        Button("Courants (\(PortProfile.extended.ports.count))") { test(PortProfile.extended.ports) }
                        Button("1 à 1024") { test(Array(1...1024)) }
                        Button("Tous (65 535), plusieurs minutes") { test(Array(1...65_535)) }
                    } label: { Label("Tester les ports", systemImage: "bolt.horizontal") }.cyberRow()
                }
                if let open = o?.openPorts, !open.isEmpty {
                    NavigationLink { AuditView(host: device.ip, ports: open.map(\.port)) } label: { Label("Auditer les services", systemImage: "checkmark.shield").fontWeight(.semibold) }.cyberRow()
                }
            } header: { Text("Ports TCP ouverts") } footer: { Text("Service déduit du numéro de port. L'audit l'identifie en dialoguant avec lui.") }
            if let s = o?.services, !s.isEmpty {
                Section("Annonces Bonjour") {
                    ForEach(s, id: \.self) { a in VStack(alignment: .leading) { Text(a.name); Text(a.type).font(.caption.monospaced()).foregroundStyle(CW.secondary) }.cyberRow() }
                }
            }
        }
        .navigationTitle(device.displayName).cyberScreen()
        .onDisappear { app.services.attempt { try app.services.repository.save() } }
    }
}

struct ScanHistoryView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \ScanSessionRecord.startedAt, order: .reverse) private var sessions: [ScanSessionRecord]
    var body: some View {
        List {
            ForEach(sessions) { s in
                NavigationLink { ScanSessionView(session: s) } label: {
                    VStack(alignment: .leading) {
                        Text(s.startedAt.formatted(date: .abbreviated, time: .shortened)).font(.subheadline.bold())
                        Text("\(s.network?.label ?? "Réseau supprimé") · \(s.hostCount) appareils · \(s.portCount) ports").font(.caption).foregroundStyle(CW.secondary)
                    }
                }.cyberRow()
            }
            .onDelete { set in app.services.attempt { set.map { sessions[$0] }.forEach(app.services.repository.context.delete); try app.services.repository.save() } }
        }
        .overlay { if sessions.isEmpty { ContentUnavailableView("Aucune analyse", systemImage: "network.slash") } }
        .navigationTitle("Analyses").cyberScreen()
    }
}

struct ScanSessionView: View {
    @Environment(AppModel.self) private var app
    let session: ScanSessionRecord
    @State private var reference: ScanSessionRecord?
    @State private var export: ExportFile?
    private var others: [ScanSessionRecord] { (session.network?.sessions ?? []).filter { $0.uuid != session.uuid }.sorted { $0.startedAt > $1.startedAt } }

    var body: some View {
        let report = try? app.services.repository.decodeReport(session)
        List {
            Section("Comparer avec") {
                Picker("Analyse de référence", selection: $reference) {
                    Text("Aucune").tag(ScanSessionRecord?.none)
                    ForEach(others) { Text($0.startedAt.formatted(date: .numeric, time: .shortened)).tag(ScanSessionRecord?.some($0)) }
                }.cyberRow()
                if let r = reference, let old = try? app.services.repository.decodeReport(r), let report {
                    let d = r.startedAt < session.startedAt ? ScanDiff(from: old, to: report) : ScanDiff(from: report, to: old)
                    if d.isEmpty { Text("Aucune différence").foregroundStyle(CW.secondary).cyberRow() } else { DiffRows(diff: d) }
                }
            }
            Section("Appareils") {
                ForEach(report?.hosts ?? []) { h in
                    VStack(alignment: .leading) {
                        Text(h.displayName).font(.subheadline.bold())
                        Text("\(h.ip.description) · \(h.openPorts.isEmpty ? "aucun port ouvert" : h.openPorts.map { "\($0.port)" }.joined(separator: ", "))").font(.caption.monospaced()).foregroundStyle(CW.secondary)
                    }.cyberRow()
                }
            }
        }
        .navigationTitle(session.startedAt.formatted(date: .numeric, time: .shortened)).cyberScreen()
        .toolbar {
            if let report {
                Menu("Exporter", systemImage: "square.and.arrow.up") {
                    Button("JSON") { export = app.services.attempt { try ExportFile(name: "scan.json", data: report.json()) } }
                    Button("CSV") { export = app.services.attempt { try ExportFile(name: "scan.csv", data: Data(report.csv().utf8)) } }
                }
            }
        }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }
}

/// Déclaration d'une cible autorisée.
struct ScopeEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var suggestion: String?
    @State private var target = ""
    @State private var label = ""
    @State private var justification = ""
    @State private var expires = false
    @State private var expiry = Date().addingTimeInterval(30 * 86400)
    @State private var attested = false
    @State private var isCurrentNetwork = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.1.0/24, serveur.fr, *.exemple.fr", text: $target).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced())
                    if let s = suggestion, target != s { Button("Utiliser le réseau Wi-Fi actuel (\(s))") { target = s; isCurrentNetwork = true } }
                    TextField("Nom (ex. Maison)", text: $label)
                } header: { Text("Cible") }
                Section("Autorisation") {
                    TextField("Base de l'autorisation (propriétaire, contrat n°…)", text: $justification, axis: .vertical)
                    Toggle("Date de fin", isOn: $expires)
                    if expires { DatePicker("Expire le", selection: $expiry, in: Date()..., displayedComponents: .date) }
                    Toggle("Je possède cette cible ou dispose d'une autorisation explicite pour la tester", isOn: $attested)
                }
                if let error { Text(error).foregroundStyle(CW.red) }
            }
            .navigationTitle("Cible autorisée").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Autoriser", action: save).disabled(!attested || target.isEmpty) }
            }
        }
    }
    private func save() {
        do {
            let s = try AuthorizedScope(label: label, target: .init(parsing: target), justification: justification, expiresAt: expires ? expiry : nil)
            app.services.repository.context.insert(ScopeRecord(s))
            try app.services.repository.save()
            // L'utilisateur a désigné le réseau où il se trouve : le lier évite de le confondre avec un autre de même adresse.
            if isCurrentNetwork, target == suggestion { app.services.bindings.bind(app.network.identity, to: s.id) }
            app.services.onDataChange?()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
