import CryptoSecurity
import CyberCore
import CyberDesign
import Database
import NetworkScanner
import PentestManager
import SecurityEngine
import ServiceAudit
import SwiftData
import SwiftUI
import VulnerabilityMonitor

@Observable
final class AuditModel {
    /// Rapprochement d'un logiciel annoncé avec NVD. Jamais une preuve de vulnérabilité.
    struct Match: Identifiable {
        var id: String { software.title }
        let software: DetectedSoftware
        var records: [VulnerabilityRecord]
        var error: String?
    }
    private let services: AppServices
    @ObservationIgnored private let auditor: ServiceAuditor
    @ObservationIgnored private let source: VulnerabilityService
    private(set) var reports: [String: AuditReport] = [:]
    private(set) var matches: [String: [Match]] = [:]
    private(set) var diffs: [String: AuditDiff] = [:]

    init(_ s: AppServices, transport: any AuditTransport = NetworkTransport()) {
        services = s
        auditor = ServiceAuditor(transport: transport)
        source = s.vulnerabilitySource
    }

    @discardableResult
    func audit(_ host: String, ports: [UInt16], accessChecks: Bool) async -> CyberOperation {
        await services.operations.run(module: .pentest, action: accessChecks ? "Audit de services, accès anonymes compris" : "Audit de services", scope: host) { [self] progress in
            if let ip = IPv4(host), let n = IPv4Network(address: ip, prefix: 32) { try await services.verifyPresence(on: n) }
            let r = try await auditor.audit(host: host, ports: ports, accessChecks: accessChecks, policy: services.repository.policy()) { await progress($0) }
            try services.repository.policy().authorize(host: host) // retirée pendant l'audit : rien n'est gardé
            let previous = previousReport(host)
            reports[host] = r
            matches[host] = nil
            diffs[host] = previous.map { AuditDiff(from: $0, to: r) }
            try r.json().write(to: file(host), options: [.atomic, .completeFileProtection])
            for f in r.findings where f.severity >= .high {
                services.raise(SecurityEvent(module: .pentest, severity: f.severity, title: f.title, detail: "\(host):\(f.port). \(f.evidence)", key: "audit|\(host)|\(f.id)"))
            }
            services.onDataChange?()
            return "\(r.services.count { $0.name != nil }) service(s) identifié(s), \(r.findings.count) constat(s)"
        }
    }

