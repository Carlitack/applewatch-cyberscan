import Atlas
import CyberDesign
import Survey
import SwiftUI
import UniformTypeIdentifiers

/// Sauvegarde de toute la bibliothèque dans un fichier que l'on range où l'on veut.
extension AppModel {
    private static let atlasName = "carte.json"

    func backup(to url: URL) async throws {
        let archive = survey.archive, others = map.atlas == Atlas() ? [:] : [Self.atlasName: try JSONEncoder().encode(map.atlas)]
        try await Task.detached(priority: .userInitiated) { try archive.backup(to: url, others: others) }.value
    }
    /// Ajoute ce qui manque et dit ce qui a été retrouvé.
    func restore(from url: URL) async throws -> String {
        let archive = survey.archive, r = try await Task.detached(priority: .userInitiated) { try archive.restore(from: url) }.value
        survey.reload()
        let atlas = try r.others[Self.atlasName].map { try JSONDecoder().decode(Atlas.self, from: $0) }, points = atlas.map { map.merge($0) } ?? 0
        let found = [(r.plans, "plan", "plans"), (r.captures, "scan 3D", "scans 3D"), (r.measures, "mesure", "mesures"), (points, "point ou trajet", "points ou trajets")].filter { $0.0 > 0 }.map { "\($0.0) \($0.0 > 1 ? $0.2 : $0.1)" }
        return found.isEmpty ? "Rien à ajouter : tout est déjà sur cet iPhone." : "Retrouvé : " + found.joined(separator: ", ") + "."
    }
}

struct BackupSection: View {
    @Environment(AppModel.self) private var app
    @AppStorage("lastBackup") private var last = 0.0
    @State private var file: ExportFile?
    @State private var isBusy = false
    @State private var isChoosing = false

    var body: some View {
        Section {
            Button(action: save) { HStack { Label("Sauvegarder toute la bibliothèque", systemImage: "externaldrive.badge.plus"); if isBusy { Spacer(); ProgressView() } } }.cyberRow()
            Button("Restaurer une sauvegarde", systemImage: "externaldrive.badge.timemachine") { isChoosing = true }.cyberRow()
        } header: { Text("Sauvegarde") } footer: {
            Text((last > 0 ? "Dernière : \(Date(timeIntervalSince1970: last).formatted(date: .abbreviated, time: .shortened)). " : "Jamais sauvegardé. ") + "Plans, scans 3D, mesures, points et trajets dans un seul fichier, à ranger dans Fichiers, iCloud ou sur un ordinateur. Il n'est pas chiffré : gardez-le en lieu sûr.")
        }
        .disabled(isBusy)
        .sheet(item: $file) { ShareSheet(file: $0) }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.zip]) { r in
            switch r { case .success(let u): restore(u); case .failure(let e): app.services.message = e.localizedDescription }
        }
    }
    private func save() {
        isBusy = true
        Task {
            defer { isBusy = false }
            let url = URL.temporaryDirectory.appending(path: "CYBER-WATCH-\(Date().formatted(.iso8601.year().month().day())).zip")
            do { try await app.backup(to: url); file = ExportFile(url: url); last = Date().timeIntervalSince1970 } catch { app.services.message = error.localizedDescription }
        }
    }
    private func restore(_ url: URL) {
        isBusy = true
        Task {
            defer { isBusy = false }
            // Un fichier choisi hors de l'app n'est lisible qu'entre ces deux appels.
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            do { app.services.message = try await app.restore(from: url) } catch { app.services.message = error.localizedDescription }
        }
    }
}
