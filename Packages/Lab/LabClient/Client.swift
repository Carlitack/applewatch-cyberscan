import LabCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The server answered no.
public struct Refusal: LocalizedError, Sendable, Hashable {
    public var code: String
    public var status: Int
    /// What the server said, in English, for what this version does not know.
    public var detail: String
    public var fields: [Problem.Error]
    public var requestId: String

    init(_ status: Int, _ body: Data) {
        struct Said: Decodable { var code, detail, request_id: String?, errors: [Problem.Error]? }
        let p = try? Wire.decoder.decode(Said.self, from: body)
        code = p?.code ?? "http_\(status)"
        self.status = status
        detail = p?.detail ?? ""
        fields = p?.errors ?? []
        requestId = p?.request_id ?? ""
    }

    /// The one that the live stream says without words.
    public init(ended: Void) { self.init(401, Data()) }

    public var errorDescription: String? {
        if let known = French.word(.problem, code) { return known }
        if !fields.isEmpty {
            return fields.map { "\($0.pointer.drop { $0 == "/" }.replacingOccurrences(of: "/", with: " › ")) : \(French.word(.problem, $0.code) ?? $0.detail)" }
                .joined(separator: "\n")
        }
        return detail.isEmpty ? "Refusé par le serveur (\(code))." : detail
    }

    /// The session ended: the person signs in again.
    public var isSignedOut: Bool { status == 401 && code != "invalid_credentials" }
}

/// An answer, and when the server gave it.
public struct Reading<Value: Sendable>: Sendable {
    public var value: Value
    public var at: Date
    /// The server could not be reached: this is an answer that was kept.
    public var isOld: Bool
}

/// A file that waits for the server.
public struct PendingUpload: Codable, Sendable, Hashable, Identifiable {
    /// The key that makes the server store it once.
    public var id: UUID
    public var workspace: String
    public var name: String
    public var note: String
    public var collectedAt: Date
    public var content: Data
    /// Why the server refused it, when it did.
    public var refusal: String?

    public init(id: UUID = UUID(), workspace: String, name: String, note: String, collectedAt: Date, content: Data, refusal: String? = nil) {
        self.id = id
        self.workspace = workspace
        self.name = name
        self.note = note
        self.collectedAt = collectedAt
        self.content = content
        self.refusal = refusal
    }
}

/// What the phone keeps to work without the server.
public protocol LocalStore: Sendable {
    func keep(_ data: Data, at: Date, for key: String) async
    func kept(_ key: String) async -> (data: Data, at: Date)?
    func save(_ upload: PendingUpload) async throws
    func uploads() async -> [PendingUpload]
    func remove(upload id: UUID) async throws
    /// Everything, when the person signs out.
    func erase() async throws
}

public actor MemoryStore: LocalStore {
    private var answers: [String: (data: Data, at: Date)] = [:]
    private var waiting: [UUID: PendingUpload] = [:]

    public init() {}
    public func keep(_ data: Data, at: Date, for key: String) { answers[key] = (data, at) }
    public func kept(_ key: String) -> (data: Data, at: Date)? { answers[key] }
    public func save(_ upload: PendingUpload) { waiting[upload.id] = upload }
    public func uploads() -> [PendingUpload] { waiting.values.sorted { $0.collectedAt < $1.collectedAt } }
    public func remove(upload id: UUID) { waiting[id] = nil }
    public func erase() { answers = [:]; waiting = [:] }
}

/// Speaks to one server for one person.
public struct Client: Sendable {
    public let server: Server
    let transport: any Transport
    let store: any LocalStore
    let token: String?
    /// The biggest answer that is kept for later.
    static let keepable = 2 << 20

    public init(server: Server, transport: any Transport, store: any LocalStore, token: String?) {
        self.server = server
        self.transport = transport
        self.store = store
        self.token = token
    }

    /// Asks the server. `key` is the same when a person tries the same thing again.
    public func call<A>(_ e: Endpoint<A>, key: UUID = UUID()) async throws -> A {
        try e.decode(await answer(e, key: key))
    }

