import LabCore
import Foundation
import Testing
@testable import LabEngine
@testable import LabClient

private let lab = ProcessInfo.processInfo.environment

/// The phone and the watch against the real server and a real agent: make
/// test-sdk. Every reading of the apps is decoded from what the server says.
@MainActor @Suite(.serialized, .enabled(if: lab["CWX_LAB_LOCAL"] != nil), .timeLimit(.minutes(2)))
struct LabTests {
    private let store = MemoryStore(), safe = Safe()

    private func until(_ what: String, _ isTrue: () async throws -> Bool) async throws {
        for _ in 0..<150 {
            if try await isTrue() { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        Issue.record("\(what): never")
        throw CancellationError()
    }

    private func run(_ arguments: [String], input: String? = nil) throws -> Process {
        let p = Process()
        p.executableURL = URL(filePath: lab["CWX_LAB_AGENT"]!)
        p.arguments = arguments
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        if let input {
            let pipe = Pipe()
            p.standardInput = pipe
            try p.run()
            try pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try pipe.fileHandleForWriting.close()
            p.waitUntilExit()
            #expect(p.terminationStatus == 0)
        } else {
            try p.run()
        }
        return p
    }

    private struct Quoting: DeviceModel {
        let name = "test-model"
        var obstacle: String? { nil }
        func answer(system: String, user: String, schema: [String: JSONValue]) async throws -> String {
            #expect(!system.isEmpty && !user.isEmpty && !schema.isEmpty)
            return #"{"summary":"Un badge NTAG216.","claims":[{"statement":"La technologie est NTAG216.","kind":"fact","evidence":["E1"],"confidence":"high"}],"next_steps":[],"limitations":[]}"#
        }
    }

    @Test func thePhoneRunsALab() async throws {
        let address = lab["CWX_LAB_LOCAL"]!, dir = lab["CWX_LAB_DIR"]!
        let model = LabModel(secrets: safe, store: store)
        try await model.pair(with: Server(address: address, authority: nil))
        await #expect(throws: Refusal.self) { try await model.signIn(username: "admin", password: "wrong", device: "Test") }
        #expect(model.phase == .signedOut)
        try await model.signIn(username: "admin", password: lab["CWX_LAB_PASSWORD"]!, device: "iPhone de test")
        #expect(model.phase == .ready)
        #expect(model.workspace == nil) // There is none yet.

        struct New: Encodable { var slug, name: String }
        struct Change: Encodable { var name: String, allow_self_approval: Bool }
        let signed = try #require(model.client)
        let made = try await signed.call(Endpoint<Workspace>("POST", "/workspaces", sending: New(slug: "sdk", name: "SDK"), isOnce: true))
        _ = try await signed.call(Endpoint<Workspace>("PUT", "/workspaces/\(made.id)", sending: Change(name: "SDK", allow_self_approval: true)))
        await model.start()
        let client = try #require(model.client), api = try #require(model.api)
        #expect(model.may(.own))
        try await until("the live link") { model.link == .live }

        // An agent joins, and the phone hears it.
        let invitation = try await client.call(api.invite(agent: "raspberry"))
        let policy = "\(dir)/sdk-policy.json", files = ["-state", "\(dir)/sdk-agent", "-policy", policy]
        try Data(#"{"capabilities":["host.inventory","host.packages","network.interface_inventory","network.service_observation","security.configuration_audit"]}"#.utf8).write(to: URL(filePath: policy))
        if getuid() != 0 { // The agent only believes files of root.
            let own = try Process.run(URL(filePath: "/usr/bin/sudo"), arguments: ["-n", "chown", "0:0", policy])
            own.waitUntilExit()
        }
        _ = try run(["enroll", "-server", invitation.url, "-authority", invitation.authorityFingerprint] + files, input: invitation.token + "\n")
        let running = try run(["run"] + files)
        defer { running.terminate() }
        var agent: Agent?
        try await until("the agent") {
            agent = try await client.read(api.agents).value.items.first { $0.state == .online && !$0.capabilities.isEmpty }
            return agent != nil
        }
        let machine = try #require(agent)
        try await until("its name") { model.name(of: machine.assetId) == "raspberry" }
        #expect(model.recent.contains { $0.type == "agent.enroll" || $0.type == "asset.discovered" || $0.type == "asset.create" })

        // A scope, and what it says about a target.
        let limits = Limits(maxRuntimeSeconds: 120, maxTargets: 4, maxRequestsPerMinute: 60)
        let scope = try await client.call(api.create(ScopeInput(
            name: "Chez moi", authorizationReference: "Mon matériel", mode: .approvalRequired,
            targets: [Target(kind: .asset, value: machine.assetId), Target(kind: .network, value: "192.0.2.0/24")], exclusions: [Target(kind: .network, value: "192.0.2.1/32")],
            capabilities: [.hostInventory, .hostPackages, .networkInterfaceInventory, .securityConfigurationAudit, .networkServiceObservation], limits: limits,
            notBefore: Date().addingTimeInterval(-60), expiresAt: Date().addingTimeInterval(86400))))
        #expect(try await client.call(api.evaluate(TaskInput(capability: .networkServiceObservation, host: "192.0.2.1"), in: scope.id)).reason == .targetExcluded)
        #expect(try await client.call(api.evaluate(TaskInput(capability: .networkServiceObservation, host: "198.51.100.1"), in: scope.id)).outcome == .denied)

        // A passive operation runs, and its results can be read.
        let passive: [Capability] = [.hostInventory, .hostPackages, .networkInterfaceInventory, .securityConfigurationAudit]
        let first = try await client.call(api.create(OperationInput(
            scopeId: scope.id, purpose: "Premier regard", tasks: passive.map { OperationTaskInput(capability: $0, assetId: machine.assetId) }, limits: limits,
            expiresAt: Date().addingTimeInterval(3600))))
        try await until("the operation") { try await client.call(api.operation(first.id)).state == .completed }
        #expect(try await client.call(api.runs(of: first.id)).items.count == 4)
        let known = try await client.call(api.observations(of: machine.assetId)).items
        #expect(known.count >= 4)
        for o in known { #expect(!JSONValue.object(try await client.call(api.observation(o.id)).data).lines().isEmpty) }
        _ = try await client.call(api.risk(of: machine.assetId))
        _ = try await client.call(api.vulnerabilities(of: machine.assetId))
        let states = try await client.call(api.baseline(of: machine.assetId)).items
        let normal = try await client.call(api.accept(states.map(\.currentObservationId), of: machine.assetId))
        #expect(!states.isEmpty && normal.items.allSatisfy { $0.baselineObservationId == $0.currentObservationId && $0.changes.isEmpty })
        _ = try await client.call(api.network)
        _ = try await client.call(api.risks)
        _ = try await client.call(api.events)

        // Findings, and a decision about one.
        let findings = try await client.call(api.findings(asset: machine.assetId)).items
        if let one = findings.first {
            #expect(French.translate(one.title) != nil, "\(one.title)")
            let decided = try await client.call(api.decide(one.id, .dismissed, reason: "Accepté ici"))
            #expect(decided.decision?.reason == "Accepté ici")
            #expect(try await client.call(api.finding(one.id)).state == .dismissed)
        }

        // An asset by hand.
        var printer = try await client.call(api.create(.init(name: "Imprimante", kind: .networkDevice, criticality: .low, identifiers: [.init(kind: .ip, value: "192.0.2.50")])))
        printer.archived = true
        #expect(try await client.call(api.update(printer)).archived)

        // Evidence that waited for the server, then what it says.
        let badge = Data("Filetype: Flipper NFC device\nVersion: 4\nDevice type: NTAG/Ultralight\nUID: 04 11 22 33 44 55 66\nATQA: 00 44\nSAK: 00\nNTAG/Ultralight type: NTAG216\n".utf8)
        await store.save(PendingUpload(workspace: api.id, name: "badge.nfc", note: "Mon badge", collectedAt: Date(), content: badge))
        await model.sendWaiting()
        #expect(model.waiting.isEmpty)
        let evidence = try #require(try await client.call(api.evidence()).items.first)
        #expect(evidence.format == .flipper)
        #expect(try await client.call(api.analyse(evidence: evidence.id)).signal?.kind == .nfc)
        #expect(try await client.call(api.analysis(of: evidence.id)).evidenceId == evidence.id)
        #expect(try await client.call(api.verify(evidence: evidence.id)).verification?.intact == true)
        #expect(try await client.call(api.custody(of: evidence.id)).items.count >= 3)
        #expect(try await client.call(api.content(of: evidence.id, limit: 1 << 20)) == badge)
        await #expect(throws: ConnectionFailure.tooLarge) { try await client.call(api.content(of: evidence.id, limit: 10)) }

        // The model of the phone answers.
        let device = try #require(try await client.call(api.providers).items.first { $0.location == .device })
        let question = try await client.call(api.ask(.explainEvidence, about: evidence.id, provider: device.name))
        #expect(question.state == .awaitingDevice)
        let answered = try await client.answer(question, in: api, with: Quoting())
        #expect(answered.state == .done)
        #expect(answered.result?.claims.first?.evidence == ["E1"])
        #expect(try await client.call(api.analyses(about: evidence.id)).items.count == 1)

        // Threat intelligence.
        #expect(try await client.call(API.techniques("brute force")).items.contains { $0.id == "T1110" })
        #expect(try await client.call(API.technique("T1110")).name == "Brute Force")
        #expect(try await client.call(API.capabilities).items.count == 12)
        _ = try await client.call(API.feeds)
        let bad = try await client.call(api.watch(.init(kind: .domain, value: "bad.example", source: "Test", note: "", expiresAt: Date().addingTimeInterval(86400))))
        #expect(try await client.call(api.indicators).items.count == 1)
        _ = try await client.call(api.forget(indicator: bad.id))

        // A report, to read on the phone.
        let report = try await client.call(api.create(.init(title: "Audit du labo", introduction: "", assets: [machine.assetId], findings: .all)))
        #expect(String(decoding: try await client.call(api.document(of: report.id)), as: UTF8.self).contains("Audit du labo"))
        #expect(try await client.call(api.reports).items.count == 1)

        // The watch refuses an operation, pauses a rule, then stops everything.
        let active = try await client.call(api.create(OperationInput(
            scopeId: scope.id, purpose: "Ports", tasks: [OperationTaskInput(capability: .networkServiceObservation, agentId: machine.id, parameters: ["ports": .array([.number(22)])], host: "192.0.2.10")], limits: limits,
            expiresAt: Date().addingTimeInterval(3600))))
        #expect(active.state == .awaitingApproval)
        #expect(try await client.call(api.approval(of: active.id)).verdict == .pending)
        #expect(await model.snapshot()?.operations.map(\.purpose) == ["Ports"])
        #expect(try await ask(model, .refuseOperation(id: active.id)).done)
        #expect(try await client.call(api.operation(active.id)).state == .rejected)

        let input = AutomationInput(name: "Chaque nuit", enabled: true, trigger: AutomationTrigger(on: .schedule, everyHours: 24), action: AutomationAction(
            scopeId: scope.id, purpose: "Audit de nuit", tasks: [AutomationTask(capability: .hostInventory, assetId: machine.assetId)], limits: limits, expiresAfterHours: 2))
        let rule = try await client.call(Endpoint<Automation>("POST", "/workspaces/\(api.id)/automations", sending: input, isOnce: true))
        #expect(try await ask(model, .pauseAutomation(id: rule.id)).done)
        #expect(try await client.call(api.automations).items.first?.enabled == false)
        _ = try await client.call(api.set(rule, enabled: true))
        let stop = try await ask(model, .emergencyStop)
        #expect(stop.text == "Tout est arrêté : 0 opération(s), 1 règle(s) en pause.")
        #expect(try await client.call(api.automation(rule.id)).pausedReason == .emergencyStop)

        // The history says who did it. Then the phone forgets everything.
        #expect(try await client.call(api.history).items.contains { $0.action == "workspace.emergency_stop" && $0.details.values.contains("Arrêt d’urgence depuis l’Apple Watch") })
        #expect(try await client.checkHistory(of: api).valid)
        #expect(try await client.checkHistory(of: api).valid)
        #expect(try await client.call(API.sessions).items.contains { $0.device == "iPhone de test" && $0.current })
        _ = try await client.call(api.revoke(scope: scope.id, reason: "Fini"))
        #expect(try await client.call(api.revoke(agent: machine.id, reason: "Fini")).state == .revoked)
        await model.signOut()
        #expect(model.message == nil)
        #expect(model.phase == .signedOut)
        await #expect(throws: Refusal.self) { try await client.call(api.summary) }
    }

    /// The button of the app, on a machine whose agent was installed without a policy.
    @Test func oneTapPreparesAMachine() async throws {
        let dir = lab["CWX_LAB_DIR"]!, model = LabModel(secrets: safe, store: store), setup = AutoSetup(model, pace: .milliseconds(100))
        try await model.pair(with: Server(address: lab["CWX_LAB_LOCAL"]!, authority: nil))
        try await model.signIn(username: "admin", password: lab["CWX_LAB_PASSWORD"]!, device: "iPhone de test")
        struct New: Encodable { var slug, name: String }
        let signed = try #require(model.client)
        let made = try await signed.call(Endpoint<Workspace>("POST", "/workspaces", sending: New(slug: "auto", name: "Auto"), isOnce: true))
        await model.start()
        model.choose(model.workspaces.first { $0.id == made.id })
        let client = try #require(model.client), api = try #require(model.api)
        #expect(api.id == made.id)
        await setup.refresh()
        #expect(setup.isKnown && setup.machines.isEmpty)

        // The readings that succeed in this container: it has no systemd for
        // host.services, and may have no sensors for host.health. On a real
        // machine the default policy offers all six.
        let offered: [Capability] = [.hostInventory, .hostPackages, .networkInterfaceInventory, .securityConfigurationAudit]
        let policy = "\(dir)/auto-policy.json"
        try Data("{\"capabilities\":\(String(decoding: try Wire.encoder.encode(offered), as: UTF8.self))}".utf8).write(to: URL(filePath: policy))
        if getuid() != 0 { // The agent only believes a file of root.
            let own = try Process.run(URL(filePath: "/usr/bin/sudo"), arguments: ["-n", "chown", "0:0", policy]); own.waitUntilExit()
        }
        let invitation = try await client.call(api.invite(agent: "pc")), files = ["-state", "\(dir)/auto-agent", "-policy", policy]
        _ = try run(["enroll", "-server", invitation.url, "-authority", invitation.authorityFingerprint] + files, input: invitation.token + "\n")
        let running = try run(["run"] + files)
        defer { running.terminate() }
        try await until("the machine") {
            await setup.refresh()
            return setup.machines.first?.agent.state == .online
        }
        let machine = try #require(setup.machines.first)
        // It asks for exactly the readings the agent offers, and nothing else.
        #expect(machine.readings == offered)
        #expect(!machine.isReady)

        await setup.run(on: [machine.id], as: .mine)
        #expect(setup.problem == nil)
        #expect(setup.missing.isEmpty)
        let result = try #require(setup.results.first)
        guard case .done(let findings) = result.outcome else { Issue.record("outcome: \(result.outcome)"); return }
        #expect(findings == (try await client.call(api.findings(asset: machine.agent.assetId)).items.count))
        #expect(try await client.call(api.runs(of: result.operation)).items.count == offered.count)
        let scope = try #require(try await client.call(api.scopes).items.first)
        #expect(scope.mode == .readOnly && scope.version == 1)
        // What it wrote allows nothing that touches a target.
        #expect(try await client.call(api.evaluate(TaskInput(capability: .networkServiceObservation, host: "192.0.2.1"), in: scope.id)).outcome == .denied)
        let rule = try #require(try await client.call(api.automations).items.first)
        #expect(rule.enabled && rule.nextRunAt.map { $0 > Date().addingTimeInterval(23 * 3600) } == true)

        // Reading again adds an operation, and nothing else.
        await setup.readAgain()
        #expect(setup.problem == nil)
        #expect(try await client.call(api.operations()).items.count == 2)

        // After an emergency stop, the same button starts the rule again.
        _ = try await client.call(api.emergencyStop(reason: "Essai"))
        await setup.refresh()
        #expect(setup.missing.count == 1)
        await setup.run(on: [machine.id], as: .mine)
        #expect(setup.problem == nil && setup.missing.isEmpty)
        let rules = try await client.call(api.automations).items, scopes = try await client.call(api.scopes).items
        #expect(rules.count == 1 && rules.first?.enabled == true && rules.first?.pausedReason == nil)
        #expect(scopes.count == 1 && scopes.first?.version == 1)

        // A paper that ended allows nothing any more, and a new one does.
        _ = try await client.call(api.revoke(scope: scope.id, reason: "Fini"))
        await setup.refresh()
        #expect(setup.machines.first?.isAllowed == false)
        await setup.run(on: [machine.id], as: .written(reference: "Contrat n° 12", until: Date().addingTimeInterval(5 * 86400)))
        #expect(setup.problem == nil && setup.missing.isEmpty)
        #expect(try await client.call(api.scopes).items.first { !$0.revoked }?.authorizationReference == "Contrat n° 12")
        #expect(try await client.call(api.automations).items.count == 1)
        _ = try await client.call(api.revoke(agent: machine.agent.id, reason: "Fini"))
        await model.signOut()
    }

    private func ask(_ model: LabModel, _ action: WristAction) async throws -> WristReply {
        guard case .reply(let reply) = await model.handle(.request(WristRequest(action: action))) else { throw CancellationError() }
        return reply
    }

    @Test func aStrangerIsNotTalkedTo() async throws {
        // Nobody signed this authority for this machine.
        let model = LabModel(secrets: safe, store: store)
        await #expect(throws: ConnectionFailure.self) { try await model.pair(with: Server(address: lab["CWX_LAB_URL"]!, authority: nil)) }
        #expect(model.phase == .unpaired)
    }
}