    /// Dernier audit de chaque machine, gardé chiffré par iOS pour la comparaison suivante.
    private func file(_ host: String) throws -> URL {
        let dir = URL.applicationSupportDirectory.appending(path: "Audits", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: String(host.map { $0.isLetter || $0.isNumber || "-.".contains($0) ? $0 : "_" }) + ".json")
    }
    private func previousReport(_ host: String) -> AuditReport? {
        if let r = reports[host] { return r }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (try? file(host)).flatMap { try? Data(contentsOf: $0) }.flatMap { try? d.decode(AuditReport.self, from: $0) }
    }
    /// Une cible supprimée emporte ses audits : ils décrivent ses faiblesses.
    func forgetUncovered() throws {
        let policy = try services.repository.policy(), folder = try file("x").deletingLastPathComponent()
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let host = (try? Data(contentsOf: url)).flatMap { try? d.decode(AuditReport.self, from: $0) }?.host
            if let host, Self.isCovered(host, by: policy) { continue }
            try FileManager.default.removeItem(at: url)
        }
        for host in reports.keys where !Self.isCovered(host, by: policy) { reports[host] = nil; matches[host] = nil; diffs[host] = nil }
    }
    /// Expirée, une cible reste déclarée : seule sa suppression efface.
    private static func isCovered(_ host: String, by policy: ScopePolicy) -> Bool {
        guard let target = try? AuthorizedScope.Target(parsing: host) else { return false }
        return !policy.covering(target, at: .distantPast).isEmpty
    }
    /// Recharge le dernier audit à l'ouverture de l'écran.
    func load(_ host: String) { if reports[host] == nil { reports[host] = previousReport(host) } }

    private static func priority(_ v: VulnerabilityRecord) -> (Int, Double, Double) {
        (v.kevAdded != nil ? 1 : 0, v.epss?.probability ?? 0, v.cvss?.score ?? 0)
    }
    private static func line(_ v: VulnerabilityRecord) -> String {
        var parts = ["- \(v.id)"]
        if let c = v.cvss { parts.append(String(format: "CVSS %.1f", c.score)) }
        if let e = v.epss { parts.append(String(format: "EPSS %.1f %%", e.probability * 100)) }
        if v.kevAdded != nil { parts.append("exploitation constatée (CISA)") }
        return parts.joined(separator: ", ")
    }

    func findCVEs(_ host: String) async {
        guard let list = reports[host]?.software, !list.isEmpty else { return }
        services.report(await services.operations.run(module: .vulnerabilities, action: "CVE des services audités", scope: host) { [self] progress in
            var out: [Match] = []
            for (i, d) in list.enumerated() {
                try Task.checkCancellation()
                do {
                    let s = try DeclaredSoftware(vendor: d.vendor, product: d.product, version: d.version)
                    let hits = try await source.review(s).hits.map(\.record)
                    // Exploitées d'abord, puis les plus susceptibles de l'être.
                    out.append(Match(software: d, records: hits.sorted { Self.priority($0) > Self.priority($1) }))
                } catch is CancellationError { throw CancellationError() }
                catch { out.append(Match(software: d, records: [], error: error.localizedDescription)) }
                matches[host] = out
                progress(Double(i + 1) / Double(list.count))
            }
            return "\(out.reduce(0) { $0 + $1.records.count }) CVE à vérifier"
        })
    }

    /// Ajoute les constats au projet, sans doublon. Refusé si la cible n'est pas dans le périmètre de CE projet.
    func add(_ host: String, to project: PentestProjectRecord) throws -> Int {
        guard let r = reports[host] else { throw CyberError.notFound("audit") }
        try ScopePolicy(scopes: project.scopes.compactMap(\.value)).authorize(host: host)
        let when = r.finishedAt.formatted(date: .numeric, time: .shortened)
        var added = 0
        func insert(_ title: String, _ category: PentestCategory, _ severity: Severity, _ details: String, _ fix: String) {
            guard !project.findings.contains(where: { $0.title == title && $0.target == host }) else { return }
            let f = PentestFindingRecord(title: title, category: category.rawValue, severity: severity)
            f.target = host; f.details = details; f.recommendation = fix
            services.repository.context.insert(f)
            f.project = project
            added += 1
        }
        for f in r.findings {
            insert("\(f.title) (port \(f.port))", f.category, f.severity, "Observé le \(when) : \(f.evidence)\n\nRéférence : \(f.reference)", f.recommendation)
        }
        for m in matches[host] ?? [] where !m.records.isEmpty {
            let top = m.records.prefix(10).map(Self.line).joined(separator: "\n")
            insert("\(m.software.title) : \(m.records.count) CVE à vérifier", .inventory, m.records.contains { $0.kevAdded != nil } ? .medium : .low,
                   "Version annoncée le \(when). Rapprochement par numéro de version : la vulnérabilité n'est pas démontrée."
                   + (m.software.isDistributionBuild ? " Paquet de distribution : des correctifs ont pu être rétroportés." : "") + "\n\n\(top)",
                   "Vérifier la version du paquet et ses correctifs, puis mettre à jour.")
        }
        project.updatedAt = Date()
        try services.repository.save()
        services.onDataChange?()
        return added
    }
}

