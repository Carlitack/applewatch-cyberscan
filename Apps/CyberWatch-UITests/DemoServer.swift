import Foundation
import Network

/// Un serveur de labo inventé, sur la boucle locale de la machine de test : il rend les réponses
/// qu'un vrai serveur a données (demo-lab.json), et rien d'autre.
nonisolated final class DemoServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "demo-lab")
    private let answers: [String: Data]
    private var refused: [String] = []

    init(file: URL) throws {
        guard let all = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        answers = try all.mapValues { answer in
            if let page = answer as? String { return Data(page.utf8) }
            return try JSONSerialization.data(withJSONObject: answer)
        }
        let options = NWParameters.tcp
        options.requiredInterfaceType = .loopback
        listener = try NWListener(using: options)
    }

    /// Port choisi par le système.
    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [self] c in
            c.start(queue: queue)
            receive(on: c, Data())
        }
        return try await withCheckedThrowingContinuation { done in
            nonisolated(unsafe) var isDone = false
            listener.stateUpdateHandler = { [self] state in
                guard !isDone else { return }
                switch state {
                case .ready: isDone = true; done.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let e): isDone = true; done.resume(throwing: e)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }
    func stop() { listener.cancel() }
    /// Ce que l'app a demandé et que l'enregistrement n'a pas.
    var unknown: [String] { queue.sync { refused } }

    private func receive(on c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, isComplete, error in
            let all = before + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete || error != nil || all.count > 1 << 20 { c.cancel() } else { receive(on: c, all) }
                return
            }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self).split(separator: "\r\n")
            let length = head.first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
            guard all.count - end.upperBound >= length else {
                if isComplete || error != nil { c.cancel() } else { receive(on: c, all) }
                return
            }
            answer(String(head.first ?? ""), on: c)
        }
    }

    private func answer(_ first: String, on c: NWConnection) {
        let words = first.split(separator: " "), path = words.count > 1 ? words[1].prefix { $0 != "?" } : ""
        let line = "\(words.first ?? "") \(path.hasPrefix("/api/v1") ? path.dropFirst(7) : path)"
        if line.hasSuffix("/event-stream") {
            // Un flux ouvert et muet : l'app se croit reliée.
            c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\nevent: ready\ndata: {}\n\n".utf8), completion: .idempotent)
            return
        }
        let body = answers[line]
        if body == nil { refused.append(line) }
        let content = body ?? Data(#"{"type":"about:blank","title":"Not Found","status":404,"code":"not_found","request_id":"demo"}"#.utf8)
        let head = "HTTP/1.1 \(body == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(line.hasSuffix("/document") ? "text/html" : "application/json")\r\nContent-Length: \(content.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + content, contentContext: .finalMessage, completion: .contentProcessed { _ in c.cancel() })
    }
}
