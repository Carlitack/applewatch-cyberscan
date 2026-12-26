import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import CryptoKit
import Security
#endif

/// Why a request got no answer at all.
public enum ConnectionFailure: LocalizedError, Sendable, Hashable {
    case unreachable(String)
    /// Somebody else answers in place of the server.
    case untrusted
    case tooLarge
    case notUnderstood(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable(let why): "Le serveur ne répond pas. \(why)"
        case .untrusted: "Ce serveur ne prouve pas son identité : son certificat n’est pas signé par l’autorité que vous avez enregistrée. Rien n’a été envoyé."
        case .tooLarge: "La réponse est trop grosse pour cet appareil."
        case .notUnderstood(let why): "Le serveur a répondu quelque chose d’inattendu. \(why)"
        }
    }
}

public enum RequestBody: Sendable {
    case none
    case json(Data)
    case file(URL)
    case bytes(Data)
}

/// Sends requests. The tests have their own.
public protocol Transport: Sendable {
    func send(_ request: URLRequest, body: RequestBody, limit: Int) async throws -> (Data, HTTPURLResponse)
    /// The pieces of an answer that does not end.
    func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>)
}

/// The network. It trusts one authority, follows no redirection, and keeps no
/// cookie and no cache on disk.
public final class NetworkTransport: NSObject, Transport, URLSessionDataDelegate, @unchecked Sendable {
    private struct Exchange {
        var limit: Int
        var received = Data()
        var response: HTTPURLResponse?
        var failure: ConnectionFailure?
        var answer: CheckedContinuation<(Data, HTTPURLResponse), any Error>?
        var opened: CheckedContinuation<HTTPURLResponse, any Error>?
        var pieces: AsyncThrowingStream<Data, any Error>.Continuation?
    }

    private let authority: String?
    private let lock = NSLock()
    private var exchanges: [Int: Exchange] = [:] // Under lock.
    private var session: URLSession!

    public init(authority: String?) {
        self.authority = authority
        super.init()
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        #if !canImport(FoundationNetworking)
        settings.waitsForConnectivity = false
        settings.tlsMinimumSupportedProtocolVersion = .TLSv13
        #endif
        session = URLSession(configuration: settings, delegate: self, delegateQueue: nil)
    }

    /// Ends what is running. The session holds this object until then.
    public func close() { session.invalidateAndCancel() }

    public func send(_ request: URLRequest, body: RequestBody, limit: Int) async throws -> (Data, HTTPURLResponse) {
        var request = request
        let task: URLSessionTask
        switch body {
        case .none: task = session.dataTask(with: request)
        case .json(let data), .bytes(let data):
            request.httpBody = data
            task = session.dataTask(with: request)
        case .file(let url): task = session.uploadTask(with: request, fromFile: url)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                lock.withLock { exchanges[task.taskIdentifier] = Exchange(limit: limit, answer: c) }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    public func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>) {
        let task = session.dataTask(with: request)
        let (stream, pieces) = AsyncThrowingStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        pieces.onTermination = { _ in task.cancel() }
        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                lock.withLock { exchanges[task.taskIdentifier] = Exchange(limit: .max, opened: c, pieces: pieces) }
                task.resume()
            }
        } onCancel: { task.cancel() }
        return (response, stream)
    }

    // MARK: What the session says, on its own queue.

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse else { return completionHandler(.cancel) }
        let opened = lock.withLock {
            exchanges[dataTask.taskIdentifier]?.response = response
            let waiting = exchanges[dataTask.taskIdentifier]?.opened
            exchanges[dataTask.taskIdentifier]?.opened = nil
            return waiting
        }
        opened?.resume(returning: response)
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let (pieces, tooLarge) = lock.withLock { () -> (AsyncThrowingStream<Data, any Error>.Continuation?, Bool) in
            guard var e = exchanges[dataTask.taskIdentifier] else { return (nil, false) }
            if let pieces = e.pieces { return (pieces, false) }
            if e.received.count + data.count > e.limit {
                e.failure = .tooLarge
                e.received = Data()
            } else {
                e.received.append(data)
            }
            exchanges[dataTask.taskIdentifier] = e
            return (nil, e.failure != nil)
        }
        pieces?.yield(data)
        if tooLarge { dataTask.cancel() }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let e = lock.withLock({ exchanges.removeValue(forKey: task.taskIdentifier) }) else { return }
        let failure: (any Error)? = if let known = e.failure { known }
        else if (error as? URLError)?.code == .cancelled { CancellationError() }
        else if let error { ConnectionFailure.unreachable(error.localizedDescription) }
        else if e.response == nil { ConnectionFailure.unreachable("") }
        else { nil }
        if let failure {
            e.answer?.resume(throwing: failure)
            e.opened?.resume(throwing: failure)
            e.pieces?.finish(throwing: failure)
        } else if let response = e.response {
            e.answer?.resume(returning: (e.received, response))
            e.opened?.resume(returning: response)
            e.pieces?.finish()
        }
    }

    /// A redirection would carry the session somewhere else.
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                           completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    #if canImport(Security)
    // The one of the task, to say to the person which request met a stranger.
    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = challenge.protectionSpace.serverTrust,
              let authority else { return completionHandler(.performDefaultHandling, nil) }
        guard Self.isSigned(trust, by: authority) else {
            lock.withLock { exchanges[task.taskIdentifier]?.failure = .untrusted }
            return completionHandler(.cancelAuthenticationChallenge, nil)
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    /// The server sends its certificate and the one of its authority. The second
    /// must be the one that the person registered, and then it is the only one
    /// that can sign. The names and the dates are checked by the system.
    static func isSigned(_ trust: SecTrust, by authority: String) -> Bool {
        let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] ?? []
        guard let root = chain.first(where: { certificate in
            SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02x", $0) }.joined() == authority
        }) else { return false }
        guard SecTrustSetAnchorCertificates(trust, [root] as CFArray) == errSecSuccess, SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }
    #endif
}
