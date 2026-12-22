import CyberCore
import CyberDesign
import Database
import OSINT
import SecurityEngine
import SwiftData
import SwiftUI

@Observable
final class OSINTModel {
    private let services: AppServices
    private(set) var lastQuery: String?
    private(set) var failure: String?
    init(_ s: AppServices) { services = s }

    @discardableResult
    func lookup(_ query: String, id: UUID = UUID()) async -> CyberOperation {
        failure = nil
        let o = await services.operations.run(id: id, module: .osint, action: "Recherche OSINT", scope: query) { [self] _ in
            let provider = DNSClient.Provider(rawValue: try services.repository.settings().dnsProvider) ?? .cloudflare
            let report = try await OSINTInvestigator(http: services.http, provider: provider, tls: TLSInspector()).investigate(query)
            try services.repository.store(report)
            lastQuery = report.query
            if let leaf = report.tls?.chain.first, leaf.daysRemaining() < 14 {
                services.raise(SecurityEvent(module: .osint, severity: leaf.daysRemaining() < 0 ? .high : .medium, title: "Certificat \(leaf.daysRemaining() < 0 ? "expiré" : "bientôt expiré")",
                                             detail: "\(report.query) : \(leaf.notAfter.formatted(date: .long, time: .omitted))", key: "cert|\(leaf.sha256)"))
            }
            services.onDataChange?()
            return "\(report.records.count) enregistrement(s)" + (report.failures.isEmpty ? "" : ", \(report.failures.count) source(s) en échec")
        }
        if o.status == .failed { failure = o.result }
        return o
    }
}

struct OSINTView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \DomainRecord.updatedAt, order: .reverse) private var domains: [DomainRecord]
    @State private var query = ""
    @State private var opened: DomainRecord?

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("exemple.fr ou 9.9.9.9", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).font(.body.monospaced()).onSubmit(run)
                    Button("Rechercher", systemImage: "magnifyingglass", action: run).labelStyle(.iconOnly).disabled(query.isEmpty || app.services.operations.isRunning(.osint))
                }.cyberRow()
                RunningRow(module: .osint)
                if let f = app.osint.failure { Label(f, systemImage: "xmark.circle").font(.caption).foregroundStyle(CW.red).cyberRow() }
            } footer: { Text("Sources publiques uniquement. La recherche est transmise au résolveur DNS choisi, aux registres RDAP et au site consulté (certificat).") }
            let favorites = domains.filter(\.isFavorite)
            if !favorites.isEmpty { Section("Favoris") { rows(favorites) } }
            Section("Historique") {
                rows(domains.filter { !$0.isFavorite })
                if domains.isEmpty { Text("Aucune recherche").foregroundStyle(CW.secondary).cyberRow() }
            }
        }
        .navigationTitle("OSINT").cyberScreen()
        .navigationDestination(item: $opened) { OSINTReportView(domain: $0) }
    }
    private func rows(_ list: [DomainRecord]) -> some View {
        ForEach(list) { d in
            Button { opened = d } label: { LabeledContent(d.name) { Text(d.updatedAt, format: .relative(presentation: .named)).font(.caption) } }
                .cyberRow()
                .swipeActions {
                    Button("Supprimer", systemImage: "trash", role: .destructive) { app.services.attempt { app.services.repository.context.delete(d); try app.services.repository.save() } }
                    Button("Favori", systemImage: "star") { app.services.attempt { d.isFavorite.toggle(); try app.services.repository.save() } }.tint(CW.orange)
                }
        }
    }
    private func run() {
        let q = query
        Task { if await app.osint.lookup(q).status == .completed { opened = domains.first { $0.name == app.osint.lastQuery } } }
    }
}

struct OSINTReportView: View {
    @Environment(AppModel.self) private var app
    let domain: DomainRecord
    @State private var export: ExportFile?
    var body: some View {
        let report = domain.decodedReport
        List {
            ForEach(report?.sections() ?? [], id: \.title) { s in
                Section(s.title) { ForEach(Array(s.lines.enumerated()), id: \.offset) { Text($0.element).font(.callout).textSelection(.enabled).cyberRow() } }
            }
        }
        .overlay { if report == nil { ContentUnavailableView("Rapport illisible", systemImage: "doc.questionmark") } }
        .navigationTitle(domain.name).cyberScreen()
        .toolbar {
            Button("Favori", systemImage: domain.isFavorite ? "star.fill" : "star") { app.services.attempt { domain.isFavorite.toggle(); try app.services.repository.save() } }
            if let report {
                Menu("Exporter", systemImage: "square.and.arrow.up") {
                    Button("PDF") {
                        let body = "# Rapport OSINT — \(report.query)\n\n\(report.date.formatted(date: .long, time: .shortened))\n" + report.sections().map { "\n## \($0.title)\n\n" + $0.lines.joined(separator: "\n") + "\n" }.joined()
                        export = app.services.attempt { try ExportFile(name: "osint-\(report.query).pdf", data: PDFExport.render(body)) }
                    }
                    Button("JSON") { export = app.services.attempt { try ExportFile(name: "osint-\(report.query).json", data: report.json()) } }
                }
            }
        }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }
}
