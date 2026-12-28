import LabClient
import LabCore
import Foundation
import Testing
import LabTestServer
@testable import LabEngine

/// The one button that prepares a lab: what it asks the server, and what it leaves alone.
@MainActor @Suite struct AutoSetupTests {
    let server = LabTestServer()
    private let six = AutoSetup.readings
    private let day = 86400.0

    // MARK: An invented lab

    private func json(_ value: some Encodable) throws -> String { String(decoding: try Wire.encoder.encode(value), as: UTF8.self) }
    private func page(_ items: [some Codable & Sendable]) throws -> LabTestServer.Answer { .json(200, try json(Page(items: items))) }

    private func agent(_ name: String, _ capabilities: [Capability]? = nil, state: Agent.State = .online) -> Agent {
        Agent(id: "agent-\(name)", assetId: "asset-\(name)", name: name, os: "linux", arch: "amd64", version: "1", capabilities: capabilities ?? six, state: state,
              queuedResults: 0, droppedResults: 0, enrolledAt: Date(), lastSeenAt: Date(), certificateExpiresAt: Date().addingTimeInterval(90 * day))
    }
    private func scope(_ id: String, _ name: String, _ machines: [String], days: Double = 60, capabilities: [Capability]? = nil, revoked: Bool = false) -> Scope {
        Scope(name: name, authorizationReference: "Écrit avant", mode: .readOnly, targets: machines.map { Target(kind: .asset, value: "asset-\($0)") }, exclusions: [],
              capabilities: capabilities ?? six, limits: Limits(maxRuntimeSeconds: 900, maxTargets: 16, maxRequestsPerMinute: 60),
              notBefore: Date().addingTimeInterval(-day), expiresAt: Date().addingTimeInterval(days * day), id: id, version: 1, revoked: revoked, createdBy: "u", createdAt: Date())
    }
    private func operation(_ id: String, _ state: OperationState) -> SecurityOperation {
        SecurityOperation(id: id, scopeId: "s", scopeVersion: 1, requestedBy: Principal(kind: .human, id: "u"), purpose: "Relevé", tasks: [],
                          limits: Limits(maxRuntimeSeconds: 900, maxTargets: 16, maxRequestsPerMinute: 60), state: state, digest: "d", expiresAt: Date(), createdAt: Date())
    }
    private func rule(_ id: String, _ name: String, _ machine: String, scope: String, enabled: Bool = true, capabilities: [Capability]? = nil) -> Automation {
        Automation(id: id, name: name, enabled: enabled, trigger: AutomationTrigger(on: .schedule, everyHours: 24),
                   action: AutomationAction(scopeId: scope, purpose: "x", tasks: (capabilities ?? six).map { AutomationTask(capability: $0, assetId: "asset-\(machine)") },
                                            limits: Limits(maxRuntimeSeconds: 900, maxTargets: 16, maxRequestsPerMinute: 60), expiresAfterHours: 12),
                   author: "u", createdAt: Date(), updatedAt: Date())
    }

