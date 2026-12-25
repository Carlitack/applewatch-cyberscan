import Foundation

public struct AccessPoint: Codable, Hashable, Sendable {
    public let ssid: String, bssid: String
    public init(ssid: String, bssid: String) { self.ssid = ssid; self.bssid = bssid.lowercased() }
}

/// Préfixe IPv6 /64 : attribué par l'opérateur à une ligne, ou tiré au hasard par la box (ULA).
/// Lisible sans autorisation, contrairement au nom et à la borne du Wi-Fi.
public enum IPv6Prefix {
    /// nil si l'adresse ne distingue pas un réseau : lien-local, tunnels, documentation, ULA sans partie aléatoire.
    public static func identifying(_ address: [UInt8]) -> String? {
        guard address.count == 16 else { return nil }
        let b = address
        if b[0] & 0xFE == 0xFC {
            guard b[1...5].contains(where: { $0 != 0 }) else { return nil }
        } else {
            guard b[0] & 0xE0 == 0x20 else { return nil }
            let head = UInt16(b[0]) << 8 | UInt16(b[1]), next = UInt16(b[2]) << 8 | UInt16(b[3])
            // Teredo, documentation, 6to4.
            if head == 0x2002 || head == 0x2001 && (next == 0 || next == 0x0DB8) { return nil }
        }
        return stride(from: 0, to: 8, by: 2).map { String(UInt16(b[$0]) << 8 | UInt16(b[$0 + 1]), radix: 16) }.joined(separator: ":") + "::/64"
    }
}

/// Ce qui distingue le réseau connecté d'un autre de même adresse.
public struct NetworkIdentity: Hashable, Sendable {
    public var point: AccessPoint?
    public var prefixes: Set<String>
    public init(point: AccessPoint? = nil, prefixes: Set<String> = []) { self.point = point; self.prefixes = prefixes }
    public var isEmpty: Bool { point == nil && prefixes.isEmpty }
}

/// Lie chaque périmètre aux réseaux où l'utilisateur l'a déclaré.
/// L'adresse ne suffit pas : 192.168.1.0/24 désigne aussi bien sa maison que le café d'en face.
public struct NetworkBindings: Codable, Sendable, Equatable {
    private var points: [UUID: Set<AccessPoint>] = [:]
    /// Optionnel : absent des réglages enregistrés par les versions précédentes.
    private var prefixes: [UUID: Set<String>]?
    public init() {}

    public mutating func bind(_ n: NetworkIdentity, to scope: UUID) {
        if let p = n.point { points[scope, default: []].insert(p) }
        if !n.prefixes.isEmpty {
            var all = prefixes ?? [:]
            all[scope, default: []].formUnion(n.prefixes)
            prefixes = all
        }
    }
    private func sharesPrefix(_ scope: UUID, _ n: NetworkIdentity) -> Bool { prefixes?[scope]?.isDisjoint(with: n.prefixes) == false }
    private func sharesName(_ scope: UUID, _ n: NetworkIdentity) -> Bool {
        guard let ssid = n.point?.ssid else { return false }
        return points[scope]?.contains { $0.ssid == ssid } == true
    }

    /// Analyse automatique : borne exacte ou préfixe IPv6 déclaré. Un SSID seul se copie. Sans identité connue, jamais.
    public func automatic(_ n: NetworkIdentity, among scopes: [UUID]) -> UUID? {
        scopes.first { id in n.point.map { points[id]?.contains($0) == true } == true || sharesPrefix(id, n) }
    }
    /// Périmètre déclaré pour ce réseau, borne supplémentaire comprise.
    public func declared(_ n: NetworkIdentity, among scopes: [UUID]) -> UUID? {
        automatic(n, among: scopes) ?? scopes.first { sharesName($0, n) }
    }
    /// Analyse demandée à la main : refusée si l'iPhone est visiblement sur un autre réseau que celui déclaré.
    public func allows(_ scope: UUID, on n: NetworkIdentity) -> Bool {
        if sharesPrefix(scope, n) || sharesName(scope, n) { return true }
        let comparable = n.point != nil && points[scope]?.isEmpty == false || !n.prefixes.isEmpty && prefixes?[scope]?.isEmpty == false
        return !comparable
    }
}
