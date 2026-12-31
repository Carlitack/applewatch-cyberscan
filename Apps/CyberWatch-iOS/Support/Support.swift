import CyberCore
import CyberDesign
import LocalAuthentication
import Survey
import SwiftUI
import UIKit

struct BiometricGate {
    /// Face ID, ou le code de l'iPhone à défaut.
    func authenticate(reason: String) async throws {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { throw CyberError.permissionDenied("Définissez un code sur l'iPhone pour utiliser le verrouillage.") }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { throw CyberError.permissionDenied("Authentification refusée.") }
    }
}

/// Fichier temporaire à partager. Écrit avec protection complète, dans le dossier temporaire purgé par iOS.
struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
    init(url: URL) { self.url = url }
    /// Vidé au lancement : une copie partagée ne doit pas traîner.
    static var folder: URL {
        let u = URL.temporaryDirectory.appending(path: "Partages")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    init(name: String, data: Data) throws {
        let safe = String(name.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "-" })
        url = Self.folder.appending(path: safe)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let file: ExportFile
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [file.url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

extension FloorPlan {
    /// « 32,0 m² · 2 pièces », identique dans la liste des projets et sur la montre.
    var summary: String { "\(Units.squareMetres(area)) · \(rooms.count) pièce\(rooms.count > 1 ? "s" : "")" }
}

extension View {
    func cyberScreen() -> some View { scrollContentBackground(.hidden).background(CW.background) }
    func cyberRow() -> some View { listRowBackground(CW.surface).listRowSeparatorTint(CW.stroke) }
    /// Feuille pleine, au-dessus d'une vue 3D : le verre laisserait voir la maquette à travers les réglages.
    func cyberSheet() -> some View { scrollContentBackground(.hidden).presentationBackground(CW.background) }
}

/// Ligne de menu : symbole, titre et ce qu'on y trouve.
struct NavigationRow<Destination: View>: View {
    let title: String, detail: String, symbol: String
    @ViewBuilder let destination: () -> Destination
    var body: some View {
        NavigationLink(destination: destination) {
            Label {
                VStack(alignment: .leading) { Text(title).font(.headline); Text(detail).font(.caption).foregroundStyle(CW.secondary) }
            } icon: { Image(systemName: symbol).foregroundStyle(CW.tint) }
        }.cyberRow()
    }
}
