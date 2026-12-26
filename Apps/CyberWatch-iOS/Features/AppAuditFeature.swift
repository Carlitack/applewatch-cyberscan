import AppAudit
import CyberCore
import CyberDesign
import Database
import PentestManager
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class AppAuditModel {
    private let services: AppServices
    private(set) var report: AppReport?
    #if DEBUG
    func setReportForTesting(_ r: AppReport) { report = r }
    #endif
    private(set) var isAnalyzing = false
    var message: String?
    init(_ s: AppServices) { services = s }

    /// Analyse un .ipa choisi dans Fichiers. La lecture se fait hors du fil principal ; rien n'est exécuté.
    func analyze(_ url: URL) async {
        isAnalyzing = true
        defer { isAnalyzing = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            report = try await Task.detached(priority: .userInitiated) { try AppAnalyzer.analyze(ImportedFile.read(url, limitMB: 600)) }.value
        } catch { message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription; report = nil }
    }

    func add(to project: PentestProjectRecord) throws -> Int {
        guard let r = report else { throw CyberError.notFound("analyse") }
        let when = r.date.formatted(date: .numeric, time: .shortened)
        var added = 0
        for f in r.findings where f.severity > .info {
            let title = "\(f.title) — \(r.name)"
            guard !project.findings.contains(where: { $0.title == title }) else { continue }
            let rec = PentestFindingRecord(title: title, category: f.category.rawValue, severity: f.severity)
            rec.target = r.bundleID
            rec.details = "Analyse statique du \(when) (\(r.bundleID), \(r.version)).\n\n\(f.detail)\n\nRéférence : \(f.masvs)"
            rec.recommendation = f.recommendation
            services.repository.context.insert(rec)
            rec.project = project
            added += 1
        }
        project.updatedAt = Date()
        try services.repository.save()
        services.onDataChange?()
        return added
    }
}

struct AppAuditView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \PentestProjectRecord.updatedAt, order: .reverse) private var projects: [PentestProjectRecord]
    @State private var picking = false
    @State private var export: ExportFile?

    var body: some View {
        let m = app.appAudit
        List {
            Section {
                Button("Choisir un fichier .ipa", systemImage: "doc.badge.plus") { picking = true }.fontWeight(.semibold).disabled(m.isAnalyzing).cyberRow()
                if m.isAnalyzing { HStack { ProgressView(); Text("Analyse en cours…").foregroundStyle(CW.secondary) }.cyberRow() }
            } header: { Text("Analyse statique d'application") } footer: {
                Text("Analyse un .ipa : en-têtes Mach-O, Info.plist, droits, profil. Aucune exécution, aucune modification. Aligné sur OWASP MASVS / MASTG. Pour vos propres apps ou celles de votre laboratoire.")
            }
            if let r = m.report { results(r) }
        }
        .navigationTitle("Analyse d'app").cyberScreen()
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.ipaTypes) { result in
            if case .success(let url) = result { Task { await m.analyze(url) } }
        }
        .alert("Analyse impossible", isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) { Button("OK") {} } message: { Text(m.message ?? "") }
        .toolbar {
            if let r = m.report {
                Menu("Exporter", systemImage: "square.and.arrow.up") {
                    ForEach(projects.filter { !$0.isArchived }) { p in
                        Button("Ajouter à « \(p.name) »", systemImage: "checklist") {
                            if let n = app.services.attempt({ try m.add(to: p) }) { app.services.message = "\(n) constat(s) ajouté(s) à « \(p.name) »." }
                        }
                    }
                    Button("Fichier JSON", systemImage: "doc") { export = app.services.attempt { try ExportFile(name: "analyse-\(r.bundleID).json", data: try JSONEncoder.export.encode(r)) } }
                }
            }
        }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }

    static var ipaTypes: [UTType] { [UTType(filenameExtension: "ipa") ?? .data, .data] }

    @ViewBuilder private func results(_ r: AppReport) -> some View {
        Section("\(r.name)") {
            LabeledContent("Identifiant", value: r.bundleID).font(.caption).cyberRow()
            LabeledContent("Version", value: r.version).cyberRow()
            LabeledContent("iOS minimum", value: r.minimumOS).cyberRow()
            LabeledContent("Architectures", value: r.architectures.joined(separator: ", ")).cyberRow()
            if r.architectures.isEmpty { Text("Exécutable illisible : protections non vérifiées.").font(.caption).foregroundStyle(CW.orange).cyberRow() }
            else {
                protection("PIE (ASLR)", r.isPIE)
                protection("Protection de pile", r.hasStackProtection)
                protection("ARC", r.usesARC)
                protection("Signature présente", r.isCodeSigned)
                // Ni bon ni mauvais : seules les apps de l'App Store sont chiffrées.
                LabeledContent("Chiffré (FairPlay)", value: r.isEncrypted ? "Oui" : "Non").cyberRow()
            }
        }
        if !r.findings.isEmpty {
            Section("Synthèse") { AssistantText(title: "Rédiger la synthèse", prompt: Self.summaryPrompt(r)).id(r.date).cyberRow() }
        }
        Section("Constats (\(r.findings.count))") {
            if r.findings.isEmpty { Text("Aucun point faible parmi les contrôles effectués.").foregroundStyle(CW.secondary).cyberRow() }
            ForEach(r.findings) { f in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(f.detail).font(.caption)
                        Text(f.recommendation).font(.caption).foregroundStyle(CW.secondary)
                        Text(f.masvs).font(.caption2.monospaced()).foregroundStyle(CW.green)
                    }
                } label: {
                    HStack { Text(f.title).font(.subheadline.bold()); Spacer(); SeverityBadge(f.severity) }
                }.cyberRow()
            }
        }
        if !r.permissions.isEmpty {
            Section("Permissions déclarées") {
                ForEach(r.permissions.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in
                    VStack(alignment: .leading) { Text(k).font(.caption.bold()); Text(v.isEmpty ? "Aucune justification" : v).font(.caption2).foregroundStyle(v.isEmpty ? CW.orange : CW.secondary) }.cyberRow()
                }
            }
        }
        if !r.linkedDylibs.isEmpty {
            Section("Bibliothèques liées (\(r.linkedDylibs.count))") {
                ForEach(r.linkedDylibs, id: \.self) { Text($0).font(.caption2.monospaced()).cyberRow() }
            }
        }
    }
    private func protection(_ title: String, _ on: Bool) -> some View {
        LabeledContent(title) { Label(on ? "Oui" : "Non", systemImage: on ? "checkmark" : "xmark").foregroundStyle(on ? CW.green : CW.orange).labelStyle(.titleAndIcon) }.cyberRow()
    }

    /// Uniquement nos propres constats. Aucune chaîne tirée du binaire analysé n'est donnée au modèle.
    static func summaryPrompt(_ r: AppReport) -> String {
        let lines = r.findings.prefix(15).map { "- [\($0.severity.title)] \($0.title) (\($0.masvs)). \($0.recommendation)" }.joined(separator: "\n")
        return "Rédige, en français, une synthèse d'analyse statique en trois courts paragraphes : posture générale, risques principaux, priorités de correction. Application : \(r.name), \(r.version). Protections : PIE \(r.isPIE ? "oui" : "non"), pile \(r.hasStackProtection ? "oui" : "non"), ARC \(r.usesARC ? "oui" : "non").\n\(r.findings.count) constat(s) :\n\(lines)"
    }
}
