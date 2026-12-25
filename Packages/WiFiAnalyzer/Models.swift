import CyberCore
import Foundation

/// État de connexion tel qu'iOS accepte de le communiquer. nil = information non accessible.
public struct ConnectionSnapshot: Codable, Sendable, Equatable {
    public enum Interface: String, Codable, Sendable {
        case wifi, cellular, wired, other, none
        public var title: String {
            switch self { case .wifi: "Wi-Fi"; case .cellular: "Cellulaire"; case .wired: "Filaire"; case .other: "Autre"; case .none: "Hors ligne" }
        }
    }
    public var date: Date
    public var interface: Interface
    public var ssid: String?
    public var bssid: String?
    public var security: String?
    public var ip: IPv4?
    public var network: IPv4Network?
    public var gateway: String?
    /// Préfixes IPv6 qui identifient le réseau Wi-Fi, triés.
    public var ipv6Prefixes: [String] = []
    public var dnsServers: [String]
    public var supportsIPv6: Bool
    public var isExpensive: Bool
    public var isConstrained: Bool

    public init(date: Date, interface: Interface, ssid: String? = nil, bssid: String? = nil, security: String? = nil, ip: IPv4? = nil,
                network: IPv4Network? = nil, gateway: String? = nil, dnsServers: [String] = [], supportsIPv6: Bool = false,
                isExpensive: Bool = false, isConstrained: Bool = false) {
        self.date = date; self.interface = interface; self.ssid = ssid; self.bssid = bssid; self.security = security
        self.ip = ip; self.network = network; self.gateway = gateway; self.dnsServers = dnsServers
        self.supportsIPv6 = supportsIPv6; self.isExpensive = isExpensive; self.isConstrained = isConstrained
    }

    public var identity: NetworkIdentity { NetworkIdentity(point: accessPoint, prefixes: Set(ipv6Prefixes)) }
    public var accessPoint: AccessPoint? { ssid.flatMap { s in bssid.map { AccessPoint(ssid: s, bssid: $0) } } }

    /// Changements lisibles entre deux relevés.
    public func changes(since old: ConnectionSnapshot) -> [String] {
        func diff(_ label: String, _ a: String?, _ b: String?) -> String? {
            a == b ? nil : "\(label) : \(a ?? "—") → \(b ?? "—")"
        }
        return [
            diff("Interface", old.interface.title, interface.title),
            diff("SSID", old.ssid, ssid),
            diff("Point d'accès (BSSID)", old.bssid, bssid),
            diff("Sécurité", old.security, security),
            diff("Adresse IP", old.ip?.description, ip?.description),
            diff("Passerelle", old.gateway, gateway),
            diff("DNS", old.dnsServers.sorted().joined(separator: ", "), dnsServers.sorted().joined(separator: ", ")),
        ].compactMap { $0 }
    }
}

public struct LatencyStats: Codable, Sendable, Equatable {
    public let sent: Int
    public let received: Int
    public let minMS: Double
    public let averageMS: Double
    public let maxMS: Double
    /// Moyenne des écarts absolus entre mesures successives.
    public let jitterMS: Double
    public var lossPercent: Double { sent == 0 ? 0 : Double(sent - received) / Double(sent) * 100 }

    /// `samples` : une valeur par essai, nil si l'essai est resté sans réponse. nil si rien n'a répondu.
    public init?(samples: [Double?]) {
        let ok = samples.compactMap { $0 }
        guard let lo = ok.min(), let hi = ok.max() else { return nil }
        sent = samples.count
        received = ok.count
        minMS = lo; maxMS = hi
        averageMS = ok.reduce(0, +) / Double(ok.count)
        jitterMS = ok.count < 2 ? 0 : zip(ok, ok.dropFirst()).map { abs($0 - $1) }.reduce(0, +) / Double(ok.count - 1)
    }
}
