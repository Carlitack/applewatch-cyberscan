// Pas sur watchOS : les connexions directes y sont bloquées sur appareil réel (TN3135). Voir SiteChecker.
#if canImport(Network) && !os(watchOS)
import CyberCore
import Foundation
import Network
import Security

/// Ouvre une poignée de main TLS ordinaire sur le port 443 et lit la chaîne présentée.
/// Si la validation système échoue, la connexion est refusée ; seuls les certificats sont conservés
/// pour expliquer pourquoi. Aucune donnée applicative n'est échangée.
public struct TLSInspector: TLSInspecting {
    public init() {}

    public func inspect(host: String) async throws -> TLSInspection {
        let queue = DispatchQueue(label: "cyberwatch.tls")
        let box = Box()
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, secTrust, complete in
            let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            var error: CFError?
            let ok = SecTrustEvaluateWithError(trust, &error)
            let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate] ?? []).map { SecCertificateCopyData($0) as Data }
            box.set(chain, ok, error.map { CFErrorCopyDescription($0) as String })
            complete(ok)
        }, queue)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: 443, using: NWParameters(tls: tls))
        defer { connection.stateUpdateHandler = nil; connection.cancel() }

        let version: String? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let once = TLSOnce(continuation)
                connection.stateUpdateHandler = { [weak connection] state in
                    switch state {
                    case .ready:
                        let m = connection?.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata
                        let v = m.map { sec_protocol_metadata_get_negotiated_tls_protocol_version($0.securityProtocolMetadata) }
                        once.resume(v == .TLSv13 ? "TLS 1.3" : v == .TLSv12 ? "TLS 1.2" : nil)
                    case .failed, .waiting, .cancelled: once.resume(nil)
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 10) { once.resume(nil) }
            }
        } onCancel: { connection.cancel() }
        try Task.checkCancellation()

        let (chain, trusted, message) = box.get()
        guard !chain.isEmpty else { throw CyberError.unavailable("\(host) ne répond pas en TLS sur le port 443.") }
        return TLSInspection(chain: chain.compactMap { try? CertificateInfo(der: $0) }, trusted: trusted, trustError: message, protocolVersion: version)
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: ([Data], Bool, String?) = ([], false, nil)
        func set(_ c: [Data], _ t: Bool, _ e: String?) { lock.withLock { value = (c, t, e) } }
        func get() -> ([Data], Bool, String?) { lock.withLock { value } }
    }
    private final class TLSOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var c: CheckedContinuation<String?, Never>?
        init(_ c: CheckedContinuation<String?, Never>) { self.c = c }
        func resume(_ v: String?) {
            let k = lock.withLock { let k = c; c = nil; return k }
            k?.resume(returning: v)
        }
    }
}
#endif