    private func lab(_ agents: [Agent], _ scopes: [Scope] = [], _ rules: [Automation] = []) async throws -> (LabModel, AutoSetup) {
        let user = #"{"id":"u","username":"ana","display_name":"Ana","is_admin":true,"disabled":false}"#
        await server.on("GET /health/live", .json(200, #"{"status":"live"}"#))
        await server.on("POST /sessions", .json(201, #"{"token":"t","expires_at":"2037-01-26T06:42:38Z","user":\#(user)}"#))
        await server.on("GET /sessions/current", .json(200, #"{"user":\#(user),"expires_at":"2037-01-26T06:42:38Z","memberships":[{"workspace_id":"w","user_id":"u","username":"ana","role":"owner"}]}"#))
        await server.on("GET /workspaces", .json(200, #"{"items":[{"id":"w","slug":"labo","name":"Labo","allow_self_approval":false,"allow_remote_ai":false,"created_at":"2026-12-26T06:42:38Z"}],"next_cursor":null}"#))
        for list in ["members", "assets", "findings"] { await server.on("GET /workspaces/w/\(list)", .json(200, #"{"items":[],"next_cursor":null}"#)) }
        await server.on("GET /workspaces/w/event-stream", .stream([]))
        await server.on("GET /workspaces/w/agents", try page(agents))
        await server.on("GET /workspaces/w/scopes", try page(scopes))
        await server.on("GET /workspaces/w/automations", try page(rules))
        await server.on("POST /workspaces/w/scopes", .json(201, try json(scope("new", "Mes machines", agents.map(\.name)))))
        await server.on("POST /workspaces/w/operations", .json(201, try json(operation("o", .running))))
        await server.on("GET /workspaces/w/operations/o", .json(200, try json(operation("o", .running))), .json(200, try json(operation("o", .completed))))
        await server.on("POST /workspaces/w/automations", .json(201, try json(rule("r", "x", "pc", scope: "new"))))
        let model = LabModel(secrets: Safe(), store: MemoryStore(), connect: { [server] _ in server })
        try await model.pair(with: Server(address: "https://nas", authority: String(repeating: "ab", count: 32)))
        try await model.signIn(username: "ana", password: "p", device: "")
        let setup = AutoSetup(model, pace: .milliseconds(1))
        await setup.refresh()
        return (model, setup)
    }

    private func sent<T: Decodable>(_ line: String, as type: T.Type = T.self) async throws -> [T] {
        try await server.asked.filter { $0.line == line }.map { try Wire.decoder.decode(T.self, from: $0.body) }
    }
    private func written() async -> [String] { await server.lines().filter { !$0.hasPrefix("GET") && !$0.contains("/sessions") } }

    // MARK: What is missing

    @Test func aNewMachineNeedsEverything() async throws {
        let (_, setup) = try await lab([agent("pc")])
        #expect(setup.isKnown)
        #expect(setup.machines.map(\.isAllowed) == [false])
        #expect(setup.missing.map(\.agent.name) == ["pc"])
    }

    @Test func whatAPersonPreparedByHandIsEnough() async throws {
        let (_, setup) = try await lab([agent("pc")], [scope("s", "Mon PC", ["pc"])], [rule("r", "Chaque nuit", "pc", scope: "s")])
        #expect(setup.missing.isEmpty)
        #expect(setup.machines.first?.allowedUntil != nil)
    }

    @Test func whatNoLongerHoldsDoesNotCount() async throws {
        let late = scope("late", "Mon PC", ["pc"], days: -0.5), gone = scope("gone", "Mon PC", ["pc"], revoked: true), other = scope("other", "Ailleurs", ["nas"])
        let narrow = scope("narrow", "Mon PC", ["pc"], capabilities: [.hostHealth])
        let (_, setup) = try await lab([agent("pc")], [late, gone, other, narrow], [rule("r", "Chaque nuit", "pc", scope: "late")])
        #expect(setup.machines.first?.isAllowed == false)
        #expect(setup.machines.first?.isRepeated == false)
    }

    @Test func aRuleThatSleepsOrReadsLessDoesNotCount() async throws {
        for r in [rule("r", "Chaque nuit", "pc", scope: "s", enabled: false), rule("r", "Chaque nuit", "pc", scope: "s", capabilities: [.hostHealth])] {
            let (_, setup) = try await lab([agent("pc")], [scope("s", "Mon PC", ["pc"])], [r])
            #expect(setup.machines.first?.isAllowed == true)
            #expect(setup.machines.first?.isRepeated == false)
            #expect(setup.missing.count == 1)
        }
    }

    @Test func aMachineThatLeftOrOffersNothingIsNotListed() async throws {
        let (_, setup) = try await lab([agent("parti", state: .revoked), agent("muet", [.networkServiceObservation])])
        #expect(setup.machines.isEmpty)
        #expect(setup.missing.isEmpty)
    }

    @Test func anAuthorizationOfTheAppIsExtendedBeforeItEnds() async throws {
        let (_, mine) = try await lab([agent("pc")], [scope("s", AutoSetup.mine, ["pc"], days: 3)], [rule("r", "x", "pc", scope: "s")])
        #expect(mine.missing.count == 1)
        // A paper says until when, and nobody but its author can change that.
        let (_, paper) = try await lab([agent("pc")], [scope("s", "Autorisation écrite : 12", ["pc"], days: 3)], [rule("r", "x", "pc", scope: "s")])
        #expect(paper.missing.isEmpty)
    }

    // MARK: One go

    @Test func oneGoDoesEverything() async throws {
        let (_, setup) = try await lab([agent("pc", six + [.networkServiceObservation, .hostLogsRead])])
        var asked = 0
        await setup.run(on: ["agent-pc"], as: .mine) { asked += 1 }
        #expect(asked == 1)
        #expect(setup.problem == nil)
        #expect(!setup.isRunning)
        #expect(setup.results.map(\.outcome) == [.done(findings: 0)])

        let scopes = try await sent("POST /workspaces/w/scopes", as: ScopeInput.self), scope = try #require(scopes.first)
        #expect(scopes.count == 1)
        #expect(scope.mode == .readOnly)
        #expect(scope.name == AutoSetup.mine)
        #expect(!scope.authorizationReference.isEmpty)
        #expect(scope.targets == [Target(kind: .asset, value: "asset-pc")])
        // Nothing that sends traffic, and no log, even when the agent offers it.
        #expect(Set(scope.capabilities) == Set(six))
        // The server takes 90 days at most, and its clock can be a little late.
        #expect(scope.notBefore < Date().addingTimeInterval(-60))
        #expect(scope.expiresAt.timeIntervalSince(scope.notBefore) <= 90 * day)

        let operations = try await sent("POST /workspaces/w/operations", as: OperationInput.self), operation = try #require(operations.first)
        #expect(operations.count == 1)
        #expect(operation.scopeId == "new")
        #expect(operation.tasks.map(\.capability) == six)
        #expect(operation.tasks.allSatisfy { $0.assetId == "asset-pc" && $0.host == nil })

        let rules = try await sent("POST /workspaces/w/automations", as: AutomationInput.self), rule = try #require(rules.first)
        #expect(rules.count == 1)
        #expect(rule.enabled && rule.trigger.on == .schedule && rule.trigger.everyHours == 24)
        #expect(rule.action.scopeId == "new")
        #expect(rule.action.tasks.map(\.capability) == six)
    }

    @Test func aPaperIsWrittenInTheScope() async throws {
        let (_, setup) = try await lab([agent("pc")])
        let until = Date().addingTimeInterval(10 * day), long = "Contrat n° 12, " + String(repeating: "é", count: 300)
        await setup.run(on: ["agent-pc"], as: .written(reference: "  \(long) ", until: until))
        let scope = try #require(try await sent("POST /workspaces/w/scopes", as: ScopeInput.self).first)
        #expect(scope.authorizationReference == long)
        #expect(scope.name.hasPrefix("Autorisation écrite : Contrat n° 12"))
        #expect(scope.name.utf8.count <= 200)
        #expect(abs(scope.expiresAt.timeIntervalSince(until)) < 1)
        // The reading must not outlive the paper either.
        let operation = try #require(try await sent("POST /workspaces/w/operations", as: OperationInput.self).first)
        #expect(operation.expiresAt <= until)
    }

    @Test func nothingHappensWithoutTheOwner() async throws {
        struct No: LocalizedError { var errorDescription: String? { "non" } }
        let (_, setup) = try await lab([agent("pc")])
        await setup.run(on: ["agent-pc"], as: .mine) { throw No() }
        #expect(setup.problem == "non")
        #expect(await written().isEmpty)
    }

    @Test func onlyTheChosenMachines() async throws {
        let (_, setup) = try await lab([agent("pc"), agent("nas")])
        await setup.run(on: ["agent-nas"], as: .mine)
        #expect(try await sent("POST /workspaces/w/scopes", as: ScopeInput.self).map(\.targets) == [[Target(kind: .asset, value: "asset-nas")]])
        #expect(try await sent("POST /workspaces/w/operations", as: OperationInput.self).count == 1)
    }

    @Test func aSecondMachineJoinsTheSameScope() async throws {
        let (_, setup) = try await lab([agent("pc"), agent("nas")], [scope("s", AutoSetup.mine, ["pc"])], [rule("r", "x", "pc", scope: "s")])
        await server.on("POST /workspaces/w/scopes/s/versions", .json(201, try json(scope("s", AutoSetup.mine, ["pc", "nas"]))))
        #expect(setup.missing.map(\.agent.name) == ["nas"])
        await setup.run(on: ["agent-nas"], as: .mine)
        #expect(setup.problem == nil)
        let changed = try #require(try await sent("POST /workspaces/w/scopes/s/versions", as: ScopeInput.self).first)
        #expect(changed.targets.map(\.value) == ["asset-pc", "asset-nas"])
        #expect(changed.authorizationReference == "Écrit avant")
        #expect(!(await written().contains("POST /workspaces/w/scopes")))
    }

    @Test func aRuleOfTheAppWakesUpAgain() async throws {
        let name = AutoSetup.ruleName(agent("pc"))
        let (_, setup) = try await lab([agent("pc")], [scope("s", "Mon PC", ["pc"])], [rule("r", name, "pc", scope: "s", enabled: false)])
        await server.on("PUT /workspaces/w/automations/r", .json(200, try json(rule("r", name, "pc", scope: "s"))))
        await setup.run(on: ["agent-pc"], as: .mine)
        #expect(setup.problem == nil)
        #expect(await written() == ["POST /workspaces/w/operations", "PUT /workspaces/w/automations/r"])
        #expect(try await sent("PUT /workspaces/w/automations/r", as: AutomationInput.self).first?.enabled == true)
    }

    @Test func aMachineThatIsAwayIsNotWaitedFor() async throws {
        let (_, setup) = try await lab([agent("pc", state: .offline)])
        await setup.run(on: ["agent-pc"], as: .mine)
        #expect(setup.results.map(\.outcome) == [.away])
        #expect(try await sent("POST /workspaces/w/automations", as: AutomationInput.self).count == 1)
    }

    @Test func aReadingThatFailsSaysSo() async throws {
        let (_, setup) = try await lab([agent("pc")])
        await server.on("GET /workspaces/w/operations/o", .json(200, try json(operation("o", .failed))))
        await setup.run(on: ["agent-pc"], as: .mine)
        #expect(setup.results.map(\.outcome) == [.ended(.failed)])
        #expect(setup.results.first?.operation == "o")
    }

    @Test func aRefusalStopsAndIsShown() async throws {
        let (_, setup) = try await lab([agent("pc")])
        await server.on("POST /workspaces/w/scopes", .json(403, #"{"code":"forbidden","detail":"no"}"#))
        await setup.run(on: ["agent-pc"], as: .mine)
        #expect(setup.problem != nil)
        #expect(await written() == ["POST /workspaces/w/scopes"])
    }

    // MARK: Again

    @Test func readingAgainChangesNothingElse() async throws {
        let (_, setup) = try await lab([agent("pc"), agent("nas")], [scope("s", "Mon PC", ["pc"])], [rule("r", "x", "pc", scope: "s")])
        await setup.readAgain()
        // The other one is not allowed yet: only a person can say so.
        #expect(await written() == ["POST /workspaces/w/operations"])
        #expect(setup.results.map(\.name) == ["pc"])
    }
}
