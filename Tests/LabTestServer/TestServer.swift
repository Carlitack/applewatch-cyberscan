import LabClient
import LabCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A server that answers what a test decided, and remembers what it was asked.
public actor LabTestServer: Transport {
    public struct Asked: Sendable {
        public var line: String
        /// Their names are in lower case.
        public var headers: [String: String]
        public var body: Data
    }
    public enum Answer: Sendable {
        case json(Int, String)
        case failure(ConnectionFailure)
        case stream([String])
    }

    public private(set) var asked: [Asked] = []
    private var answers: [String: [Answer]] = [:]
    private var isDown = false

    public init() {}

    /// The last answer to a line is repeated. A line is `GET /workspaces?limit=200`,
    /// or the same without its query.
    public func on(_ line: String, _ answers: Answer...) { self.answers[line] = answers }
    public func down(_ value: Bool = true) { isDown = value }
    public func lines() -> [String] { asked.map(\.line) }

    private func next(_ request: URLRequest, _ body: Data) throws -> Answer {
        let url = request.url!, query = url.query(percentEncoded: true).map { "?" + $0 } ?? ""
        let line = "\(request.httpMethod ?? "GET") \(url.path(percentEncoded: true).dropFirst("/api/v1".count))\(query)"
        asked.append(Asked(line: line, headers: Dictionary(uniqueKeysWithValues: (request.allHTTPHeaderFields ?? [:]).map { ($0.key.lowercased(), $0.value) }), body: body))
        if isDown { throw ConnectionFailure.unreachable("test") }
        let key = answers[line] == nil ? String(line.prefix { $0 != "?" }) : line
        let known = answers[key] ?? [.json(404, #"{"code":"not_found"}"#)]
        if known.count > 1 { answers[key] = Array(known.dropFirst()) }
        return known[0]
    }

    public func send(_ request: URLRequest, body: RequestBody, limit: Int) async throws -> (Data, HTTPURLResponse) {
        let sent = switch body {
        case .none: Data()
        case .json(let data), .bytes(let data): data
        case .file(let url): try Data(contentsOf: url)
        }
        switch try next(request, sent) {
        case .json(let status, let text): return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        case .failure(let failure): throw failure
        case .stream: throw ConnectionFailure.notUnderstood("this is a stream")
        }
    }

    public func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>) {
        func response(_ status: Int) -> HTTPURLResponse { HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)! }
        switch try next(request, Data()) {
        case .json(let status, _): return (response(status), AsyncThrowingStream { $0.finish() })
        case .failure(let failure): throw failure
        case .stream(let pieces):
            return (response(200), AsyncThrowingStream { out in
                for p in pieces { out.yield(Data(p.utf8)) }
                out.finish()
            })
        }
    }
}

public func event(_ id: String, type: String = "asset.discovered") -> String {
    #"data: {"envelope":"cwx.event/1","id":"\#(id)","type":"\#(type)","workspace_id":"w","occurred_at":"2026-12-26T06:42:38Z","actor":{"kind":"system","id":"s"},"subject":{"type":"asset","id":"a"},"data":{}}"#
}
