import Foundation

/// Attention à porter à quelque chose, de rien à urgent.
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
}

public enum CyberError: Error, LocalizedError, Equatable, Sendable {
    case invalidInput(String)
    case http(status: Int, host: String)
    case responseTooLarge
    case malformedResponse(String)
    case notFound(String)
    case permissionDenied(String)
    case unavailable(String)
    case timeout(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let m): m
        case .http(let s, let h): s == 403 || s == 429
            ? "\(h) limite temporairement les requêtes (HTTP \(s)). Réessayez plus tard."
            : "\(h) a répondu HTTP \(s)."
        case .responseTooLarge: "Réponse trop volumineuse, ignorée."
        case .malformedResponse(let s): "Réponse inattendue de \(s)."
        case .notFound(let s): "Aucun résultat pour « \(s) »."
        case .permissionDenied(let s): s
        case .unavailable(let s): s
        case .timeout(let s): "Délai dépassé : \(s)."
        }
    }
}
