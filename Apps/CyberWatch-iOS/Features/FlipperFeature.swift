import BluetoothAnalyzer
import CyberCore
import CyberDesign
import SwiftUI

@Observable
final class FlipperModel {
    private let services: AppServices
    private(set) var report: FlipperReport?
    private(set) var isReading = false
    var message: String?
    init(_ s: AppServices) { services = s }

    func read(_ id: UUID, name: String) async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        let o = await services.operations.run(module: .bluetooth, action: "Lecture Flipper Zero", scope: name) { _ in
            let r = try await FlipperLink.read(id)
            self.report = r
            FlipperStatus(name: r.name ?? name, firmware: r.firmware, custom: r.customFirmware, battery: r.power.first { $0.0 == "charge_level" }?.1, date: Date()).save()
            return r.reachedRPC ? "\(r.info.count + r.power.count) information(s) via RPC" : "Informations GATT lues"
        }
        if o.status == .failed { message = o.result }
    }

    func listFiles(_ id: UUID, path: String) async throws -> [FlipperRPC.FileEntry] {
        var out: [FlipperRPC.FileEntry] = []
        let o = await services.operations.run(module: .bluetooth, action: "Fichiers Flipper", scope: path) { _ in
            let f = try await FlipperLink.list(id, path: path)
            out = f.sorted { a, b in a.isDir != b.isDir ? a.isDir : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending }
            return "\(f.count) élément(s)"
        }
        guard o.status == .completed else { throw CyberError.unavailable(o.result ?? "Lecture interrompue.") }
        return out
    }
    func download(_ id: UUID, path: String, size: Int) async throws -> [UInt8] {
        var bytes: [UInt8] = []
        let o = await services.operations.run(module: .bluetooth, action: "Téléchargement Flipper", scope: path) { progress in
            let d = try await FlipperLink.download(id, path: path, size: size) { v in Task { @MainActor in progress(v) } }
            bytes = d
            return "\(d.count) octet(s)"
        }
        guard o.status == .completed else { throw CyberError.unavailable(o.result ?? "Téléchargement interrompu.") }
        return bytes
    }
}

struct FlipperView: View {
    @Environment(AppModel.self) private var app
    /// Si fourni, on interroge directement cet appareil ; sinon on propose ceux repérés par le radar.
    var directID: UUID?
    var directName: String = "Flipper Zero"
    @State private var export: ExportFile?

    private var candidates: [TrackedPeripheral] {
        app.bluetooth.visible.values.filter { FlipperID.isFlipper(name: $0.name, services: $0.services) }.sorted { $0.smoothedRSSI > $1.smoothedRSSI }
    }

    var body: some View {
        let m = app.flipper
        List {
            if let r = m.report { report(r) } else {
                Section {
                    if m.isReading { HStack { ProgressView(); Text("Connexion au Flipper…").foregroundStyle(CW.secondary) }.cyberRow() }
                    else if let id = directID {
                        Button("Interroger \(directName)", systemImage: "bolt.horizontal.circle") { Task { await m.read(id, name: directName) } }.fontWeight(.semibold).cyberRow()
                    } else if candidates.isEmpty {
                        Text("Aucun Flipper repéré. Sur le Flipper : réglages → Bluetooth → activez-le, et laissez l'écran d'appairage ouvert. Le radar doit être en écoute.").font(.callout).foregroundStyle(CW.secondary).cyberRow()
                    } else {
                        ForEach(candidates) { p in
                            Button { Task { await m.read(p.id, name: p.displayName) } } label: {
                                HStack { Label(p.displayName, systemImage: "bolt.horizontal.circle"); Spacer(); Text("\(Int(p.smoothedRSSI)) dBm").font(.caption.monospaced()).foregroundStyle(CW.secondary) }
                            }.cyberRow()
                        }
                    }
                } header: { Text("Mon Flipper Zero") } footer: {
                    Text("Connexion Bluetooth à votre appareil. iOS peut demander un appairage : saisissez le code à 6 chiffres affiché sur le Flipper. Lecture seule — rien n'est modifié sur l'appareil.")
                }
            }
        }
        .navigationTitle("Flipper Zero").cyberScreen()
        .alert("Lecture impossible", isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) { Button("OK") {} } message: { Text(m.message ?? "") }
        .toolbar {
            if let fid = directID ?? candidates.first?.id {
                NavigationLink { FlipperFilesView(id: fid) } label: { Label("Fichiers SD", systemImage: "folder") }
            }
            if let r = m.report { Button("Partager", systemImage: "square.and.arrow.up") { export = app.services.attempt { try ExportFile(name: "flipper.json", data: try JSONEncoder.export.encode(FlipperExport(r))) } } }
        }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }

    @ViewBuilder private func report(_ r: FlipperReport) -> some View {
        Section("Appareil") {
            LabeledContent("Nom", value: r.name ?? "Flipper").cyberRow()
            if let cfw = r.customFirmware {
                LabeledContent("Micrologiciel") { Label(cfw, systemImage: "checkmark.seal.fill").foregroundStyle(CW.green) }.cyberRow()
            }
            if let fw = r.firmware { LabeledContent("Version", value: fw).cyberRow() }
            if let hw = r.hardwareModel { LabeledContent("Modèle", value: hw).cyberRow() }
            LabeledContent("Lien", value: r.reachedRPC ? "RPC (complet)" : "GATT standard").font(.caption).cyberRow()
        }
        if let total = r.storageTotal, let free = r.storageFree, total > 0, free <= total {
            Section("Carte SD") {
                LabeledContent("Espace libre", value: "\(bytes(free)) / \(bytes(total))").cyberRow()
                ProgressView(value: Double(total - free), total: Double(total)).tint(CW.green).cyberRow()
            }
        }
        if !r.power.isEmpty { kvSection("Énergie", r.power) }
        if !r.info.isEmpty { kvSection("Informations (\(r.info.count))", r.info) }
        Section { Button("Relire", systemImage: "arrow.clockwise") { app.flipper.message = nil; Task { if let id = directID ?? candidates.first?.id { await app.flipper.read(id, name: directName) } } }.cyberRow() }
    }
    private func kvSection(_ title: String, _ pairs: [(String, String)]) -> some View {
        Section(title) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, kv in
                LabeledContent(kv.0.replacingOccurrences(of: "_", with: " ").capitalized, value: kv.1).font(.caption).cyberRow()
            }
        }
    }
    private func bytes(_ v: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: v), countStyle: .file) }
}

/// Forme exportable (JSON) : les tuples ne s'encodent pas directement.
private struct FlipperExport: Encodable {
    let name: String?, firmware: String?, customFirmware: String?, hardwareModel: String?
    let reachedRPC: Bool, storageTotal: UInt64?, storageFree: UInt64?
    let info: [String: String], power: [String: String]
    init(_ r: FlipperReport) {
        name = r.name; firmware = r.firmware; customFirmware = r.customFirmware; hardwareModel = r.hardwareModel
        reachedRPC = r.reachedRPC; storageTotal = r.storageTotal; storageFree = r.storageFree
        info = Dictionary(r.info, uniquingKeysWith: { a, _ in a }); power = Dictionary(r.power, uniquingKeysWith: { a, _ in a })
    }
}
