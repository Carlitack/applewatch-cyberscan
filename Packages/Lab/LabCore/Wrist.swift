import Foundation

// The watch never speaks to the server. It asks the iPhone, which holds the
// session, and shows what the iPhone answered.

/// What the watch can ask. Everything here slows things down or only looks: the
/// wrist cannot approve, start or widen anything.
public enum WristAction: Codable, Sendable, Hashable {
    case refresh
    /// Stops all the operations of the workspace, and pauses its automations.
    case emergencyStop
    case cancelOperation(id: String)
    case refuseOperation(id: String)
    case pauseAutomation(id: String)

    public var title: String {
        switch self {
        case .refresh: "Actualisation"
        case .emergencyStop: "Arrêt d’urgence"
        case .cancelOperation: "Annulation"
        case .refuseOperation: "Refus"
        case .pauseAutomation: "Mise en pause"
        }
    }

    /// What goes in the audit log with it.
    public var reason: String { "\(title) depuis l’Apple Watch" }
}

public struct WristRequest: Codable, Sendable, Hashable, Identifiable {
    /// Kept when the watch tries again: the iPhone does it once.
    public var id: UUID
    public var at: Date
    public var action: WristAction

    public init(id: UUID = UUID(), at: Date = Date(), action: WristAction) {
        self.id = id
        self.at = at
        self.action = action
    }
}

public struct WristReply: Codable, Sendable, Hashable {
    public var id: UUID
    /// What was done, or why it was not.
    public var text: String
    public var done: Bool
    public var snapshot: WristSnapshot?

    public init(id: UUID, text: String, done: Bool, snapshot: WristSnapshot? = nil) {
        self.id = id
        self.text = text
        self.done = done
        self.snapshot = snapshot
    }
}

/// Everything that travels between the two apps.
public enum WristMessage: Codable, Sendable, Hashable {
    case request(WristRequest)
    case reply(WristReply)
    case snapshot(WristSnapshot)
    case sweep(BluetoothSweep)
    /// The iPhone has no lab any more: what the watch knew is forgotten.
    case ended

    static let version = 1
    private struct Envelope: Codable {
        var version: Int
        var message: WristMessage?

        init(version: Int, message: WristMessage) {
            self.version = version
            self.message = message
        }
        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            version = try box.decode(Int.self, forKey: .version)
            // Another version may not have the same messages.
            message = version == WristMessage.version ? try box.decode(WristMessage.self, forKey: .message) : nil
        }
    }

    public struct OtherVersion: LocalizedError {
        public var errorDescription: String? { "L’app de l’iPhone et celle de la montre n’ont pas la même version. Mettez-les à jour toutes les deux." }
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(Envelope(version: Self.version, message: self)) }
    public init(decoding data: Data) throws {
        guard let message = try JSONDecoder().decode(Envelope.self, from: data).message else { throw OtherVersion() }
        self = message
    }
}

/// What the watch shows. Short lists: the system refuses a big context.
public struct WristSnapshot: Codable, Sendable, Hashable {
    public struct Machine: Codable, Sendable, Hashable, Identifiable {
        public var id: String, name: String, level: RiskLevel, findings: Int, worst: String?

        public init(id: String, name: String, level: RiskLevel, findings: Int, worst: String?) {
            self.id = id; self.name = name; self.level = level; self.findings = findings; self.worst = worst
        }
    }
    public struct AgentLine: Codable, Sendable, Hashable, Identifiable {
        public var id: String, name: String, state: Agent.State, lastSeenAt: Date

        public init(id: String, name: String, state: Agent.State, lastSeenAt: Date) {
            self.id = id; self.name = name; self.state = state; self.lastSeenAt = lastSeenAt
        }
    }
    public struct OperationLine: Codable, Sendable, Hashable, Identifiable {
        public var id: String, purpose: String, state: OperationState, tasks: [String], createdAt: Date

        public init(id: String, purpose: String, state: OperationState, tasks: [String], createdAt: Date) {
            self.id = id; self.purpose = purpose; self.state = state; self.tasks = tasks; self.createdAt = createdAt
        }
    }
    public struct Rule: Codable, Sendable, Hashable, Identifiable {
        public var id: String, name: String, enabled: Bool

        public init(id: String, name: String, enabled: Bool) {
            self.id = id; self.name = name; self.enabled = enabled
        }
    }
    /// A finding that deserves a tap on the wrist.
    public struct Alert: Codable, Sendable, Hashable, Identifiable {
        public var id: String, title: String, machine: String, severity: Severity, at: Date

        public init(id: String, title: String, machine: String, severity: Severity, at: Date) {
            self.id = id; self.title = title; self.machine = machine; self.severity = severity; self.at = at
        }
    }

    public var at: Date
    public var workspace: String
    public var levels: [RiskLevel: Int]
    public var findings: [Severity: Int]
    public var toReview: Int
    public var machines: [Machine]
    public var agents: [AgentLine]
    public var agentsOnline: Int
    public var agentsOffline: Int
    public var operations: [OperationLine]
    public var awaitingApproval: Int
    public var activeOperations: Int
    public var rules: [Rule]
    public var alerts: [Alert]
    /// The iPhone could not reach the server: this is what it knew.
    public var isOld: Bool

