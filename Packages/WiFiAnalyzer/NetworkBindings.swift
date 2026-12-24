import Foundation

public struct AccessPoint: Codable, Hashable, Sendable {
    public let ssid: String, bssid: String
    public init(ssid: String, bssid: String) { self.ssid = ssid; self.bssid = bssid.lowercased() }
}

/// Lie chaque périmètre aux points d'accès où l'utilisateur l'a déclaré.
/// L'adresse ne suffit pas : 192.168.1.0/24 désigne aussi bien sa maison que le café d'en face.
public struct NetworkBindings: Codable, Sendable, Equatable {
    private var points: [UUID: Set<AccessPoint>] = [:]
    public init() {}

    public mutating func bind(_ p: AccessPoint, to scope: UUID) { points[scope, default: []].insert(p) }
    public func isBound(_ scope: UUID) -> Bool { points[scope]?.isEmpty == false }

    /// Analyse automatique : point d'accès exact exigé, car un SSID se copie. Sans identité connue, jamais.
    public func automatic(_ p: AccessPoint?, among scopes: [UUID]) -> UUID? {
        p.flatMap { p in scopes.first { points[$0]?.contains(p) == true } }
    }
    /// Périmètre déclaré sous ce nom de réseau.
    public func declared(ssid: String, among scopes: [UUID]) -> UUID? {
        scopes.first { points[$0]?.contains { $0.ssid == ssid } == true }
    }
    /// Analyse demandée à la main : refusée si l'iPhone est visiblement sur un autre réseau que celui déclaré.
    public func allows(_ scope: UUID, ssid: String?) -> Bool {
        guard let ssid, let known = points[scope], !known.isEmpty else { return true }
        return known.contains { $0.ssid == ssid }
    }
}
