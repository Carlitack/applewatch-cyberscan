#if canImport(Network)
import CResolver
import CyberCore
import Foundation
import Network
import NetworkScanner
#if os(iOS)
import NetworkExtension
#endif

public enum ConnectionMonitor {
    /// Émet un relevé à chaque changement de chemin réseau.
    public static func snapshots() -> AsyncStream<ConnectionSnapshot> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                Task { continuation.yield(await snapshot(path)) }
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "cyberwatch.path"))
        }
    }

    public static func current() async -> ConnectionSnapshot? {
        for await s in snapshots() { return s }
        return nil
    }

    static func snapshot(_ path: NWPath) async -> ConnectionSnapshot {
        let kind: ConnectionSnapshot.Interface =
            path.status != .satisfied ? .none
            : path.usesInterfaceType(.wifi) ? .wifi
            : path.usesInterfaceType(.cellular) ? .cellular
            : path.usesInterfaceType(.wiredEthernet) ? .wired : .other
        var s = ConnectionSnapshot(date: Date(), interface: kind, dnsServers: dnsServers(), supportsIPv6: path.supportsIPv6,
                                   isExpensive: path.isExpensive, isConstrained: path.isConstrained)
        // « other » : un VPN actif (LocalDevVPN, par exemple) masque le type Wi-Fi.
        if kind == .wifi || kind == .other, let i = LocalInterface.wifi() { 
            s.ip = i.ip; s.network = i.network
            s.ipv6Prefixes = Set(LocalInterface.wifiIPv6().compactMap(IPv6Prefix.identifying)).sorted()
        }
        s.gateway = path.gateways.lazy.compactMap { endpoint -> String? in
            if case .hostPort(.ipv4(let a), _) = endpoint { return "\(a)".components(separatedBy: "%").first }
            return nil
        }.first
        #if os(iOS)
        // Exige la capacité « Access Wi-Fi Information » ET l'autorisation de localisation précise ; sinon nil.
        if kind == .wifi || (kind == .other && s.ip != nil), let n = await NEHotspotNetwork.fetchCurrent() {
            s.ssid = n.ssid
            s.bssid = n.bssid
            s.security = switch n.securityType {
            case .open: "Ouvert (non chiffré)"
            case .WEP: "WEP (obsolète)"
            case .personal: "WPA/WPA2/WPA3 Personnel"
            case .enterprise: "WPA/WPA2/WPA3 Entreprise"
            case .unknown: nil
            @unknown default: nil
            }
        }
        #endif
        return s
    }

    static func dnsServers() -> [String] {
        var buffer = [CChar](repeating: 0, count: 2048)
        guard cw_dns_servers(&buffer, buffer.count) > 0 else { return [] }
        let text = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return text.split(separator: "\n").map(String.init)
    }
}
#endif
