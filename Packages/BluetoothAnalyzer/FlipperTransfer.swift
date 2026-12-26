import CyberCore
import Foundation

/// Réception d'un dossier ou d'un fichier du Flipper, message par message. Séparée du Bluetooth pour être testable.
/// Un transfert interrompu est une erreur : un fichier tronqué ne doit jamais passer pour un fichier complet.
struct FlipperTransfer {
    enum Kind: Equatable { case list, read(expected: Int?) }
    enum Step: Equatable { case more, done, failed(String) }
    /// Au-delà, le Bluetooth mettrait des heures et le fichier occuperait la mémoire de l'app.
    static let maximumBytes = 20 << 20

    let kind: Kind
    private(set) var entries: [FlipperRPC.FileEntry] = []
    private(set) var bytes: [UInt8] = []
    init(_ kind: Kind) { self.kind = kind }

    /// Part reçue, si la taille est connue.
    var progress: Double? {
        guard case .read(let size?) = kind, size > 0 else { return nil }
        return min(Double(bytes.count) / Double(size), 1)
    }

    /// Refus avant tout échange.
    static func refusal(expected size: Int?) -> String? {
        guard let size, size > maximumBytes else { return nil }
        return "Fichier trop volumineux pour le Bluetooth (\(size >> 20) Mo, maximum \(maximumBytes >> 20) Mo). Utilisez le câble USB."
    }

    mutating func receive(_ m: FlipperRPC.Message) -> Step {
        guard m.isOK else { return .failed(Self.describe(m.status)) }
        switch kind {
        case .list:
            if m.contentField == FlipperRPC.Content.storageListResponse.rawValue { entries += FlipperRPC.files(m.contentBytes) }
            guard entries.count <= 10_000 else { return .failed("Dossier trop volumineux.") }
        case .read:
            if m.contentField == FlipperRPC.Content.storageReadResponse.rawValue { bytes += FlipperRPC.readChunk(m.contentBytes) }
            guard bytes.count <= Self.maximumBytes else { return .failed("Fichier trop volumineux pour le Bluetooth.") }
        }
        if m.hasNext { return .more }
        if case .read(let size?) = kind, bytes.count < size { return .failed(interruption("Fichier incomplet")) }
        return .done
    }

    /// Message d'échec qui dit ce qui a été reçu, sans le livrer.
    func interruption(_ why: String) -> String {
        switch kind {
        case .list: "\(why) : la liste du dossier n'est pas complète."
        case .read(let size): "\(why) : \(bytes.count) octet(s) reçu(s)\(size.map { " sur \($0)" } ?? ""). Rapprochez l'iPhone et réessayez."
        }
    }

    /// PB.CommandStatus, limité aux cas utiles en lecture.
    static func describe(_ status: Int) -> String {
        switch status {
        case 4: "Le Flipper est occupé : fermez l'application ouverte dessus."
        case 5: "Carte SD absente ou non prête."
        case 7: "Fichier ou dossier introuvable sur le Flipper."
        case 9: "Accès refusé par le Flipper."
        default: "Le Flipper a répondu par l'erreur \(status)."
        }
    }
}
