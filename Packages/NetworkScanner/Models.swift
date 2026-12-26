import CyberCore
import Foundation

public enum ProbeOutcome: Sendable, Equatable {
    case open(latencyMS: Double)
    /// RST reçu : le port est fermé mais l'hôte répond.
    case refused(latencyMS: Double)
    case noResponse
    case permissionDenied
    case cancelled

    public var latencyMS: Double? {
        switch self { case .open(let l), .refused(let l): l; default: nil }
    }
}

public protocol PortProbing: Sendable {
    func probe(host: String, port: UInt16, timeout: Duration) async -> ProbeOutcome
}
public protocol NameResolving: Sendable {
    func reverseName(of ip: IPv4) async -> String?
}
public protocol ServiceBrowsing: Sendable {
    func browse(for duration: Duration) async throws -> [AnnouncedService]
}

/// Service annoncé par Bonjour/mDNS. Son contenu est déclaratif.
public struct AnnouncedService: Hashable, Codable, Sendable {
    public var name: String
    public var type: String
    public var ip: IPv4?
    public var port: UInt16?
    public var txt: [String: String]
    public init(name: String, type: String, ip: IPv4?, port: UInt16? = nil, txt: [String: String] = [:]) {
        self.name = name; self.type = type; self.ip = ip; self.port = port; self.txt = txt
    }
    var declaredModel: String? { txt["md"] ?? txt["model"] ?? txt["ty"] ?? txt["am"] }
    var declaredVendor: String? { txt["usb_MFG"] ?? txt["manufacturer"] }
}

public struct OpenPort: Hashable, Codable, Sendable, Identifiable {
    public var id: UInt16 { port }
    public let port: UInt16
    public let latencyMS: Double
    public init(port: UInt16, latencyMS: Double) { self.port = port; self.latencyMS = latencyMS }
    /// Service habituel pour ce port : hypothèse, pas une identification.
    public var usualService: String? { WellKnownPorts.names[port] }
}

public struct HostObservation: Hashable, Codable, Sendable, Identifiable {
    public var id: IPv4 { ip }
    public let ip: IPv4
    public var hostname: String?
    public var openPorts: [OpenPort] = []
    public var services: [AnnouncedService] = []
    public var latencyMS: Double?
    public var lastSeen: Date
    /// Dernier test des ports d'administration en clair (`WellKnownPorts.cleartext`). nil : jamais testés, donc rien à en conclure.
    public var cleartextCheckedAt: Date?

    public init(ip: IPv4, hostname: String? = nil, openPorts: [OpenPort] = [], services: [AnnouncedService] = [],
                latencyMS: Double? = nil, lastSeen: Date) {
        self.ip = ip; self.hostname = hostname; self.openPorts = openPorts
        self.services = services; self.latencyMS = latencyMS; self.lastSeen = lastSeen
    }
    public var declaredModel: String? { services.lazy.compactMap(\.declaredModel).first }
    public var declaredVendor: String? { services.lazy.compactMap(\.declaredVendor).first }
    public var displayName: String { hostname ?? services.first?.name ?? ip.description }

    /// Complète l'observation par ce que cette analyse n'a pas testé : une découverte rapide n'efface pas
    /// un Telnet trouvé auparavant par une analyse étendue.
    public func completed(by previous: HostObservation?, tested: Set<UInt16>) -> HostObservation {
        // Adresse reprise par une autre machine : ses anciens ports ne la concernent pas.
        let sameHost = hostname == nil || previous?.hostname == nil || hostname == previous?.hostname
        let previous = sameHost ? previous : nil
        var h = self
        h.openPorts = (openPorts + (previous?.openPorts ?? []).filter { !tested.contains($0.port) }).sorted { $0.port < $1.port }
        h.cleartextCheckedAt = tested.isSuperset(of: WellKnownPorts.cleartext) ? lastSeen : previous?.cleartextCheckedAt
        return h
    }
}

public struct ScanReport: Codable, Sendable, Identifiable {
    public let id: UUID
    public let network: IPv4Network
    public let startedAt: Date
    public let finishedAt: Date
    public let ports: [UInt16]
    public let hosts: [HostObservation]
    public init(id: UUID = UUID(), network: IPv4Network, startedAt: Date, finishedAt: Date, ports: [UInt16], hosts: [HostObservation]) {
        self.id = id; self.network = network; self.startedAt = startedAt
        self.finishedAt = finishedAt; self.ports = ports; self.hosts = hosts
    }

