import CaptureAnalyzer
import CyberCore
import CyberDesign
import Database
import LabScreens
import PentestManager
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class CaptureModel {
    private let services: AppServices
    private(set) var report: CaptureReport?
    private(set) var isAnalyzing = false
    /// Fichier analysé, tel quel, pour le coffre du labo. Nil s'il est trop gros pour y partir de l'iPhone.
    private(set) var source: (name: String, data: Data)?
    static let sourceLimit = 64 << 20
    var message: String?
    init(_ s: AppServices) { services = s }

    func analyze(_ url: URL) async {
        isAnalyzing = true
        defer { isAnalyzing = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let bytes = try await Task.detached(priority: .userInitiated) { try ImportedFile.read(url, limitMB: 200) }.value
            try await read(bytes, filename: url.lastPathComponent)
        } catch { fail(error) }
    }

    /// Analyse des octets déjà récupérés (par ex. tirés du Flipper par Bluetooth).
    func analyze(bytes: [UInt8], filename: String) async {
        isAnalyzing = true
        defer { isAnalyzing = false }
        do { try await read(bytes, filename: filename) } catch { fail(error) }
    }

    private func read(_ bytes: [UInt8], filename: String) async throws {
        report = try await Task.detached(priority: .userInitiated) { try CaptureAnalyzer.analyze(bytes, filename: filename) }.value
        source = bytes.count <= Self.sourceLimit ? (filename, Data(bytes)) : nil
    }
    private func fail(_ error: any Error) {
        message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        report = nil
        source = nil
    }

    func add(to project: PentestProjectRecord) throws -> Int {
        guard let r = report else { throw CyberError.notFound("analyse") }
        var added = 0
        for f in r.findings where f.severity > .info {
            let title = "\(f.title) — \(r.kind.rawValue)"
            guard !project.findings.contains(where: { $0.title == title }) else { continue }
            let rec = PentestFindingRecord(title: title, category: r.category.rawValue, severity: f.severity)
            rec.details = f.detail
            rec.recommendation = f.recommendation
            services.repository.context.insert(rec); rec.project = project; added += 1
        }
        project.updatedAt = Date(); try services.repository.save(); services.onDataChange?()
        return added
    }
}

struct CaptureView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \PentestProjectRecord.updatedAt, order: .reverse) private var projects: [PentestProjectRecord]
    @State private var picking = false
    @State private var export: ExportFile?

    var body: some View {
        let m = app.capture
        List {
            Section {
                Button("Choisir une capture", systemImage: "doc.badge.plus") { picking = true }.fontWeight(.semibold).disabled(m.isAnalyzing).cyberRow()
                if m.isAnalyzing { HStack { ProgressView(); Text("Analyse…").foregroundStyle(CW.secondary) }.cyberRow() }
            } header: { Text("Analyse de capture") } footer: {
                Text("Fichiers écrits par le Flipper / Marauder : .pcap, .pcapng (Wi-Fi), .sub (Sub-GHz), .nfc, .rfid. Analyse hors ligne, aucune émission. Récupérez-les via l'app Flipper, AirDrop ou la carte SD.")
            }
            if let r = m.report { results(r) }
        }
        .navigationTitle("Captures").cyberScreen()
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .item]) { res in if case .success(let u) = res { Task { await m.analyze(u) } } }
        .alert("Analyse impossible", isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) { Button("OK") {} } message: { Text(m.message ?? "") }
        .toolbar {
            if let r = m.report {
                Menu("Exporter", systemImage: "square.and.arrow.up") {
                    ForEach(projects.filter { !$0.isArchived }) { p in
                        Button("Ajouter à « \(p.name) »", systemImage: "checklist") {
                            if let n = app.services.attempt({ try m.add(to: p) }) { app.services.message = "\(n) constat(s) ajouté(s)." }
                        }
                    }
                    if app.lab.canKeep, let s = m.source {
                        Button("Garder la capture dans le labo", systemImage: "archivebox") {
                            Task { app.services.message = await app.lab.keep(s.data, named: s.name, note: "Capture analysée sur l’iPhone") }
                        }
                    }
                    Button("Fichier JSON", systemImage: "doc") { export = app.services.attempt { try ExportFile(name: "capture.json", data: try JSONEncoder.export.encode(r)) } }
                }
            }
        }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }

    @ViewBuilder private func results(_ r: CaptureReport) -> some View {
        Section(r.title) {
            ForEach(r.summary.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in LabeledContent(k, value: v).font(.caption).cyberRow() }
            if r.kind == .wifi {
                LabeledContent("Paquets", value: "\(r.packets)").font(.caption).cyberRow()
                if r.deauthFrames > 0 { LabeledContent("Trames deauth", value: "\(r.deauthFrames)").font(.caption).foregroundStyle(CW.orange).cyberRow() }
                if r.eapolFrames > 0 { LabeledContent("Trames EAPOL", value: "\(r.eapolFrames)").font(.caption).foregroundStyle(CW.orange).cyberRow() }
            }
        }
        if !r.findings.filter({ $0.severity > .info }).isEmpty {
            Section("Synthèse") { AssistantText(title: "Rédiger la synthèse", prompt: Self.prompt(r)).id(r.title).cyberRow() }
        }
        if r.kind == .wifi, !r.accessPoints.isEmpty {
            Section("Points d'accès (\(r.accessPoints.count))") {
                ForEach(r.accessPoints) { ap in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Text(ap.ssid.isEmpty ? "〈caché〉" : ap.ssid).font(.subheadline.bold()); Spacer(); securityBadge(ap.security) }
                        Text("\(ap.bssid)\(ap.channel.map { " · canal \($0)" } ?? "")\(ap.hasHandshake ? " · handshake" : "")").font(.caption2.monospaced()).foregroundStyle(CW.secondary)
                    }.cyberRow()
                }
            }
        }
        Section("Constats (\(r.findings.count))") {
            ForEach(r.findings) { f in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) { Text(f.detail).font(.caption); Text(f.recommendation).font(.caption).foregroundStyle(CW.secondary) }
                } label: { HStack { Text(f.title).font(.subheadline.bold()); Spacer(); SeverityBadge(f.severity) } }.cyberRow()
            }
        }
    }
    private func securityBadge(_ s: String) -> some View {
        let color = s == "Ouvert" || s == "WEP" ? CW.red : s == "WPA" || s.hasPrefix("WPA/") ? CW.orange : s == AccessPoint.undetermined ? CW.secondary : CW.green
        return Text(s).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(color.opacity(0.2)).foregroundStyle(color).clipShape(Capsule())
    }

    /// Prompt IA construit uniquement depuis nos constats. Un nom de réseau est choisi par un tiers : il n'est jamais donné au modèle.
    static func prompt(_ r: CaptureReport) -> String {
        let lines = r.findings.prefix(12).map { "- [\($0.severity.title)] \($0.check.hasPrefix("wifi-twin") ? "Même nom de réseau, protections différentes" : $0.check.hasPrefix("wifi-multi") ? "Même nom sur plusieurs points d'accès" : $0.title). \($0.recommendation)" }.joined(separator: "\n")
        return "Rédige en français une courte synthèse (2 paragraphes) pour un rapport de pentest, à partir de cette analyse de capture \(r.kind.rawValue). Explique le risque principal et les priorités.\n\(lines)"
    }
}
