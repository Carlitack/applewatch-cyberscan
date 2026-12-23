import CyberCore
import Foundation

/// État public d'un site en une requête HTTPS ordinaire, réalisable par la montre seule.
public struct SiteReport: Codable, Sendable, Equatable {
    public enum Verdict: String, Codable, Sendable { case good, warning, bad }
    public var host: String
    public var date: Date
    public var status: Int?
    public var latencyMS: Double?
    public var tls: TLSInspection?
    public var missingHeaders: [String] = []
    public var error: String?

    public init(host: String, date: Date = Date(), status: Int? = nil, latencyMS: Double? = nil, tls: TLSInspection? = nil,
                missingHeaders: [String] = [], error: String? = nil) {
        self.host = host; self.date = date; self.status = status; self.latencyMS = latencyMS; self.tls = tls
        self.missingHeaders = missingHeaders; self.error = error
    }

    public var daysRemaining: Int? { tls?.chain.first.map { $0.daysRemaining(from: date) } }
    public var verdict: Verdict {
        if error != nil || tls?.trusted == false || (status ?? 0) >= 500 { return .bad }
        if let d = daysRemaining, d < 21 { return .warning }
        return .good
    }
    public var summary: String {
        if tls?.trusted == false { return "Certificat refusé" }
        if let error { return error }
        if let s = status, s >= 500 { return "Erreur du serveur (\(s))" }
        if let d = daysRemaining, d < 21 { return "Certificat : \(d) j restants" }
        return "En ligne" + (latencyMS.map { String(format: " · %.0f ms", $0) } ?? "")
    }

    /// Accepte « exemple.fr » ou une adresse collée (« https://exemple.fr/page »).
    public static func host(from input: String) throws -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        s = String(s.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        guard let h = Hostname.publicDomain(s) else { throw CyberError.invalidInput("Saisissez un nom de site, par exemple exemple.fr.") }
        return h
    }

    /// En-têtes de protection absents de CETTE réponse. Un indice de configuration, pas une faille.
    static func missing(in headers: [String: String]) -> [String] {
        let h = Dictionary(headers.map { ($0.key.lowercased(), $0.value.lowercased()) }, uniquingKeysWith: { a, _ in a })
        var out: [String] = []
        if h["strict-transport-security"] == nil { out.append("HSTS") }
        if h["content-security-policy"] == nil { out.append("CSP") }
        if h["x-content-type-options"] == nil { out.append("nosniff") }
        if h["x-frame-options"] == nil, h["content-security-policy"]?.contains("frame-ancestors") != true { out.append("Anti-cadre") }
        return out
    }
}

#if canImport(Security)
import Security

/// URLSession uniquement : watchOS bloque Network.framework pour les apps ordinaires (TN3135).
public struct SiteChecker: Sendable {
    public init() {}

    public func check(_ input: String) async throws -> SiteReport {
        let host = try SiteReport.host(from: input)
        var report = SiteReport(host: host)
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        let session = URLSession(configuration: c)
        defer { session.finishTasksAndInvalidate() }
        var r = URLRequest(url: URL(string: "https://\(host)/")!)
        r.httpMethod = "HEAD"
        r.setValue("CyberWatch/1.0", forHTTPHeaderField: "User-Agent")
        let probe = Probe(host: host)
        do {
            let (_, response) = try await session.data(for: r, delegate: probe)
            if let h = response as? HTTPURLResponse {
                report.status = h.statusCode
                report.missingHeaders = SiteReport.missing(in: h.allHeaderFields.reduce(into: [:]) { if let k = $1.key as? String { $0[k] = "\($1.value)" } })
            }
        } catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch { report.error = error.localizedDescription }
        let seen = probe.result()
        report.tls = seen.tls
        report.latencyMS = report.error == nil ? seen.latencyMS : nil
        return report
    }