    public func json() throws -> Data { try JSONEncoder.export.encode(self) }

    public func csv() -> String {
        hosts.reduce(into: CSV.row(["ip", "nom", "ports_ouverts", "services_annonces", "modele_declare", "latence_ms", "vu_le"])) { out, h in
            out += CSV.row([
                h.ip.description, h.hostname ?? "", h.openPorts.map { "\($0.port)" }.joined(separator: " "),
                h.services.map(\.type).joined(separator: " "), h.declaredModel ?? "",
                h.latencyMS.map { String(format: "%.1f", $0) } ?? "", h.lastSeen.ISO8601Format(),
            ])
        }
    }
}

public struct ScanDiff: Codable, Sendable, Equatable {
    public struct PortChange: Codable, Sendable, Equatable {
        public let ip: IPv4
        public let opened: [UInt16]
        public let closed: [UInt16]
    }
    public let appeared: [IPv4]
    /// N'ont pas répondu cette fois : éteints, en veille ou filtrés ; pas nécessairement partis.
    public let silent: [IPv4]
    public let portChanges: [PortChange]
    public var isEmpty: Bool { appeared.isEmpty && silent.isEmpty && portChanges.isEmpty }

    public init(from old: ScanReport, to new: ScanReport) {
        let before = Dictionary(old.hosts.map { ($0.ip, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Dictionary(new.hosts.map { ($0.ip, $0) }, uniquingKeysWith: { a, _ in a })
        appeared = after.keys.filter { before[$0] == nil }.sorted()
        silent = before.keys.filter { after[$0] == nil }.sorted()
        // Ne comparer que les ports testés dans les deux analyses.
        let common = Set(old.ports).intersection(new.ports)
        portChanges = after.keys.sorted().compactMap { ip in
            guard let b = before[ip], let a = after[ip] else { return nil }
            let was = Set(b.openPorts.map(\.port)).intersection(common), now = Set(a.openPorts.map(\.port)).intersection(common)
            let opened = now.subtracting(was).sorted(), closed = was.subtracting(now).sorted()
            return opened.isEmpty && closed.isEmpty ? nil : PortChange(ip: ip, opened: opened, closed: closed)
        }
    }
}

public enum WellKnownPorts {
    /// Administration et transfert sans chiffrement : FTP, Telnet, VNC.
    public static let cleartext: Set<UInt16> = [21, 23, 5900]
    public static let names: [UInt16: String] = [
        21: "FTP", 22: "SSH", 23: "Telnet", 25: "SMTP", 53: "DNS", 80: "HTTP", 110: "POP3", 139: "NetBIOS", 143: "IMAP",
        389: "LDAP", 443: "HTTPS", 445: "SMB", 515: "LPD", 548: "AFP", 554: "RTSP", 587: "SMTP (soumission)", 631: "IPP",
        993: "IMAPS", 995: "POP3S", 1433: "SQL Server", 1883: "MQTT", 2049: "NFS", 2375: "API Docker", 5984: "CouchDB", 8554: "RTSP (alt.)", 11211: "Memcached", 3000: "HTTP (dev)", 3306: "MySQL",
        3389: "RDP", 5000: "UPnP / AirPlay", 5432: "PostgreSQL", 5900: "VNC", 6379: "Redis", 7000: "AirPlay",
        8006: "Proxmox", 8009: "Google Cast", 8080: "HTTP (alt.)", 8123: "Home Assistant", 8443: "HTTPS (alt.)",
        9100: "Impression RAW", 9200: "Elasticsearch", 27017: "MongoDB", 32400: "Plex", 62078: "Synchronisation iOS",
    ]
}

public enum PortProfile: String, Codable, Sendable, CaseIterable, Identifiable {
    case discovery, common, extended
    public var id: String { rawValue }
    public var title: String {
        switch self { case .discovery: "Découverte"; case .common: "Courant"; case .extended: "Étendu" }
    }
    public var ports: [UInt16] {
        switch self {
        case .discovery: [443, 80, 22, 445, 62078]
        case .common: [443, 80, 22, 445, 62078, 21, 23, 53, 139, 548, 631, 3389, 5000, 5900, 7000, 8009, 8080, 8443, 9100]
        case .extended: WellKnownPorts.names.keys.sorted()
        }
    }
}
