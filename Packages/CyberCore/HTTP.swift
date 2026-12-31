import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPRequest: Sendable {
    public var url: URL
    public var headers: [String: String]
    public var maxBytes: Int
    public var method = "GET"
    public var body: Data?
    /// Jamais par le réseau mobile ni un partage de connexion.
    public var isFrugal = false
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
    /// Pour de gros envois : le serveur peut mettre une minute à répondre, et tout l'envoi une demi-heure.
    public static func patient() -> SecureHTTPClient { SecureHTTPClient(protocols: nil, wait: 120, total: 1800) }
    /// `protocols` : serveur simulé, pour les tests.
    init(protocols: [AnyClass]?, wait: TimeInterval = 25, total: TimeInterval = 90) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = wait
        c.timeoutIntervalForResource = total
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
        r.httpMethod = request.method; r.httpBody = request.body
        #if !canImport(FoundationNetworking)
        r.allowsExpensiveNetworkAccess = !request.isFrugal
        #endif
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
        // Une clé ne suit jamais une redirection : un autre serveur la recevrait.
        let isKeyed = task.originalRequest?.value(forHTTPHeaderField: "Authorization") != nil
        completionHandler(request.url?.scheme == "https" && !isKeyed ? request : nil)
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
