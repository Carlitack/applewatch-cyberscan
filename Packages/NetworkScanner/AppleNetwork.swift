#if canImport(Network)
import CyberCore
import Foundation
import Network

/// Connexion TCP via Network.framework (respecte l'autorisation « Réseau local » d'iOS).
public struct TCPProbe: PortProbing {
    private static let queue = DispatchQueue(label: "cyberwatch.probe", qos: .userInitiated, attributes: .concurrent)
    public init() {}

    public func probe(host: String, port: UInt16, timeout: Duration) async -> ProbeOutcome {
        guard let p = NWEndpoint.Port(rawValue: port) else { return .noResponse }
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: p, using: parameters)
        defer { connection.stateUpdateHandler = nil; connection.cancel() }
        let start = ContinuousClock.now
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let once = Once<ProbeOutcome>(continuation)
                connection.stateUpdateHandler = { [weak connection] state in
                    let elapsed = ContinuousClock.now - start
                    let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
                    switch state {
                    case .ready: once.resume(.open(latencyMS: ms))
                    case .waiting(let error), .failed(let error):
                        if connection?.currentPath?.unsatisfiedReason == .localNetworkDenied { once.resume(.permissionDenied) }
                        else if case .posix(.ECONNREFUSED) = error { once.resume(.refused(latencyMS: ms)) }
                        else { once.resume(.noResponse) }
                    case .cancelled: once.resume(.cancelled)
                    default: break
                    }
                }
                connection.start(queue: Self.queue)
                let t = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
                Self.queue.asyncAfter(deadline: .now() + t) { once.resume(.noResponse) }
            }
        } onCancel: { connection.cancel() }
    }
}

/// Parcourt les types Bonjour déclarés dans `NSBonjourServices` (Info.plist).
/// Énumérer *tous* les types exigerait l'autorisation multicast délivrée par Apple.
public struct BonjourBrowser: ServiceBrowsing {
    let types: [String]
    public init(types: [String]) { self.types = types }

    public func browse(for duration: Duration) async throws -> [AnnouncedService] {
        let box = Collector()
        let queue = DispatchQueue(label: "cyberwatch.bonjour")
        let browsers = types.map { type in
            let b = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .tcp)
            b.browseResultsChangedHandler = { results, _ in box.set(type, results) }
            b.start(queue: queue)
            return b
        }
        defer { browsers.forEach { $0.cancel() } }
        try await Task.sleep(for: duration)
        let results = box.all()
        return await withTaskGroup(of: AnnouncedService?.self) { group in
            for r in results { group.addTask { await Self.resolve(r) } }
            var out: [AnnouncedService] = []
            for await s in group { if let s { out.append(s) } }
            return out
        }
    }

    private static func resolve(_ result: NWBrowser.Result) async -> AnnouncedService? {
        guard case .service(let name, let type, _, _) = result.endpoint else { return nil }
        var txt: [String: String] = [:]
        if case .bonjour(let record) = result.metadata { txt = record.dictionary }
        var service = AnnouncedService(name: name, type: type, ip: nil, txt: txt)
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: result.endpoint, using: parameters)
        defer { connection.stateUpdateHandler = nil; connection.cancel() }
        let endpoint: NWEndpoint? = await withCheckedContinuation { continuation in
            let once = Once<NWEndpoint?>(continuation)
            let queue = DispatchQueue(label: "cyberwatch.bonjour.resolve")
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .ready: once.resume(connection?.currentPath?.remoteEndpoint)
                case .failed, .cancelled, .waiting: once.resume(nil)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2) { once.resume(nil) }
        }
        if case .hostPort(.ipv4(let address), let port)? = endpoint {
            service.ip = IPv4(value: address.rawValue.reduce(0) { $0 << 8 | UInt32($1) })
            service.port = port.rawValue
        }
        return service
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var byType: [String: Set<NWBrowser.Result>] = [:]
        func set(_ type: String, _ r: Set<NWBrowser.Result>) { lock.withLock { byType[type] = r } }
        func all() -> [NWBrowser.Result] { lock.withLock { byType.values.flatMap { $0 } } }
    }
}
#endif