    private func answer<A>(_ e: Endpoint<A>, key: UUID) async throws -> Data {
        var request = try self.request(e.method, e.path, query: e.query)
        if e.isOnce { request.setValue(key.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key") }
        switch e.body {
        case .none: break
        case .json: request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        case .file, .bytes: request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await transport.send(request, body: e.body, limit: e.limit)
        guard (200..<300).contains(response.statusCode) else { throw Refusal(response.statusCode, data) }
        return data
    }

    private func request(_ method: String, _ path: String, query: [String: String] = [:]) throws -> URLRequest {
        var parts = URLComponents(url: server.url, resolvingAgainstBaseURL: false)
        parts?.percentEncodedPath = "/api/v1" + path
        if !query.isEmpty {
            // URLComponents leaves "+" as it is, and servers read it as a space.
            parts?.percentEncodedQuery = query.sorted { $0.key < $1.key }.map { "\($0.key)=\(API.escaped($0.value))" }.joined(separator: "&")
        }
        guard let url = parts?.url else { throw ConnectionFailure.notUnderstood("adresse invalide") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 20 // Without a byte. The watch gives up a little later.
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return r
    }

    /// Reads something, and falls back on the last answer when the server is out
    /// of reach. A refusal is never hidden by an old answer.
    public func read<A>(_ e: Endpoint<A>) async throws -> Reading<A> {
        do {
            let data = try await answer(e, key: UUID()), now = Date()
            let value = try e.decode(data)
            if e.isReading, data.count <= Self.keepable { await store.keep(data, at: now, for: e.key) }
            return Reading(value: value, at: now, isOld: false)
        } catch let failure as ConnectionFailure {
            guard case .unreachable = failure, let old = await kept(e) else { throw failure }
            return old
        }
    }

    /// The last answer, to show something while the server is asked.
    public func kept<A>(_ e: Endpoint<A>) async -> Reading<A>? {
        guard e.isReading, let old = await store.kept(e.key), let value = try? e.decode(old.data) else { return nil }
        return Reading(value: value, at: old.at, isOld: true)
    }

    /// Checks the whole history, and that it still holds what this phone saw the
    /// last time. Removing the latest events breaks no link: only a copy kept
    /// elsewhere shows it.
    public func checkHistory(of api: WorkspaceAPI) async throws -> HistoryCheck {
        let key = "history " + api.id
        let noted = await store.kept(key).flatMap { try? Wire.decoder.decode(NotedHistory.self, from: $0.data) }
        let check = try await call(api.checkHistory(noted))
        if check.valid, let mark = try? Wire.encoder.encode(NotedHistory(events: check.events, head: check.head)) {
            // The store forgets its oldest answers, and never this one.
            await store.keep(mark, at: .distantFuture, for: key)
        }
        return check
    }

    // MARK: Files that wait

    /// Stores a file in the vault of the workspace, now or when the server comes
    /// back. Nothing else waits: an order that arrives late can do harm.
    /// Returns nil when it waits.
    @discardableResult
    public func upload(_ upload: PendingUpload) async throws -> Evidence? {
        do { return try await send(upload) } catch let failure as ConnectionFailure {
            guard case .unreachable = failure else { throw failure }
            try await store.save(upload)
            return nil
        }
    }

    private func send(_ u: PendingUpload) async throws -> Evidence {
        try await call(WorkspaceAPI(id: u.workspace).add(evidence: u.name, note: u.note, collectedAt: u.collectedAt, body: .bytes(u.content)), key: u.id)
    }

    /// Sends what waits. Returns how many files were stored.
    @discardableResult
    public func sendWaiting() async throws -> Int {
        var sent = 0
        for var u in await store.uploads() where u.refusal == nil {
            do {
                _ = try await send(u)
            } catch let refusal as Refusal where refusal.code == "already_stored" {
                // The vault has the same bytes: nothing is lost.
            } catch let refusal as Refusal where !refusal.isSignedOut && refusal.status < 500 && refusal.status != 429 {
                u.refusal = refusal.localizedDescription
                try await store.save(u)
                continue
            } catch is ConnectionFailure {
                return sent
            }
            try await store.remove(upload: u.id)
            sent += 1
        }
        return sent
    }

    // MARK: Live events

    public enum Live: Sendable {
        case connected
        case event(Event)
        /// The link is cut. It comes back by itself.
        case lost
        case signedOut
    }

    /// The events of a workspace, for as long as somebody listens. After a cut,
    /// the server sends what was missed.
    public func live(_ workspace: WorkspaceAPI, pause: @escaping @Sendable (Int) async throws -> Void = Client.wait) -> AsyncStream<Live> {
        AsyncStream { out in
            let listening = Task {
                var last: String?, failures = 0
                while !Task.isCancelled {
                    do {
                        var request = try self.request("GET", workspace.stream)
                        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        request.timeoutInterval = 45 // The server says something every 20 seconds.
                        if let last { request.setValue(last, forHTTPHeaderField: "Last-Event-ID") }
                        let (response, pieces) = try await transport.open(request)
                        if response.statusCode == 401 {
                            out.yield(.signedOut)
                            break
                        }
                        guard response.statusCode == 200 else { throw Refusal(response.statusCode, Data()) }
                        var parser = EventParser()
                        for try await piece in pieces {
                            for message in try parser.feed(piece) {
                                if let id = message.id { last = id }
                                if message.name == "ready" {
                                    failures = 0
                                    out.yield(.connected)
                                } else if message.name == nil, let event = try? Wire.decoder.decode(Event.self, from: Data(message.data.utf8)) {
                                    out.yield(.event(event))
                                }
                            }
                        }
                    } catch is CancellationError { break } catch {}
                    out.yield(.lost)
                    failures += 1
                    do { try await pause(failures) } catch { break }
                }
                out.finish()
            }
            out.onTermination = { _ in listening.cancel() }
        }
    }

    public static func wait(_ failures: Int) async throws {
        try await Task.sleep(for: .seconds(min(30, 1 << min(failures - 1, 5))))
    }
}

/// Reads the lines of `text/event-stream`.
struct EventParser {
    struct Message: Equatable {
        var id: String?
        var name: String?
        var data = ""
    }
    struct TooLong: Error {}

    private var buffer = Data()
    private var current = Message()

    mutating func feed(_ piece: Data) throws -> [Message] {
        buffer.append(piece)
        var out: [Message] = []
        while let end = buffer.firstIndex(of: 10) {
            var line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
            buffer = Data(buffer[buffer.index(after: end)...])
            if line.hasSuffix("\r") { line.removeLast() }
            if line.isEmpty {
                if !current.data.isEmpty { out.append(current) }
                current = Message()
                continue
            }
            if line.hasPrefix(":") { continue } // The server says that it is still there.
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            var value = parts.count > 1 ? parts[1] : ""
            if value.first == " " { value = value.dropFirst() }
            switch parts[0] {
            case "id": current.id = String(value)
            case "event": current.name = String(value)
            case "data": current.data += (current.data.isEmpty ? "" : "\n") + value
            default: break
            }
        }
        if buffer.count > 1 << 20 { throw TooLong() }
        return out
    }
}
