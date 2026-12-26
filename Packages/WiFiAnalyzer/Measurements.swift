import CyberCore
import Foundation
import NetworkScanner

/// Latence = durée d'établissement TCP. iOS ne fournit pas de « ping » de haut niveau ;
/// un refus de connexion mesure tout aussi bien l'aller-retour.
public struct LatencyMeter: Sendable {
    let prober: any PortProbing
    public init(prober: any PortProbing) { self.prober = prober }

    /// Essaie les ports candidats jusqu'à en trouver un qui répond, puis mesure sur celui-ci.
    public func measure(host: String, gateway: String? = nil, policy: ScopePolicy, ports: [UInt16] = [443, 80, 53], count: Int = 10,
                        interval: Duration = .milliseconds(200)) async throws -> LatencyStats? {
        try policy.authorizeLatency(host: host, gateway: gateway)
        var chosen: UInt16?
        for p in ports where chosen == nil {
            try Task.checkCancellation()
            if await prober.probe(host: host, port: p, timeout: .seconds(1)).latencyMS != nil { chosen = p }
        }
        guard let port = chosen else { return nil }
        var samples: [Double?] = []
        for _ in 0..<max(1, min(count, 50)) {
            try Task.checkCancellation()
            samples.append(await prober.probe(host: host, port: port, timeout: .seconds(2)).latencyMS)
            try await Task.sleep(for: interval)
        }
        return LatencyStats(samples: samples)
    }
}

public struct ConnectivityCheck: Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let passed: Bool
    public let detail: String
}

public struct ConnectivityTester: Sendable {
    let http: any HTTPClient
    let prober: any PortProbing
    public init(http: any HTTPClient, prober: any PortProbing) { self.http = http; self.prober = prober }

    public func run() async -> [ConnectivityCheck] {
        // Adresse littérale : isole l'accès Internet d'une panne DNS.
        let raw = await prober.probe(host: "1.1.1.1", port: 443, timeout: .seconds(3))
        let named = await prober.probe(host: "www.apple.com", port: 443, timeout: .seconds(4))
        var https = ConnectivityCheck(id: "https", title: "HTTPS sans interception", passed: false, detail: "")
        do {
            let body = try await http.get(HTTPRequest(URL(string: "https://www.apple.com/library/test/success.html")!, maxBytes: 10_000))
            let ok = String(decoding: body, as: UTF8.self).contains("Success")
            https = .init(id: "https", title: https.title, passed: ok, detail: ok ? "Certificat et contenu valides" : "Contenu modifié : portail captif probable")
        } catch {
            https = .init(id: "https", title: https.title, passed: false, detail: error.localizedDescription)
        }
        func ms(_ o: ProbeOutcome) -> String { o.latencyMS.map { String(format: "%.0f ms", $0) } ?? "Sans réponse" }
        return [
            .init(id: "ip", title: "Accès Internet (IP)", passed: raw.latencyMS != nil, detail: ms(raw)),
            .init(id: "dns", title: "Résolution DNS + TCP", passed: named.latencyMS != nil, detail: ms(named)),
            https,
        ]
    }
}
