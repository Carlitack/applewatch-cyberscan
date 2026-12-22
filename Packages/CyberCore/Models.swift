import Foundation

public enum ModuleID: String, Codable, Sendable, CaseIterable, Identifiable {
    case network, wifi, bluetooth, osint, vulnerabilities, servers, pentest, securityCenter
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .network: "Réseau"
        case .wifi: "Wi-Fi"
        case .bluetooth: "Bluetooth"
        case .osint: "OSINT"
        case .vulnerabilities: "Vulnérabilités"
        case .servers: "Serveurs"
        case .pentest: "Pentest"
        case .securityCenter: "Centre de sécurité"
        }
    }

    public var symbol: String {
        switch self {
        case .network: "network"
        case .wifi: "wifi"
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .osint: "globe"
        case .vulnerabilities: "ladybug"
        case .servers: "server.rack"
        case .pentest: "checklist"
        case .securityCenter: "shield.lefthalf.filled"
        }
    }
}

public enum Severity: String, Codable, Sendable, CaseIterable, Comparable, Identifiable {
    case info, low, medium, high, critical
    public var id: String { rawValue }

    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }

    public var title: String {
        switch self {
        case .info: "Info"
        case .low: "Faible"
        case .medium: "Moyenne"
        case .high: "Élevée"
        case .critical: "Critique"
        }
    }

    /// Échelle qualitative CVSS v3.x / v4.0 (FIRST).
    public init(cvssScore score: Double) {
        switch score {
        case ..<0.1: self = .info
        case ..<4.0: self = .low
        case ..<7.0: self = .medium
        case ..<9.0: self = .high
        default: self = .critical
        }
    }
}

/// Niveau de preuve d'une information affichée. Toute identification non observée
/// directement doit être présentée comme telle dans l'interface.
public enum Confidence: String, Codable, Sendable {
    /// Constaté directement (réponse TCP, enregistrement DNS…).
    case observed
    /// Annoncé par l'appareil lui-même, non vérifiable.
    case declared
    /// Déduit par convention (ex. : port 443 → HTTPS).
    case inferred

    public var title: String {
        switch self {
        case .observed: "Observé"
        case .declared: "Déclaré par l'appareil"
        case .inferred: "Supposé"
        }
    }
}

public enum CyberError: Error, LocalizedError, Equatable, Sendable {
    case invalidInput(String)
    case outOfScope(String)
    case scopeExpired(String)
    case confirmationRequired(String)
    case http(status: Int, host: String)
    case responseTooLarge
    case malformedResponse(String)
    case notFound(String)
    case permissionDenied(String)
    case unavailable(String)
    case timeout(String)
    case illegalTransition(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let m): m
        case .outOfScope(let t): "« \(t) » n'appartient à aucun périmètre autorisé."
        case .scopeExpired(let t): "L'autorisation couvrant « \(t) » a expiré."
        case .confirmationRequired(let a): "Confirmation explicite requise : \(a)."
        case .http(let s, let h): s == 403 || s == 429
            ? "\(h) limite temporairement les requêtes (HTTP \(s)). Réessayez plus tard."
            : "\(h) a répondu HTTP \(s)."
        case .responseTooLarge: "Réponse trop volumineuse, ignorée."
        case .malformedResponse(let s): "Réponse inattendue de \(s)."
        case .notFound(let s): "Aucun résultat pour « \(s) »."
        case .permissionDenied(let s): s
        case .unavailable(let s): s
        case .timeout(let s): "Délai dépassé : \(s)."
        case .illegalTransition(let s): "Transition d'état interdite : \(s)."
        }
    }
}
