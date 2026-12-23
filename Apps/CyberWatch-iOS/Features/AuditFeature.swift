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

    init(_ s: AppServices, transport: any AuditTransport = NetworkTransport()) {
        services = s
        auditor = ServiceAuditor(transport: transport)
        let secrets = s.secrets
        source = VulnerabilityService(http: s.http) { (try? secrets.load(SecretKey.nvdAPIKey)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) } }
    }

    @discardableResult
    func audit(_ host: String, ports: [UInt16], accessChecks: Bool) async -> CyberOperation {
        await services.operations.run(module: .pentest, action: accessChecks ? "Audit de services, accès anonymes compris" : "Audit de services", scope: host) { [self] progress in
            let r = try await auditor.audit(host: host, ports: ports, accessChecks: accessChecks, policy: services.repository.policy()) { await progress($0) }
            reports[host] = r
            matches[host] = nil
            for f in r.findings where f.severity >= .high {
                services.raise(SecurityEvent(module: .pentest, severity: f.severity, title: f.title, detail: "\(host):\(f.port). \(f.evidence)", key: "audit|\(host)|\(f.id)"))
            }
            services.onDataChange?()
            return "\(r.services.count { $0.name != nil }) service(s) identifié(s), \(r.findings.count) constat(s)"
        }
    }

    func findCVEs(_ host: String) async {
        guard let list = reports[host]?.software, !list.isEmpty else { return }
        await services.operations.run(module: .vulnerabilities, action: "CVE des services audités", scope: host) { [self] progress in
            var out: [Match] = []
            for (i, d) in list.enumerated() {
                try Task.checkCancellation()
                do {
                    let s = try DeclaredSoftware(vendor: d.vendor, product: d.product, version: d.version)
                    let hits = try await source.review(s).filter { $0.1.needsReview }.map(\.0)
                    // Exploitées d'abord, puis les plus susceptibles de l'être.
                    out.append(Match(software: d, records: hits.sorted {
                        ($0.kevAdded != nil ? 1 : 0, $0.epss?.probability ?? 0, $0.cvss?.score ?? 0) > ($1.kevAdded != nil ? 1 : 0, $1.epss?.probability ?? 0, $1.cvss?.score ?? 0)
                    }))
                } catch is CancellationError { throw CancellationError() }
                catch { out.append(Match(software: d, records: [], error: error.localizedDescription)) }
                matches[host] = out
                progress(Double(i + 1) / Double(list.count))
            }
            return "\(out.reduce(0) { $0 + $1.records.count }) CVE à vérifier"
        }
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
            let top = m.records.prefix(10).map { v in
                "- \(v.id)" + (v.cvss.map { String(format: ", CVSS %.1f", $0.score) } ?? "") + (v.epss.map { String(format: ", EPSS %.1f %%", $0.probability * 100) } ?? "") + (v.kevAdded != nil ? ", exploitation constatée (CISA)" : "")
            }.joined(separator: "\n")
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
            if let report { results(report) }
        }
        .navigationTitle("Audit").cyberScreen()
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
                    let o = await app.audit.audit(host, ports: ports, accessChecks: accessChecks)
                    if o.status == .failed { app.services.message = o.result }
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
                    HStack { Text("\(s.port)").font(.body.monospaced()).foregroundStyle(CW.green); Text(s.name ?? "Non identifié").font(.subheadline.bold()) }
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
