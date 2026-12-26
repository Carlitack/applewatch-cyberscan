import CyberCore
import Foundation

/// Découverte par connexions TCP complètes (« connect scan ») et annonces Bonjour.
/// iOS n'offre ni ARP, ni paquets bruts : un hôte totalement silencieux reste invisible.
public struct ScanEngine: Sendable {
    public struct Options: Sendable {
        public var timeout: Duration = .milliseconds(900)
        public var maxConcurrent = 96
        /// Temps laissé pour répondre à la demande « Réseau local » : iOS refuse les connexions tant qu'elle est affichée.
        public var permissionGrace: Duration = .zero
        public var browseDuration: Duration = .seconds(4)
        public init() {}
    }
    /// Au-delà d'un /22, la durée et la charge réseau ne sont plus raisonnables depuis un téléphone.
    public static let maxAddresses = 1024

    let prober: any PortProbing
    let resolver: any NameResolving
    let browser: (any ServiceBrowsing)?
    let options: Options

    public init(prober: any PortProbing, resolver: any NameResolving, browser: (any ServiceBrowsing)?, options: Options = Options()) {
        self.prober = prober; self.resolver = resolver; self.browser = browser; self.options = options
    }

    public func scan(_ network: IPv4Network, ports: [UInt16], policy: ScopePolicy,
                     progress: @escaping @Sendable (Double) async -> Void = { _ in }) async throws -> ScanReport {
        try policy.authorize(network: network)
        guard network.addressCount <= Self.maxAddresses else {
            throw CyberError.invalidInput("Réseau trop vaste (\(network.addressCount) adresses). Maximum : /22.")
        }
        let ports = Array(Set(ports.filter { $0 > 0 })).sorted()
        guard !ports.isEmpty else { throw CyberError.invalidInput("Aucun port à tester.") }
        try await waitForPermission(network, ports[0])
        let start = Date()

        async let announced = browse()
        var found = try await sweep(network, ports, progress)
        for s in await announced {
            // Une annonce hors du réseau autorisé est ignorée.
            guard let ip = s.ip, network.contains(ip) else { continue }
            found[ip, default: HostObservation(ip: ip, lastSeen: Date())].services.append(s)
        }
        try Task.checkCancellation()

        let names = await resolveNames(Array(found.keys))
        for (ip, name) in names { found[ip]?.hostname = name }
        for ip in found.keys { found[ip]?.openPorts.sort { $0.port < $1.port } }
        try Task.checkCancellation()
        return ScanReport(network: network, startedAt: start, finishedAt: Date(), ports: ports,
                          hosts: found.values.sorted { $0.ip < $1.ip })
    }

    private func waitForPermission(_ network: IPv4Network, _ port: UInt16) async throws {
        guard options.permissionGrace > .zero, let ip = network.hosts.first else { return }
        let deadline = ContinuousClock.now + options.permissionGrace
        while await prober.probe(host: ip.description, port: port, timeout: options.timeout) == .permissionDenied, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
        }
        try Task.checkCancellation()
    }

    /// Bonjour est complémentaire : son échec n'invalide pas le balayage TCP.
    private func browse() async -> [AnnouncedService] {
        guard let browser else { return [] }
        return (try? await browser.browse(for: options.browseDuration)) ?? []
    }

    private func sweep(_ network: IPv4Network, _ ports: [UInt16],
                       _ progress: @Sendable (Double) async -> Void) async throws -> [IPv4: HostObservation] {
        let hosts = network.hosts
        let total = hosts.count * ports.count
        var found: [IPv4: HostObservation] = [:]
        var next = 0, done = 0
        try await withThrowingTaskGroup(of: (IPv4, UInt16, ProbeOutcome).self) { group in
            func enqueue() {
                guard next < total else { return }
                // Répartit les connexions entre hôtes plutôt que de solliciter un appareil en rafale.
                let ip = hosts[next % hosts.count], port = ports[next / hosts.count]
                next += 1
                group.addTask { [prober, options] in
                    try Task.checkCancellation()
                    return (ip, port, await prober.probe(host: ip.description, port: port, timeout: options.timeout))
                }
            }
            for _ in 0..<min(options.maxConcurrent, total) { enqueue() }
            while let (ip, port, outcome) = try await group.next() {
                try Task.checkCancellation()
                done += 1
                if outcome == .permissionDenied {
                    throw CyberError.permissionDenied("Accès au réseau local refusé. Activez-le dans Réglages › Confidentialité › Réseau local.")
                }
                if let ms = outcome.latencyMS {
                    var h = found[ip] ?? HostObservation(ip: ip, lastSeen: Date())
                    h.latencyMS = min(h.latencyMS ?? ms, ms)
                    h.lastSeen = Date()
                    if case .open = outcome { h.openPorts.append(OpenPort(port: port, latencyMS: ms)) }
                    found[ip] = h
                }
                if done % 32 == 0 || done == total { await progress(Double(done) / Double(total)) }
                enqueue()
            }
        }
        return found
    }

    private func resolveNames(_ ips: [IPv4]) async -> [(IPv4, String)] {
        await withTaskGroup(of: (IPv4, String?).self) { group in
            var it = ips.makeIterator()
            var out: [(IPv4, String)] = []
            func enqueue() { if let ip = it.next() { group.addTaskUnlessCancelled { [resolver] in (ip, await resolver.reverseName(of: ip)) } } }
            for _ in 0..<8 { enqueue() }
            while let (ip, name) = await group.next() {
                if let name { out.append((ip, name)) }
                enqueue()
            }
            return out
        }
    }
}
