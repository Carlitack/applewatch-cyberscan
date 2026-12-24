import CyberCore
import Foundation

/// Point à vérifier après le balayage d'une pièce. Un indice, jamais une preuve : une annonce Bluetooth s'imite.
public struct SweepItem: Identifiable, Sendable, Equatable {
    public let id: UUID, title: String, reason: String, severity: Severity, rssi: Int

    private static let cameraWords: Set<String> = ["cam", "camera", "ipc", "ipcam", "dvr", "nvr", "spy"]

    public static func assess(_ devices: [TrackedPeripheral], known: Set<UUID> = []) -> [SweepItem] {
        devices.compactMap { d -> SweepItem? in
            guard d.nickname == nil, !known.contains(d.id) else { return nil }
            let rssi = Int(d.smoothedRSSI)
            func item(_ s: Severity, _ reason: String) -> SweepItem { .init(id: d.id, title: d.displayName, reason: reason, severity: s, rssi: rssi) }
            if d.category == .tracker { return item(.high, "Balise de localisation supposée. Si elle n'est pas à vous, cherchez-la.") }
            // Mots entiers : « Camille » n'est pas une caméra.
            let words = Set((d.name ?? "").lowercased().split { !$0.isLetter }.map(String.init))
            if !words.isDisjoint(with: cameraWords) { return item(.medium, "Son nom évoque une caméra.") }
            if d.category == .hackingTool { return item(.medium, "S'annonce comme un Flipper Zero.") }
            if !d.isIdentified, rssi >= -60 { return item(.medium, "Appareil sans identité, très proche.") }
            return nil
        }.sorted { ($0.severity, $0.rssi) > ($1.severity, $1.rssi) }
    }
}
