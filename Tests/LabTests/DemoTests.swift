import Foundation
import LabCore
import LabTestServer
import Testing
@testable import LabClient

/// What a real server answered about an invented lab. The tests of the app that
/// open every screen use the same file.
@Suite struct DemoTests {
    private let server = LabTestServer()

    private func answers() async throws -> [String: JSONValue] {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Apps/CyberWatch-UITests/demo-lab.json").standardized
        let all = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: file))
        for (line, answer) in all { await server.on(line, .json(200, String(decoding: try JSONEncoder().encode(answer), as: UTF8.self))) }
        return all
    }

    @Test func everyAnswerIsUnderstood() async throws {
        let all = try await answers()
        let client = Client(server: try Server(address: "http://localhost:1", authority: nil), transport: server, store: MemoryStore(), token: "demonstration")
        _ = try await client.call(API.live)
        #expect(try await client.call(API.signIn(username: "owner", password: "x", device: "x")).token == "demonstration")
        #expect(try await client.call(API.session).memberships.first?.role == .owner)
        _ = try await client.call(API.sessions)
        _ = try await client.call(API.capabilities)
        _ = try await client.call(API.feeds)
        let w = try #require(try await client.call(API.workspaces).items.first), api = WorkspaceAPI(id: w.id)
        #expect(try await client.call(api.summary).openFindings.critical + client.call(api.summary).openFindings.high > 0)
        _ = try await client.call(api.risks)
        _ = try await client.call(api.events)
        _ = try await client.call(api.members)
        _ = try await client.call(api.network)
        _ = try await client.call(api.providers)
        _ = try await client.call(api.history)
        #expect(try await client.call(api.indicators).items.count == 1)
        #expect(try await client.call(api.automations).items.count == 1)
        #expect(try await client.call(api.findings()).items.isEmpty == false)

        /// The page of one thing, for those that the file has.
        func one(_ list: String) throws -> String {
            let start = "GET /workspaces/\(w.id)/\(list)/"
            return try #require(all.keys.first { $0.hasPrefix(start) && !$0.dropFirst(start.count).contains("/") }.map { String($0.dropFirst(start.count)) })
        }
        let asset = try one("assets"), evidence = try one("evidence"), operation = try one("operations"), report = try #require(try await client.call(api.reports).items.first)
        #expect(try await client.call(api.assets()).items.count == 3)
        _ = try await client.call(api.asset(asset))
        _ = try await client.call(api.risk(of: asset))
        #expect(try await client.call(api.vulnerabilities(of: asset)).items.count == 1)
        _ = try await client.call(api.baseline(of: asset))
        #expect(try await client.call(api.observations(of: asset)).items.isEmpty == false)
        _ = try await client.call(api.finding(one("findings")))
        _ = try await client.call(api.scopes)
        _ = try await client.call(api.scope(one("scopes")))
        _ = try await client.call(api.agents)
        _ = try await client.call(api.agent(one("agents")))
        #expect(try await client.call(api.operations()).items.contains { $0.state == .awaitingApproval })
        #expect(try await client.call(api.operation(operation)).state == .awaitingApproval)
        _ = try await client.call(api.runs(of: operation))
        #expect(try await client.call(api.evidence()).items.count == 2)
        _ = try await client.call(api.evidence(id: evidence))
        _ = try await client.call(api.custody(of: evidence))
        _ = try await client.call(api.analysis(of: evidence))
        _ = try await client.call(api.analyses())
        #expect(try await client.call(api.analysis(one("ai/analyses"))).result != nil)
        #expect(try await client.call(api.document(of: report.id)).isEmpty == false)
        #expect(try await client.call(api.emergencyStop(reason: "x")).cancelled == 1)
        // Nothing in the file is left without a reader.
        let read = Set(await server.lines().map { String($0.prefix { $0 != "?" }) })
        #expect(Set(all.keys).subtracting(read).isEmpty)
    }
}
