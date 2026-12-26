import CyberCore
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

public enum NetworkPresence: Sendable, Equatable {
    /// Réseau reconnu : c'est bien celui que l'utilisateur a déclaré.
    case confirmed(UUID)
    /// Réseau identifiable, mais jamais rattaché à ce périmètre : une confirmation suffit.
    case undeclared(UUID)
    /// Ni nom de Wi-Fi ni IPv6, ou VPN : rien à comparer. Acceptable seulement si quelqu'un décide devant l'iPhone.
    case unverifiable
    /// Visiblement un autre réseau.
    case elsewhere
    /// Ni Wi-Fi, ni câble, ni VPN : l'adresse désignerait une machine de l'opérateur mobile.
    case offline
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
    /// L'iPhone est-il sur le réseau déclaré pour cette cible locale ?
    public func presence(of target: IPv4Network?, scopes: [UUID], on here: ConnectionSnapshot) -> NetworkPresence {
        guard here.interface != .none, here.interface != .cellular else { return .offline }
        let n = here.identity
        if let id = declared(n, among: scopes) { return .confirmed(id) }
        let comparable = scopes.filter { allows($0, on: n) }
        guard let first = comparable.first else { return .elsewhere }
        // Un VPN peut mener à la cible sans passer par ce Wi-Fi : son identité ne prouverait rien.
        guard !n.isEmpty, here.interface == .wifi, let subnet = here.network, target.map({ subnet.contains($0) || $0.contains(subnet) }) ?? true else { return .unverifiable }
        return .undeclared(first)
    }

    /// Faux si l'iPhone est visiblement sur un autre réseau que celui déclaré pour ce périmètre.
    public func allows(_ scope: UUID, on n: NetworkIdentity) -> Bool {
        if sharesPrefix(scope, n) || sharesName(scope, n) { return true }
        let comparable = n.point != nil && points[scope]?.isEmpty == false || !n.prefixes.isEmpty && prefixes?[scope]?.isEmpty == false
        return !comparable
    }
}
