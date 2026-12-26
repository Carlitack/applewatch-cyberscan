import CyberCore
import Foundation
import PentestManager

public enum CaptureKind: String, Codable, Sendable {
    case wifi = "Wi-Fi (.pcap)", subghz = "Sub-GHz (.sub)", nfc = "NFC (.nfc)", rfid = "RFID (.rfid)", unknown = "Inconnu"
}

public struct CaptureFinding: Codable, Sendable, Identifiable, Equatable {
    public var id: String { check }
    public let check: String
    public let title: String
    public let severity: Severity
    public let detail: String
    public let recommendation: String
    public init(_ check: String, _ title: String, _ severity: Severity, _ detail: String, _ recommendation: String) {
        self.check = check; self.title = title; self.severity = severity; self.detail = detail; self.recommendation = recommendation
    }
}

/// Un point d'accès Wi-Fi reconstruit depuis une capture.
public struct AccessPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String { bssid }
    public var bssid: String
    public var ssid: String          // vide = caché
    public var channel: Int?
    public var security: String      // Ouvert, WEP, WPA, WPA2, WPA2/WPA3, WPA3, OWE… ou `undetermined`
    /// Accepte l'ancien chiffrement TKIP, même s'il propose mieux.
    public var acceptsTKIP: Bool?
    /// Aucune balise complète reçue : rien ne permet de conclure.
    public static let undetermined = "Indéterminée"
    public var beacons = 0
    public var hasHandshake = false  // EAPOL vu pour ce BSSID
}

public struct CaptureReport: Codable, Sendable, Equatable {
    public var kind: CaptureKind
    public var summary: [String: String] = [:]     // champs lus (fréquence, protocole, type de carte…)
    public var accessPoints: [AccessPoint] = []
    public var deauthFrames = 0
    public var eapolFrames = 0
    /// Échanges de clés exploitables hors ligne, un par couple client-borne.
    public var handshakes: Int?
    public var packets = 0
    public var findings: [CaptureFinding] = []
    public var category: PentestCategory {
        switch kind { case .wifi: .networkExposure; case .unknown: .reconnaissance; default: .accessControl }
    }
    public init(kind: CaptureKind) { self.kind = kind }

    public var title: String {
        switch kind {
        case .wifi: "Capture Wi-Fi — \(accessPoints.count) point(s) d'accès"
        case .subghz: "Signal Sub-GHz — \(summary["Protocole"] ?? "inconnu")"
        case .nfc: "Carte NFC — \(summary["Type"] ?? "inconnue")"
        case .rfid: "Badge RFID — \(summary["Type"] ?? "inconnu")"
        case .unknown: "Capture non reconnue"
        }
    }
}
