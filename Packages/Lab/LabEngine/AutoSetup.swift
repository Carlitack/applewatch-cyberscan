import LabClient
import LabCore
import Foundation
import Observation

/// Why the person may look at a machine. The scope keeps the answer.
public enum Ownership: Sendable, Hashable {
    case mine
    /// An agreement on paper, and the day it ends.
    case written(reference: String, until: Date)
}

/// Prepares in one go what the lab needs to look after a machine: a scope that
/// says who allowed it, a first reading, and the same reading each day.
///
/// It only asks for readings. Nothing is sent to a target, nothing changes on the
/// machine, and a machine that nobody declared stays out.
@MainActor @Observable
public final class AutoSetup {
    /// Each one reads the machine of the agent, and needs no other choice.
    public nonisolated static let readings: [Capability] = [.hostInventory, .hostHealth, .hostPackages, .hostServices, .networkInterfaceInventory, .securityConfigurationAudit]
    /// The scope of the machines of the person.
    public nonisolated static let mine = "Mes machines"
    static func ruleName(_ a: Agent) -> String { "Relevé quotidien : \(a.name)" }

    /// The longest scope that the server takes.
    private static let longest = 90 * 86400.0
    /// The app offers to extend its own scope a week before the end.
    private nonisolated static let soon = 7 * 86400.0

    public struct Machine: Identifiable, Sendable, Hashable {
        public var agent: Agent
        /// What this agent accepts among the readings.
        public var readings: [Capability]
        var scope: Scope?
        public var isRepeated: Bool

        public var id: String { agent.id }
        public var isAllowed: Bool { scope != nil }
        public var allowedUntil: Date? { scope?.expiresAt }
        public var isReady: Bool { isAllowed && isRepeated }
    }

    public enum Outcome: Sendable, Hashable {
        case running
        /// The machine is off. It reads when it comes back, within a day.
        case away
        case done(findings: Int)
        /// It ended in another way.
        case ended(OperationState)
    }
    public struct Result: Identifiable, Sendable, Hashable {
        public var name: String
        public var operation: String
        public var outcome: Outcome
        var asset: String
        public var id: String { operation }
    }

    public private(set) var machines: [Machine] = []
    /// False until the server, or what the phone kept, said something.
    public private(set) var isKnown = false
    public private(set) var isRunning = false
    public private(set) var results: [Result] = []
    public private(set) var problem: String?
    public var missing: [Machine] { machines.filter { !$0.isReady } }

    @ObservationIgnored private let model: LabModel
    @ObservationIgnored private let pace: Duration
    @ObservationIgnored private var workspace: String?

    public init(_ model: LabModel, pace: Duration = .seconds(1)) {
        self.model = model
        self.pace = pace
    }

    // MARK: What is there

    private struct Lab {
        var agents: [Agent], scopes: [Scope], rules: [Automation]

        /// The scopes that let this agent do all these readings now.
        func allowing(_ a: Agent, _ readings: [Capability]) -> [Scope] {
            let now = Date(), target = Target(kind: .asset, value: a.assetId)
            return scopes.filter { s in
                !s.revoked && s.notBefore <= now && s.expiresAt > (s.name == AutoSetup.mine ? now.addingTimeInterval(AutoSetup.soon) : now)
                    && s.targets.contains(target) && !s.exclusions.contains(target) && Set(readings).isSubset(of: s.capabilities)
            }
        }

        var machines: [Machine] {
            agents.filter { $0.state != .revoked }.compactMap { a in
                let readings = AutoSetup.readings.filter(a.capabilities.contains)
                if readings.isEmpty { return nil }
                let allowing = allowing(a, readings)
                let isRepeated = rules.contains { r in
                    r.enabled && r.archivedAt == nil && r.trigger.on == .schedule && allowing.contains { $0.id == r.action.scopeId }
                        && Set(readings).isSubset(of: r.action.tasks.filter { $0.assetId == a.assetId }.map(\.capability))
                }
                return Machine(agent: a, readings: readings, scope: allowing.max { $0.expiresAt < $1.expiresAt }, isRepeated: isRepeated)
            }
        }
    }

    /// Looks at what is missing. Out of reach of the server, the last answers do.
    public func refresh() async {
        guard let client = model.client, let api = model.api else {
            machines = []
            results = []
            isKnown = false
            return
        }
        if workspace != api.id, !isRunning { // Another space: what is on screen is not about it.
            workspace = api.id
            machines = []
            results = []
            problem = nil
            isKnown = false
        }
        do {
            let lab = try await Lab(agents: client.read(api.agents).value.items, scopes: client.read(api.scopes).value.items, rules: client.read(api.automations).value.items)
            guard model.api?.id == api.id else { return }
            machines = lab.machines
            isKnown = true
        } catch { model.lookAt(error) } // The other parts of the screen say what is wrong.
    }

    // MARK: What the person asks for

    /// Prepares these machines, after `confirm` made sure of who asks. What is
    /// already there stays: after a cut, the same tap does the rest.
    public func run(on chosen: Set<String>, as ownership: Ownership, confirm: () async throws -> Void = {}) async {
        await work { client, api in
            try await confirm()
            let lab = try await Lab(agents: client.call(api.agents).items, scopes: client.call(api.scopes).items, rules: client.call(api.automations).items)
            var todo = lab.machines.filter { chosen.contains($0.id) }
            let strangers = todo.filter { !$0.isAllowed }
            if !strangers.isEmpty {
                let scope = try await self.allow(strangers, ownership, lab.scopes, client, api)
                for i in todo.indices where !todo[i].isAllowed { todo[i].scope = scope }
            }
            for m in todo { try await self.read(m, client, api) }
            for m in todo where !m.isRepeated { try await self.repeatDaily(m, lab.rules, client, api) }
            await self.refresh()
        }
    }

