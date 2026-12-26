import LabClient
import LabCore
import Foundation
import Synchronization
import Testing
import LabTestServer
@testable import LabEngine

final class Safe: SecretStore {
    private let values = Mutex<[String: String]>([:])
    init(_ start: [String: String] = [:]) { values.withLock { $0 = start } }
    func read(_ name: String) -> String? { values.withLock { $0[name] } }
    func write(_ value: String, for name: String) { values.withLock { $0[name] = value } }
    func delete(_ name: String) { values.withLock { $0[name] = nil } }
}

@MainActor @Suite struct LabModelTests {
    let server = LabTestServer(), safe = Safe(), store = MemoryStore()
    let mark = String(repeating: "ab", count: 32)

    private func model() -> LabModel { LabModel(secrets: safe, store: store, connect: { [server] _ in server }) }
    private func address() throws -> Server { try Server(address: "https://nas", authority: mark) }

    private func prepare(role: String = "owner") async {
        let user = #"{"id":"u","username":"ana","display_name":"Ana","is_admin":true,"disabled":false}"#
        await server.on("GET /health/live", .json(200, #"{"status":"live"}"#))
        await server.on("POST /sessions", .json(201, #"{"token":"t1","expires_at":"2027-01-26T06:42:38Z","user":\#(user)}"#))
        await server.on("DELETE /sessions/current", .json(204, ""))
        await server.on("GET /sessions/current", .json(200, #"{"user":\#(user),"expires_at":"2027-01-26T06:42:38Z","memberships":[{"workspace_id":"w","user_id":"u","username":"ana","role":"\#(role)"}]}"#))
        await server.on("GET /workspaces", .json(200, #"{"items":[{"id":"w","slug":"labo","name":"Labo","allow_self_approval":true,"allow_remote_ai":false,"created_at":"2026-12-26T06:42:38Z"}],"next_cursor":null}"#))
        for list in ["members", "agents", "assets", "automations", "operations", "findings"] { await server.on("GET /workspaces/w/\(list)", .json(200, #"{"items":[],"next_cursor":null}"#)) }
        let zero = #""info":0,"low":0,"medium":0,"high":0,"critical":0"#
        await server.on("GET /workspaces/w/summary", .json(200, #"{"computed_at":"2026-12-26T06:42:38Z","assets_by_level":{"not_assessed":0,"none":2,"low":0,"medium":0,"high":1,"critical":0},"urgent":[],"open_findings":{\#(zero)},"to_review":4,"new_findings":[],"agents":{"online":1,"offline":0},"operations":{"awaiting_approval":0,"active":0},"paused_automations":0}"#))
        await server.on("POST /workspaces/w/emergency-stop", .json(200, #"{"cancelled":2,"cancelling":1,"paused":1}"#))
        await server.on("GET /workspaces/w/event-stream", .stream([]))
    }

    private func ready(role: String = "owner") async throws -> LabModel {
        await prepare(role: role)
        let m = model()
        try await m.pair(with: address())
        try await m.signIn(username: "ana", password: "p", device: "")
        return m
    }

    @Test func pairsThenSignsIn() async throws {
        await prepare()
        let m = model()
        #expect(m.phase == .unpaired)
        try await m.pair(with: address())
        #expect(m.phase == .signedOut)
        try await m.signIn(username: "ana", password: "p", device: "")
        #expect(m.phase == .ready)
        #expect(m.workspace?.name == "Labo")
        #expect(m.may(.own))
        #expect(safe.read("token") == "t1")
        // The password is not kept anywhere.
        #expect(safe.read("password") == nil)
        #expect(model().phase == .ready)
    }

    @Test(arguments: [LabTestServer.Answer.failure(.untrusted), .failure(.unreachable("")), .json(200, "<html>"), .json(404, "")])
    func refusesAnotherServer(answer: LabTestServer.Answer) async throws {
        await prepare()
        await server.on("GET /health/live", answer)
        let m = model()
        await #expect(throws: (any Error).self) { try await m.pair(with: address()) }
        #expect(m.phase == .unpaired)
        #expect(safe.read("server") == nil)
    }

    @Test func rolesHideButtons() async throws {
        let m = try await ready(role: "analyst")
        #expect(m.may(.analyse))
        #expect(!m.may(.operate))
        #expect(!m.may(.own))
    }

    @Test func signingOutErasesThePhone() async throws {
        let m = try await ready()
        await server.down()
        #expect(try await m.keep(Data("x".utf8), named: "a", note: "", collectedAt: Date()) == false)
        #expect(m.waiting.count == 1)
        await m.signOut()
        #expect(m.phase == .signedOut)
        #expect(m.message != nil) // The server could not close the session.
        #expect(safe.read("token") == nil)
        #expect(await store.uploads().isEmpty)
        #expect(await store.kept("/sessions/current?") == nil)
        #expect(safe.read("server") != nil)
    }

    @Test func anEndedSessionAsksToSignIn() async throws {
        let m = try await ready()
        await server.on("GET /workspaces/w/summary", .json(401, #"{"code":"unauthenticated"}"#))
        let summary = Loader<Summary>()
        await summary.load(m.api?.summary, from: m)
        #expect(m.phase == .signedOut)
        #expect(safe.read("token") == nil)
    }

    @Test func aScreenWithoutTheServer() async throws {
        let m = try await ready(), summary = Loader<Summary>()
        await summary.load(m.api?.summary, from: m)
        #expect(summary.value?.toReview == 4)
        await server.down()
        let later = Loader<Summary>()
        await later.load(m.api?.summary, from: m)
        #expect(later.value?.toReview == 4)
        #expect(later.isOld)
        #expect(later.problem == nil)
        let other = Loader<Network>()
        await other.load(m.api?.network, from: m)
        #expect(other.value == nil)
        #expect(other.problem != nil)
    }

    @Test func anActionKeepsItsKeyAfterACut() async throws {
        let m = try await ready(), action = Action()
        var keys: [UUID] = []
        func attempt(_ failure: (any Error)?) async { await action.run(m) { _, _, key in keys.append(key); if let failure { throw failure } } }
        await attempt(ConnectionFailure.unreachable(""))
        await attempt(nil)
        await attempt(ConnectionFailure.unreachable(""))
        #expect(action.problem != nil)
        #expect(keys[0] == keys[1])
        #expect(keys[1] != keys[2])
    }

    // MARK: Watch

    private func ask(_ m: LabModel, _ request: WristRequest) async throws -> WristReply {
        guard case .reply(let reply) = await m.handle(.request(request)) else { throw CancellationError() }
        return reply
    }

    @Test func theWatchStopsEverythingOnce() async throws {
        let m = try await ready(), request = WristRequest(action: .emergencyStop)
        let first = try await ask(m, request), second = try await ask(m, request)
        #expect(first.done)
        #expect(first.text == "Tout est arrêté : 3 opération(s), 1 règle(s) en pause.")
        #expect(first.snapshot?.workspace == "Labo")
        #expect(second.text == first.text)
        #expect(await server.lines().count { $0.hasPrefix("POST /workspaces/w/emergency-stop") } == 1)
        let body = await server.asked.first { $0.line.hasSuffix("emergency-stop") }?.body
        #expect(body == Data(#"{"reason":"Arrêt d’urgence depuis l’Apple Watch"}"#.utf8))
    }

    @Test func theWatchWakesTheApp() async throws {
        _ = try await ready()
        let woken = model()
        #expect(woken.workspace == nil)
        let reply = try await ask(woken, WristRequest(action: .refresh))
        #expect(reply.snapshot?.levels[.high] == 1)
    }

    @Test func theWatchWithoutTheServer() async throws {
        let m = try await ready()
        _ = await m.snapshot()
        await server.down()
        let stop = try await ask(m, WristRequest(action: .emergencyStop))
        #expect(!stop.done)
        let look = try await ask(m, WristRequest(action: .refresh))
        #expect(look.snapshot?.isOld == true)
    }

    @Test func theWatchWhenNobodySignedIn() async throws {
        let reply = try await ask(model(), WristRequest(action: .emergencyStop))
        #expect(!reply.done)
        #expect(await server.lines().isEmpty)
    }

    @Test func aSweepOfTheWatchWaitsForTheServer() async throws {
        let m = try await ready()
        await server.down()
        let sweep = BluetoothSweep(devices: [], recorder: "Apple Watch", at: Date(timeIntervalSince1970: 0))
        #expect(await m.handle(.sweep(sweep)) == nil)
        #expect(m.waiting.map(\.name) == ["ble-1970-01-01T000000Z.json"])
    }
}