    public init(at: Date, workspace: String, levels: [RiskLevel: Int] = [:], findings: [Severity: Int] = [:], toReview: Int = 0, machines: [Machine] = [],
                agents: [AgentLine] = [], agentsOnline: Int = 0, agentsOffline: Int = 0, operations: [OperationLine] = [], awaitingApproval: Int = 0,
                activeOperations: Int = 0, rules: [Rule] = [], alerts: [Alert] = [], isOld: Bool = false) {
        self.at = at
        self.workspace = workspace
        self.levels = levels
        self.findings = findings
        self.toReview = toReview
        self.machines = machines
        self.agents = agents
        self.agentsOnline = agentsOnline
        self.agentsOffline = agentsOffline
        self.operations = operations
        self.awaitingApproval = awaitingApproval
        self.activeOperations = activeOperations
        self.rules = rules
        self.alerts = alerts
        self.isOld = isOld
    }

    /// Open findings that cannot wait.
    public var grave: Int { (findings[.critical] ?? 0) + (findings[.high] ?? 0) }

    /// The worst level that a machine has.
    public var worst: RiskLevel { [.critical, .high, .medium, .low, .nothing].first { (levels[$0] ?? 0) > 0 } ?? .notAssessed }

    static let limit = 12

    /// The same with lists and texts that fit in a message.
    public var short: WristSnapshot {
        func cut(_ s: String) -> String { s.count > 100 ? s.prefix(99) + "…" : s }
        var s = self
        s.workspace = cut(workspace)
        s.machines = machines.prefix(Self.limit).map { var m = $0; m.name = cut(m.name); m.worst = m.worst.map(cut); return m }
        s.agents = agents.prefix(Self.limit).map { var a = $0; a.name = cut(a.name); return a }
        s.operations = operations.prefix(Self.limit).map { var o = $0; o.purpose = cut(o.purpose); o.tasks = o.tasks.prefix(6).map(cut); return o }
        s.rules = rules.prefix(Self.limit).map { var r = $0; r.name = cut(r.name); return r }
        s.alerts = alerts.prefix(Self.limit).map { var a = $0; a.title = cut(a.title); a.machine = cut(a.machine); return a }
        return s
    }

    /// Something that changed for the worse, for a tap on the wrist.
    public struct News: Sendable, Hashable {
        public var text: String
        public var isUrgent: Bool
    }

    /// Compares with what was shown before. Nothing is news in the first snapshot
    /// of a workspace.
    public func news(since old: WristSnapshot?) -> [News] {
        guard let old, old.workspace == workspace, at > old.at else { return [] }
        var out: [News] = []
        let known = Set(old.alerts.map(\.id)), latest = old.alerts.map(\.at).max() ?? old.at
        for a in alerts where !known.contains(a.id) && a.at >= latest {
            out.append(News(text: "\(a.machine) : \(a.title)", isUrgent: a.severity == .critical))
        }
        for a in agents where a.state == .offline && old.agents.contains(where: { $0.id == a.id && $0.state == .online }) {
            out.append(News(text: "\(a.name) ne répond plus", isUrgent: false))
        }
        if awaitingApproval > old.awaitingApproval { out.append(News(text: "Une opération attend une décision", isUrgent: false)) }
        for r in rules where !r.enabled && old.rules.contains(where: { $0.id == r.id && $0.enabled }) {
            out.append(News(text: "Règle en pause : \(r.name)", isUrgent: false))
        }
        return out
    }
}

/// On the iPhone: does what the watch asks once, and never late.
public struct WristLedger: Codable, Sendable {
    /// An older request no longer says what the person wants.
    public static let lifetime: TimeInterval = 60
    private var replies: [UUID: Entry] = [:]
    private struct Entry: Codable, Sendable {
        var at: Date
        var reply: WristReply?
    }

    public enum Decision: Sendable, Hashable {
        case run
        case answer(WristReply)
    }

    public init() {}

    public mutating func receive(_ request: WristRequest, at now: Date = Date()) -> Decision {
        replies = replies.filter { now.timeIntervalSince($0.value.at) < Self.lifetime * 10 }
        let age = now.timeIntervalSince(request.at)
        guard abs(age) <= Self.lifetime else {
            return .answer(WristReply(id: request.id, text: age > 0 ? "Demande trop ancienne : recommencez." : "L’iPhone et la montre n’ont pas la même heure.", done: false))
        }
        if let known = replies[request.id] {
            return .answer(known.reply ?? WristReply(id: request.id, text: "Déjà en cours sur l’iPhone.", done: false))
        }
        replies[request.id] = Entry(at: now, reply: nil)
        return .run
    }

    /// Keeps the answer for a watch that did not hear it. A failure is forgotten:
    /// the same request can be tried again.
    public mutating func finish(_ reply: WristReply, at now: Date = Date()) {
        if reply.done {
            var kept = reply
            kept.snapshot = nil
            replies[reply.id] = Entry(at: now, reply: kept)
        } else {
            replies[reply.id] = nil
        }
    }
}
