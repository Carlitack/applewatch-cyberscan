@testable import CyberCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest

/// Serveur simulé : envoie 20 Mo par blocs tant qu'on ne l'arrête pas, ou une courte réponse sur « /ok ».
private final class EndlessServer: URLProtocol {
    static let lock = NSLock()
    nonisolated(unsafe) static var sent = 0
    private var isStopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let status = request.url!.path == "/erreur" ? 500 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if request.url!.path != "/sans-fin" {
            client?.urlProtocol(self, didLoad: Data("bonjour".utf8)); client?.urlProtocolDidFinishLoading(self)
            return
        }
        nonisolated(unsafe) let me = self
        Thread.detachNewThread {
            for _ in 0..<200 {
                guard !Self.lock.withLock({ me.isStopped }) else { return }
                me.client?.urlProtocol(me, didLoad: Data(count: 100_000))
                Self.lock.withLock { Self.sent += 100_000 }
                Thread.sleep(forTimeInterval: 0.005)
            }
            me.client?.urlProtocolDidFinishLoading(me)
        }
    }
    override func stopLoading() { Self.lock.withLock { isStopped = true } }
}

final class HTTPTests: XCTestCase {
    private let http = SecureHTTPClient(protocols: [EndlessServer.self])
    private func get(_ path: String, limit: Int = 1000) async throws -> Data { try await http.get(HTTPRequest(URL(string: "https://exemple.fr\(path)")!, maxBytes: limit)) }

    /// Régression : la limite n'était contrôlée qu'une fois tout téléchargé.
    func testDownloadStopsAtTheLimit() async throws {
        do { _ = try await get("/sans-fin", limit: 250_000); XCTFail("limite ignorée") } catch CyberError.responseTooLarge {}
        XCTAssertLessThan(EndlessServer.lock.withLock { EndlessServer.sent }, 10_000_000)
    }
    func testSmallAnswersAndErrors() async throws {
        let ok = try await get("/ok")
        XCTAssertEqual(ok, Data("bonjour".utf8))
        do { _ = try await get("/erreur"); XCTFail() } catch CyberError.http(let status, _) { XCTAssertEqual(status, 500) }
        do { _ = try await http.get(HTTPRequest(URL(string: "http://exemple.fr/ok")!)); XCTFail("HTTP refusé") } catch CyberError.invalidInput {}
    }
}
