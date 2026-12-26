import LabCore
import Foundation
import Testing
import LabTestServer
@testable import LabClient

@Suite struct ClientTests {
    let server = LabTestServer(), store = MemoryStore()
    let api = WorkspaceAPI(id: "w")
    var client: Client { get throws { Client(server: try Server(address: "https://nas", authority: nil), transport: server, store: store, token: "secret") } }

    private let page = #"{"items":[{"workspace_id":"w","user_id":"u","username":"ana","role":"owner"}],"next_cursor":null}"#
    private func upload(_ name: String = "a.json", at seconds: Double = 0) -> PendingUpload {
        PendingUpload(workspace: "w", name: name, note: "", collectedAt: Date(timeIntervalSince1970: seconds), content: Data("x".utf8))
    }
    private let stored = #"{"id":"e","name":"a.json","note":"","collected_at":null,"asset_id":null,"operation_id":null,"sha256":"0","format":"other","size":1,"added_by":"u","added_at":"2026-12-26T06:42:38Z","watched_by":"","verification":null,"analysed_at":null,"destruction":null}"#

    @Test func whatIsSent() async throws {
        await server.on("GET /workspaces/w/members", .json(200, page))
        #expect(try await client.call(api.members).items.map(\.username) == ["ana"])
        _ = try? await client.call(API.techniques("a+b & c=d é"))
        _ = try? await client.call(WorkspaceAPI(id: "../users?x").asset("a/b"))
        let asked = await server.asked
        #expect(asked[0].headers["authorization"] == "Bearer secret")
        #expect(asked[0].headers["idempotency-key"] == nil)
        #expect(asked[1].line == "GET /attack/techniques?limit=50&q=a%2Bb%20%26%20c%3Dd%20%C3%A9")
        #expect(asked[2].line == "GET /workspaces/..%2Fusers%3Fx/assets/a%2Fb")
    }

