import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPRequest: Sendable {
    public var url: URL
    public var headers: [String: String]
    public var maxBytes: Int
    public init(_ url: URL, headers: [String: String] = [:], maxBytes: Int = 8_000_000) {
        self.url = url; self.headers = headers; self.maxBytes = maxBytes
    }
}

public protocol HTTPClient: Sendable {
    /// Renvoie le corps d'une réponse 2xx, sinon lève une `CyberError`.
    func get(_ request: HTTPRequest) async throws -> Data
}

/// Client HTTPS uniquement. La validation TLS est celle du système (ATS) : jamais assouplie.
public final class SecureHTTPClient: HTTPClient {
    private let session: URLSession

    public init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25
        c.timeoutIntervalForResource = 90
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        #if !canImport(FoundationNetworking)
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        #endif
        session = URLSession(configuration: c, delegate: HTTPSOnlyRedirects(), delegateQueue: nil)
    }

    public func get(_ request: HTTPRequest) async throws -> Data {
        let host = request.url.host ?? "?"
        guard request.url.scheme == "https" else { throw CyberError.invalidInput("HTTPS obligatoire (\(host)).") }
        var r = URLRequest(url: request.url)
        r.setValue("CyberWatch/1.0", forHTTPHeaderField: "User-Agent")
        request.headers.forEach { r.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: r) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch let e as URLError where e.code == .timedOut { throw CyberError.timeout(host) }
        guard let http = response as? HTTPURLResponse else { throw CyberError.malformedResponse(host) }
        if http.statusCode == 404 { throw CyberError.notFound(host) }
        guard (200..<300).contains(http.statusCode) else { throw CyberError.http(status: http.statusCode, host: host) }
        guard data.count <= request.maxBytes else { throw CyberError.responseTooLarge }
        return data
    }
}

/// Refuse toute redirection vers une URL non chiffrée.
private final class HTTPSOnlyRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
}

/// Fenêtre glissante : au plus `limit` acquisitions par `window`.
public actor RateLimiter {
    private var limit: Int
    private let window: Duration
    private var stamps: [ContinuousClock.Instant] = []
    public init(limit: Int, per window: Duration) { self.limit = limit; self.window = window }

    public func setLimit(_ n: Int) { limit = max(1, n) }

    public func acquire() async throws {
        while true {
            let now = ContinuousClock.now
            stamps.removeAll { now - $0 >= window }
            if stamps.count < limit { stamps.append(now); return }
            try await Task.sleep(until: stamps[0] + window, clock: .continuous)
        }
    }
}

public extension JSONEncoder {
    static var export: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

public enum CSV {
    /// Échappe un champ, en neutralisant l'injection de formules dans les tableurs.
    public static func field(_ s: String) -> String {
        let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
        return safe.contains(where: { ",\"\n\r;".contains($0) }) ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
    }
    public static func row(_ fields: [String]) -> String { fields.map(field).joined(separator: ",") + "\r\n" }
}