struct AuditView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \PentestProjectRecord.updatedAt, order: .reverse) private var projects: [PentestProjectRecord]
    let host: String
    let ports: [UInt16]
    @State private var accessChecks = true
    @State private var confirming = false
    @State private var export: ExportFile?

    var body: some View {
        let report = app.audit.reports[host]
        List {
            Section {
                Toggle("Tester les accès sans mot de passe", isOn: $accessChecks).cyberRow()
                if app.services.operations.isRunning(.pentest) { RunningRow(module: .pentest) }
                else { Button(report == nil ? "Lancer l'audit" : "Relancer l'audit", systemImage: "play.fill") { confirming = true }.fontWeight(.semibold).disabled(ports.isEmpty).cyberRow() }
            } header: { Text("\(host) · \(ports.count) port(s)") } footer: {
                Text("Identifie chaque service en dialoguant avec lui et relève sa configuration. Aucun exploit, aucun essai de mot de passe, aucune écriture. L'option teste FTP anonyme, MQTT et Redis ouverts.")
            }
            if let d = app.audit.diffs[host] {
                Section("Depuis l'audit précédent") {
                    if d.isEmpty { Text("Aucun changement").foregroundStyle(CW.secondary).cyberRow() }
                    ForEach(d.appeared) { Label("\($0.title) (port \($0.port))", systemImage: "plus.circle").foregroundStyle(CW.red).font(.caption).cyberRow() }
                    ForEach(d.resolved) { Label("Corrigé : \($0.title) (port \($0.port))", systemImage: "checkmark.circle").foregroundStyle(CW.green).font(.caption).cyberRow() }
                    ForEach(d.unverified) { Label("Non revérifié : \($0.title) (port \($0.port))", systemImage: "questionmark.circle").foregroundStyle(CW.secondary).font(.caption).cyberRow() }
                    ForEach(d.versionChanges, id: \.self) { Label($0, systemImage: "arrow.left.arrow.right").font(.caption).cyberRow() }
                }
            }
            if let report {
                Text("Audit du \(report.finishedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(CW.secondary).cyberRow()
                if !report.findings.isEmpty { Section("Synthèse") { AssistantText(title: "Rédiger la synthèse", prompt: Assistant.summaryPrompt(report)).id(report.finishedAt).cyberRow() } }
                results(report)
            }
        }
        .navigationTitle("Audit").cyberScreen()
        .onAppear { app.audit.load(host) }
        .toolbar {
            if let report {
                Menu("Exporter", systemImage: "square.and.arrow.up") {
                    ForEach(projects.filter { !$0.isArchived }) { p in
                        Button("Ajouter à « \(p.name) »", systemImage: "checklist") {
                            if let n = app.services.attempt({ try app.audit.add(host, to: p) }) { app.services.message = "\(n) constat(s) ajouté(s) à « \(p.name) »." }
                        }
                    }
                    Button("Fichier JSON", systemImage: "doc") { export = app.services.attempt { try ExportFile(name: "audit-\(host).json", data: report.json()) } }
                }
            }
        }
        .sheet(item: $export) { ShareSheet(file: $0) }
        .confirmationDialog("Auditer \(host) ? Quelques connexions par port, visibles dans les journaux de la machine.", isPresented: $confirming, titleVisibility: .visible) {
            Button("Lancer l'audit") {
                Task {
                    app.services.report(await app.audit.audit(host, ports: ports, accessChecks: accessChecks))
                }
            }
        }
    }

    @ViewBuilder private func results(_ r: AuditReport) -> some View {
        Section("Constats (\(r.findings.count))") {
            if r.findings.isEmpty { Text("Aucune mauvaise configuration parmi les points testés.").foregroundStyle(CW.secondary).cyberRow() }
            ForEach(r.findings) { f in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(f.evidence).font(.caption.monospaced()).textSelection(.enabled)
                        Text(f.recommendation).font(.caption)
                        Text("\(f.reference) · \(f.category.title)").font(.caption2).foregroundStyle(CW.secondary)
                        AssistantText(title: "Expliquer", prompt: Assistant.explainPrompt(f))
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading) { Text(f.title).font(.subheadline.bold()); Text("Port \(f.port)").font(.caption.monospaced()).foregroundStyle(CW.secondary) }
                        Spacer()
                        SeverityBadge(f.severity)
                    }
                }.cyberRow()
            }
        }
        Section {
            ForEach(r.services) { s in
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text("\(s.port)").font(.body.monospaced()).foregroundStyle(CW.green); Text(s.name ?? (s.reached == false ? "N'a pas répondu" : s.reached == nil ? "Non sollicité" : "Non identifié")).font(.subheadline.bold()) }
                    if s.incomplete == true { Text("Contrôle incomplet : une réponse manque. L'absence de constat ne prouve rien.").font(.caption2).foregroundStyle(CW.orange) }
                    if !s.software.isEmpty { Text(s.software.map(\.title).joined(separator: ", ")).font(.caption) }
                    if !s.tls.isEmpty { Text(s.tls.joined(separator: ", ")).font(.caption) }
                    if let b = s.banner { Text(b).font(.caption2.monospaced()).foregroundStyle(CW.secondary).lineLimit(3) }
                }.cyberRow()
            }
        } header: { Text("Services") } footer: { Text("Le protocole est reconnu dans la réponse. La version est celle que le service annonce.") }
        if !r.software.isEmpty {
            Section {
                ForEach(app.audit.matches[host] ?? []) { m in
                    DisclosureGroup {
                        if let e = m.error { Text(e).font(.caption).foregroundStyle(CW.orange) }
                        ForEach(m.records.prefix(20)) { v in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(v.id + (v.kevAdded != nil ? " · exploitée" : "")).font(.caption.bold()).foregroundStyle(v.kevAdded != nil ? CW.red : .primary)
                                    Text(v.summary).font(.caption2).foregroundStyle(CW.secondary).lineLimit(3)
                                }
                                Spacer()
                                if let c = v.cvss { SeverityBadge(Severity(cvssScore: c.score), text: String(format: "%.1f", c.score)) }
                            }
                        }
                    } label: { LabeledContent(m.software.title, value: m.error == nil ? "\(m.records.count) à vérifier" : "Échec") }.cyberRow()
                }
                if app.services.operations.isRunning(.vulnerabilities) { RunningRow(module: .vulnerabilities) }
                else { Button("Rechercher les CVE de ces versions", systemImage: "ladybug") { Task { await app.audit.findCVEs(host) } }.cyberRow() }
            } header: { Text("CVE") } footer: { Text("Comparaison par numéro de version : une CVE listée reste à vérifier. Les paquets Debian ou Ubuntu reçoivent des correctifs sans changer de version.") }
        }
    }
}