    /// Reads again the machines that are already allowed.
    public func readAgain() async {
        await work { client, api in
            let lab = try await Lab(agents: client.call(api.agents).items, scopes: client.call(api.scopes).items, rules: [])
            for m in lab.machines where m.isAllowed { try await self.read(m, client, api) }
        }
    }

    private func work(_ ask: (Client, WorkspaceAPI) async throws -> Void) async {
        guard !isRunning, let client = model.client, let api = model.api else { return }
        isRunning = true
        problem = nil
        results = []
        defer { isRunning = false }
        do {
            try await ask(client, api)
            try await follow(client, api)
        } catch is CancellationError {} catch {
            problem = error.localizedDescription
            model.lookAt(error)
        }
        model.changed()
    }

    /// Writes who allowed these machines, in the scope that already says it if
    /// there is one.
    private func allow(_ machines: [Machine], _ ownership: Ownership, _ scopes: [Scope], _ client: Client, _ api: WorkspaceAPI) async throws -> Scope {
        // The clock of the phone can be ahead of the one of the server.
        let start = Date().addingTimeInterval(-300), latest = start.addingTimeInterval(Self.longest)
        let name: String, reference: String, end: Date
        switch ownership {
        case .mine:
            name = Self.mine
            reference = "Machines personnelles, déclarées dans l’app"
            end = latest
        case .written(let paper, let until):
            reference = paper.trimmingCharacters(in: .whitespacesAndNewlines)
            name = Self.short("Autorisation écrite : \(reference)")
            end = min(until, latest)
        }
        let targets = machines.map { Target(kind: .asset, value: $0.agent.assetId) }
        let capabilities = Self.readings.filter { r in machines.contains { $0.readings.contains(r) } }
        guard let old = scopes.first(where: { $0.name == name && !$0.revoked }) else {
            return try await client.call(api.create(ScopeInput(
                name: name, authorizationReference: reference, mode: .readOnly, targets: targets, exclusions: [], capabilities: capabilities,
                limits: Limits(maxRuntimeSeconds: 900, maxTargets: 16, maxRequestsPerMinute: 60), notBefore: start, expiresAt: end)))
        }
        return try await client.call(api.change(old.id, to: ScopeInput(
            name: name, authorizationReference: old.authorizationReference, mode: old.mode == .approvalRequired ? .approvalRequired : .readOnly, targets: old.targets + targets.filter { !old.targets.contains($0) },
            exclusions: old.exclusions, capabilities: old.capabilities + capabilities.filter { !old.capabilities.contains($0) }, limits: old.limits, notBefore: start, expiresAt: end)))
    }

    private func read(_ m: Machine, _ client: Client, _ api: WorkspaceAPI) async throws {
        guard let scope = m.scope else { return }
        let asked = try await client.call(api.create(OperationInput(
            scopeId: scope.id, purpose: "Relevé de \(m.agent.name)", tasks: m.readings.map { OperationTaskInput(capability: $0, assetId: m.agent.assetId) },
            limits: scope.limits, expiresAt: min(Date().addingTimeInterval(86400), scope.expiresAt))))
        results.append(Result(name: m.agent.name, operation: asked.id, outcome: m.agent.state == .online ? .running : .away, asset: m.agent.assetId))
    }

    private func repeatDaily(_ m: Machine, _ rules: [Automation], _ client: Client, _ api: WorkspaceAPI) async throws {
        guard let scope = m.scope else { return }
        let wanted = AutomationInput(name: Self.ruleName(m.agent), enabled: true, trigger: AutomationTrigger(on: .schedule, everyHours: 24), action: AutomationAction(
            scopeId: scope.id, purpose: "Relevé quotidien de \(m.agent.name)", tasks: m.readings.map { AutomationTask(capability: $0, assetId: m.agent.assetId) },
            limits: scope.limits, expiresAfterHours: 12))
        if let old = rules.first(where: { $0.name == wanted.name && $0.archivedAt == nil }) {
            _ = try await client.call(api.change(old.id, to: wanted))
        } else {
            _ = try await client.call(api.create(wanted))
        }
    }

    /// Waits for the machines that are on, for two minutes at most.
    private func follow(_ client: Client, _ api: WorkspaceAPI) async throws {
        for _ in 0..<120 where results.contains(where: { $0.outcome == .running }) {
            for i in results.indices where results[i].outcome == .running {
                let state = try await client.call(api.operation(results[i].operation)).state
                switch state {
                case .completed: results[i].outcome = .done(findings: try await client.call(api.findings(asset: results[i].asset)).items.count)
                case .failed, .cancelled, .rejected, .expired: results[i].outcome = .ended(state)
                case .draft, .awaitingApproval, .approved, .running, .cancelling, .unknown: break
                }
            }
            if results.contains(where: { $0.outcome == .running }) { try await Task.sleep(for: pace) }
        }
    }

    /// The server takes names of 200 bytes.
    private static func short(_ text: String) -> String {
        var s = text
        while s.utf8.count > 200 { s.removeLast() }
        return s
    }
}
