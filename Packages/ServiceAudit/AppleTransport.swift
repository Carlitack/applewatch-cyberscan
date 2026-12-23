#if canImport(Network) && !os(watchOS)
import CyberCore
import Foundation
import Network
import Security

/// Échanges par Network.framework, donc soumis à l'autorisation « Réseau local » d'iOS.
public struct NetworkTransport: AuditTransport {
    private static let queue = DispatchQueue(label: "cyberwatch.audit", qos: .userInitiated, attributes: .concurrent)
    private static let maxBytes = 262_144
    public init() {}

    public func exchange(host: String, port: UInt16, tls: Bool, steps: [Step], timeout: Duration) async throws -> [Data] {
        guard let p = NWEndpoint.Port(rawValue: port) else { throw CyberError.invalidInput("Port invalide.") }
        let parameters: NWParameters
        if tls {
            let o = NWProtocolTLS.Options()
            // Audit : les équipements locaux sont presque tous auto-signés. Rien de confidentiel n'est envoyé et le certificat est évalué à part.
            sec_protocol_options_set_verify_block(o.securityProtocolOptions, { _, _, done in done(true) }, Self.queue)
            parameters = NWParameters(tls: o)
        } else { parameters = .tcp }
        parameters.preferNoProxies = true
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: parameters)
        defer { c.stateUpdateHandler = nil; c.cancel() }
        return try await withTaskCancellationHandler {
            guard await open(c, timeout) else { throw CyberError.unavailable("\(host):\(port) ne répond pas.") }
            var out: [Data] = []
            for s in steps {
                try Task.checkCancellation()
                if let d = s.send { c.send(content: d, completion: .idempotent) }
                let (data, closed) = await read(c, timeout, s.isComplete)
                out.append(data)
                if closed { break }
            }
            return out
        } onCancel: { c.cancel() }
    }

    private func seconds(_ d: Duration) -> Double { Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }

    private func open(_ c: NWConnection, _ timeout: Duration) async -> Bool {
        await withCheckedContinuation { k in
            let once = Flag(k)
            c.stateUpdateHandler = { state in
                switch state {
                case .ready: once.resume(true)
                case .failed, .waiting, .cancelled: once.resume(false)
                default: break
                }
            }
            c.start(queue: Self.queue)
            Self.queue.asyncAfter(deadline: .now() + seconds(timeout)) { once.resume(false) }
        }
    }

    private func read(_ c: NWConnection, _ timeout: Duration, _ isComplete: @escaping @Sendable (Data) -> Bool) async -> (Data, closed: Bool) {
        await withCheckedContinuation { k in
            let box = Buffer(k)
            @Sendable func next() {
                c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, done, error in
                    let all = box.append(data ?? Data())
                    if done || error != nil { box.finish(closed: true) }
                    else if isComplete(all) || all.count >= Self.maxBytes { box.finish(closed: false) }
                    else if !box.isFinished { next() }
                }
            }
            next()
            // Après un silence, la lecture en attente rendrait l'étape suivante ambiguë : on clôt l'échange.
            Self.queue.asyncAfter(deadline: .now() + seconds(timeout)) { box.finish(closed: true) }
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var k: CheckedContinuation<Bool, Never>?
        init(_ k: CheckedContinuation<Bool, Never>) { self.k = k }
        func resume(_ v: Bool) { let c = lock.withLock { let c = k; k = nil; return c }; c?.resume(returning: v) }
    }
    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var k: CheckedContinuation<(Data, closed: Bool), Never>?
        init(_ k: CheckedContinuation<(Data, closed: Bool), Never>) { self.k = k }
        var isFinished: Bool { lock.withLock { k == nil } }
        func append(_ d: Data) -> Data { lock.withLock { data.append(d); return data } }
        func finish(closed: Bool) {
            let (c, d) = lock.withLock { let c = k; k = nil; return (c, data) }
            c?.resume(returning: (d, closed))
        }
    }
}
#endif
