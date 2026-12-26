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
    private let loader = BoundedLoader()

    public convenience init() { self.init(protocols: nil) }
    /// `protocols` : serveur simulé, pour les tests.
    init(protocols: [AnyClass]?) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25
        c.timeoutIntervalForResource = 90
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        #if !canImport(FoundationNetworking)
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        #endif
        if let protocols { c.protocolClasses = protocols }
        session = URLSession(configuration: c, delegate: loader, delegateQueue: nil)
    }

    public func get(_ request: HTTPRequest) async throws -> Data {
        let host = request.url.host ?? "?"
        guard request.url.scheme == "https" else { throw CyberError.invalidInput("HTTPS obligatoire (\(host)).") }
        var r = URLRequest(url: request.url)
        r.setValue("CyberWatch/1.0", forHTTPHeaderField: "User-Agent")
        request.headers.forEach { r.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await loader.load(r, limit: request.maxBytes, in: session) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch let e as URLError where e.code == .timedOut { throw CyberError.timeout(host) }
        guard let http = response as? HTTPURLResponse else { throw CyberError.malformedResponse(host) }
        if http.statusCode == 404 { throw CyberError.notFound(host) }
        guard (200..<300).contains(http.statusCode) else { throw CyberError.http(status: http.statusCode, host: host) }
        return data
    }
}

/// Interrompt le transfert dès que la limite est dépassée, et refuse toute redirection vers une URL non chiffrée.
private final class BoundedLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Transfer {
        let limit: Int
        let done: CheckedContinuation<(Data, URLResponse), any Error>
        var data = Data(), isTooLarge = false
    }
    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]

    func load(_ r: URLRequest, limit: Int, in session: URLSession) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let task = session.dataTask(with: r)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { k in
                lock.withLock { transfers[task.taskIdentifier] = Transfer(limit: limit, done: k) }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let isTooLarge = lock.withLock {
            guard let t = transfers[dataTask.taskIdentifier], response.expectedContentLength > Int64(t.limit) else { return false }
            transfers[dataTask.taskIdentifier]?.isTooLarge = true
            return true
        }
        completionHandler(isTooLarge ? .cancel : .allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let isTooLarge = lock.withLock {
            guard var t = transfers.removeValue(forKey: dataTask.taskIdentifier) else { return false }
            if t.data.count + data.count > t.limit { t.isTooLarge = true; t.data = Data() } else if !t.isTooLarge { t.data.append(data) }
            transfers[dataTask.taskIdentifier] = t
            return t.isTooLarge
        }
        if isTooLarge { dataTask.cancel() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let t = lock.withLock({ transfers.removeValue(forKey: task.taskIdentifier) }) else { return }
        if t.isTooLarge { t.done.resume(throwing: CyberError.responseTooLarge) }
        else if let error { t.done.resume(throwing: error) }
        else if let r = task.response { t.done.resume(returning: (t.data, r)) }
        else { t.done.resume(throwing: CyberError.malformedResponse(task.originalRequest?.url?.host ?? "?")) }
    }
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