    private final class Probe: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let host: String
        private let lock = NSLock()
        private var tls: TLSInspection?
        private var latency: Double?
        init(host: String) { self.host = host }
        func result() -> (tls: TLSInspection?, latencyMS: Double?) { lock.withLock { (tls, latency) } }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            if challenge.protectionSpace.host == host, let trust = challenge.protectionSpace.serverTrust {
                var error: CFError?
                let ok = SecTrustEvaluateWithError(trust, &error)
                let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate] ?? []).compactMap { try? CertificateInfo(der: SecCertificateCopyData($0) as Data) }
                lock.withLock { tls = TLSInspection(chain: chain, trusted: ok, trustError: error.map { CFErrorCopyDescription($0) as String }, protocolVersion: nil) }
            }
            // Lecture seule : la décision reste celle du système.
            completionHandler(.performDefaultHandling, nil)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme == "https" ? request : nil)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
            let first = m.transactionMetrics.first
            lock.withLock {
                if let a = first?.fetchStartDate, let b = first?.responseStartDate { latency = b.timeIntervalSince(a) * 1000 }
                let v = first?.negotiatedTLSProtocolVersion
                tls?.protocolVersion = v == .TLSv13 ? "TLS 1.3" : v == .TLSv12 ? "TLS 1.2" : nil
            }
        }
    }
}
#endif

/// Contrôle de la connexion courante, uniquement par HTTPS.
public struct InternetReport: Sendable, Equatable {
    /// nil : aucun accès. false : contenu modifié (portail captif probable).
    public var isDirect: Bool?
    public var latencyMS: Double?
    public var jitterMS: Double?
    public var publicIP: String?
    public var country: String?
    public var resolves: Bool
    public var error: String?
    public var summary: String {
        guard let isDirect else { return "Pas d'accès sécurisé à Internet" }
        return isDirect ? "Connexion saine" + (latencyMS.map { String(format: " · %.0f ms", $0) } ?? "") : "Portail captif ou contenu modifié"
    }
}

public struct InternetChecker: Sendable {
    let http: any HTTPClient
    public init(http: any HTTPClient) { self.http = http }

    public func run(samples: Int = 5) async -> InternetReport {
        var r = InternetReport(isDirect: nil, resolves: false)
        do {
            let page = try await http.get(HTTPRequest(URL(string: "https://www.apple.com/library/test/success.html")!, maxBytes: 20_000))
            r.isDirect = String(decoding: page, as: UTF8.self).contains("Success")
        } catch { r.error = error.localizedDescription }
        r.resolves = (try? await DNSClient(http: http).query("apple.com", .a))?.records.isEmpty == false
        var times: [Double] = []
        for i in 0...samples {
            let start = ContinuousClock.now
            // Paramètre unique : jamais servi par un cache.
            guard let d = try? await http.get(HTTPRequest(URL(string: "https://www.cloudflare.com/cdn-cgi/trace?n=\(i)-\(Int.random(in: 0..<1_000_000))")!, maxBytes: 5_000)) else { continue }
            let t = ContinuousClock.now - start
            // La première mesure inclut l'ouverture de la connexion.
            if i > 0 { times.append(Double(t.components.seconds) * 1000 + Double(t.components.attoseconds) / 1e15) }
            let fields = Self.parse(d)
            r.publicIP = fields["ip"]; r.country = fields["loc"]
        }
        if !times.isEmpty {
            r.latencyMS = times.sorted()[times.count / 2]
            r.jitterMS = times.count < 2 ? 0 : zip(times, times.dropFirst()).map { abs($0 - $1) }.reduce(0, +) / Double(times.count - 1)
        }
        return r
    }
    static func parse(_ d: Data) -> [String: String] {
        String(decoding: d, as: UTF8.self).split(separator: "\n").reduce(into: [:]) { out, line in
            let p = line.split(separator: "=", maxSplits: 1)
            if p.count == 2 { out[String(p[0])] = String(p[1]) }
        }
    }
}