    @Test func refusalsHaveWords() async throws {
        await server.on("GET /feeds", .json(403, #"{"type":"about:blank","title":"Forbidden","status":403,"code":"permission_denied","request_id":"r"}"#),
                        .json(422, #"{"type":"t","title":"t","status":422,"code":"invalid_input","request_id":"r","errors":[{"pointer":"/limits/max","code":"too_long","detail":"at most 9"},{"pointer":"/name","code":"odd","detail":"is odd"}]}"#),
                        .json(502, "<html>"))
        var said: [String] = []
        for _ in 0..<3 { do { _ = try await client.call(API.feeds) } catch { said.append(error.localizedDescription) } }
        #expect(said == ["Le rôle de ce compte dans cet espace ne le permet pas.", "limits › max : Trop long.\nname : is odd", "Refusé par le serveur (http_502)."])
    }

    @Test func readsWithoutTheServer() async throws {
        await server.on("GET /workspaces/w/members", .json(200, page))
        #expect(try await client.read(api.members).isOld == false)
        await server.down()
        let old = try await client.read(api.members)
        #expect(old.isOld)
        #expect(old.value.items.count == 1)
        await #expect(throws: ConnectionFailure.self) { try await client.read(api.agents) }
        await #expect(throws: ConnectionFailure.self) { try await client.call(api.members) }
    }

    @Test func anOldAnswerHidesNoRefusal() async throws {
        await server.on("GET /workspaces/w/members", .json(200, page), .json(403, #"{"code":"permission_denied"}"#), .failure(.untrusted))
        _ = try await client.read(api.members)
        await #expect(throws: Refusal.self) { try await client.read(api.members) }
        await #expect(throws: ConnectionFailure.untrusted) { try await client.read(api.members) }
    }

    @Test func anActionIsNotKept() async throws {
        await server.on("POST /workspaces/w/audit-verifications", .json(200, #"{"valid":true,"events":1,"head":"0","detail":""}"#))
        _ = try await client.read(api.checkHistory(nil))
        await server.down()
        await #expect(throws: ConnectionFailure.self) { try await client.read(api.checkHistory(nil)) }
    }

    @Test func theHistoryIsComparedWithTheLastTime() async throws {
        await server.on("POST /workspaces/w/audit-verifications", .json(200, #"{"valid":true,"events":7,"head":"aa","detail":""}"#),
                        .json(200, #"{"valid":false,"events":5,"head":"bb","detail":"the history ends at event 5"}"#), .json(200, #"{"valid":true,"events":9,"head":"cc","detail":""}"#))
        #expect(try await client.checkHistory(of: api).valid)
        #expect(try await client.checkHistory(of: api).valid == false)
        #expect(try await client.checkHistory(of: api).valid)
        let sent = await server.asked.map { $0.body.isEmpty ? nil : try? Wire.decoder.decode(NotedHistory.self, from: $0.body) }
        // What was wrong replaces nothing.
        #expect(sent == [nil, NotedHistory(events: 7, head: "aa"), NotedHistory(events: 7, head: "aa")])
    }

    @Test func aFileWaitsForTheServer() async throws {
        await server.down()
        let file = upload()
        #expect(try await client.upload(file) == nil)
        #expect(try await client.sendWaiting() == 0)
        #expect(await store.uploads() == [file])
        await server.down(false)
        await server.on("POST /workspaces/w/evidence", .json(201, stored))
        #expect(try await client.sendWaiting() == 1)
        #expect(await store.uploads().isEmpty)
        let last = try #require(await server.asked.last)
        #expect(last.line == "POST /workspaces/w/evidence?collected_at=1970-01-01T00%3A00%3A00.000Z&name=a.json")
        #expect(last.headers["idempotency-key"] == file.id.uuidString.lowercased())
        #expect(last.headers["content-type"] == "application/octet-stream")
        #expect(last.body == Data("x".utf8))
    }

    @Test func aRefusedFileIsNotLost() async throws {
        await store.save(upload("1"))
        await store.save(upload("2", at: 1))
        await server.on("POST /workspaces/w/evidence", .json(409, #"{"code":"quota_exceeded"}"#), .json(409, #"{"code":"already_stored"}"#))
        #expect(try await client.sendWaiting() == 1)
        #expect(await store.uploads().map(\.name) == ["1"])
        #expect(await store.uploads().first?.refusal == "Le coffre est plein.")
        // It does not try for ever: the person decides.
        #expect(try await client.sendWaiting() == 0)
        #expect(await server.asked.count == 2)
    }

    @Test func aDeadSessionKeepsTheFiles() async throws {
        await store.save(upload())
        await server.on("POST /workspaces/w/evidence", .json(401, #"{"code":"unauthenticated"}"#))
        await #expect(throws: Refusal.self) { try await client.sendWaiting() }
        #expect(await store.uploads().first?.refusal == nil)
    }

    @Test func followsEventsAfterACut() async throws {
        await server.on("GET /workspaces/w/event-stream", .stream(["id: 4\nevent: ready\nda", "ta: {}\n\n: still here\n\nid: 5\n\(event("é1"))\n\n"]),
                        .stream(["event: ready\ndata: {}\n\nid: 6\n\(event("2"))\n\nid: 7\ndata: not json\n\n"]), .json(401, "{}"))
        var seen: [String] = []
        for await live in try client.live(api, pause: { _ in }) {
            switch live {
            case .connected: seen.append("connected")
            case .event(let e): seen.append(e.id)
            case .lost: seen.append("lost")
            case .signedOut: seen.append("out")
            }
        }
        #expect(seen == ["connected", "é1", "lost", "connected", "2", "lost", "out"])
        #expect(await server.asked.map { $0.headers["last-event-id"] } == [nil, "5", "7"])
    }

    @Test func cutsBetweenBytes() throws {
        var parser = EventParser(), out: [EventParser.Message] = []
        for byte in Data("id: 1\r\ndata: é\r\ndata: b\r\n\r\ndata\n\nretry: 3\ndata:x\n\n".utf8) { out += try parser.feed(Data([byte])) }
        #expect(out == [.init(id: "1", data: "é\nb"), .init(data: "x")])
    }

    @Test func aLineWithoutAnEnd() {
        #expect(throws: EventParser.TooLong.self) {
            var parser = EventParser()
            for _ in 0..<20 { _ = try parser.feed(Data(repeating: 97, count: 1 << 16)) }
        }
    }

    private struct Parrot: DeviceModel {
        var name = "parrot"
        var obstacle: String? { nil }
        func answer(system: String, user: String, schema: [String: JSONValue]) async throws -> String { "\(system)|\(user)|\(schema.count)" }
    }

    @Test func theModelOfThePhone() async throws {
        let analysis = #"{"id":"n","task":"explain_finding","subject":{"type":"finding","id":"f"},"language":"fr","provider":"device","location":"device","model":"","answered_by":"","state":"awaiting_device","requested_by":"u","requested_at":"2026-12-26T06:42:38Z","consent":null,"started_at":null,"finished_at":null,"prompt_version":"1","prompt_sha256":"0","removed_secrets":0,"omitted_items":0,"input_tokens":0,"output_tokens":0,"sources":[],"result":null,"warnings":[],"error":null}"#
        await server.on("GET /workspaces/w/ai/analyses/n/prompt", .json(200, #"{"sha256":"0","system":"rules","user":"data","schema":{"type":"object"},"aliases":{}}"#))
        await server.on("PUT /workspaces/w/ai/analyses/n/answer", .json(200, analysis))
        let a = try Wire.decoder.decode(AiAnalysis.self, from: Data(analysis.utf8))
        _ = try await client.answer(a, in: api, with: Parrot())
        #expect(await String(decoding: server.asked.last!.body, as: UTF8.self) == #"{"model":"parrot","text":"rules|data|1"}"#)
    }

    @Test func realNames() { #expect(reveal("HOST_12 and HOST_1", ["HOST_1": "nas", "HOST_12": "pi"]) == "pi and nas") }
}
