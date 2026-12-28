import LabCore
import Foundation

/// One operation of the API, with the type of its answer.
public struct Endpoint<Answer: Sendable>: Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var body: RequestBody
    /// The server does it once, even when the request arrives twice.
    public var isOnce: Bool
    /// The biggest answer that is accepted.
    public var limit: Int
    var decode: @Sendable (Data) throws -> Answer

    /// Answers that can be read again without the server: readings, never the
    /// result of an action.
    public var isReading: Bool { method == "GET" }
    public var key: String { path + "?" + query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&") }
}

extension Endpoint where Answer: Decodable {
    init(_ method: String, _ path: String, query: [String: String?] = [:], isOnce: Bool = false) {
        self.init(method: method, path: path, query: query.compactMapValues { $0 }, body: .none, isOnce: isOnce, limit: 16 << 20,
                  decode: { try Wire.decoder.decode(Answer.self, from: $0) })
    }

    init(_ method: String, _ path: String, sending value: some Encodable & Sendable, isOnce: Bool = false) throws {
        self.init(method, path, isOnce: isOnce)
        body = .json(try Wire.encoder.encode(value))
    }
}

extension Endpoint where Answer == Data {
    static func bytes(_ path: String, query: [String: String] = [:], limit: Int) -> Self {
        Self(method: "GET", path: path, query: query, body: .none, isOnce: false, limit: limit, decode: { $0 })
    }
}

/// For the operations that answer nothing.
public struct Nothing: Sendable {}

extension Endpoint where Answer == Nothing {
    init(_ method: String, _ path: String) {
        self.init(method: method, path: path, query: [:], body: .none, isOnce: false, limit: 1 << 20, decode: { _ in Nothing() })
    }
}

private struct Reason: Encodable, Sendable { var reason: String }

/// The operations that the apps use outside of a workspace.
public enum API {
    private struct Credentials: Encodable, Sendable { var username, password, device: String }

    public struct Liveness: Decodable, Sendable { public var status: String }

    /// The only thing that a server says to somebody who is not signed in.
    public static let live = Endpoint<Liveness>("GET", "/health/live")
    public static func signIn(username: String, password: String, device: String) throws -> Endpoint<SignedIn> {
        try Endpoint("POST", "/sessions", sending: Credentials(username: username, password: password, device: device))
    }
    public static let session = Endpoint<CurrentSession>("GET", "/sessions/current")
    public static let signOut = Endpoint<Nothing>("DELETE", "/sessions/current")
    public static let sessions = Endpoint<Page<OpenSession>>("GET", "/sessions")
    public static let workspaces = Endpoint<Page<Workspace>>("GET", "/workspaces", query: ["limit": "200"])
    public static let capabilities = Endpoint<Catalogue>("GET", "/capabilities")
    public static let feeds = Endpoint<Feeds>("GET", "/feeds")
    public static func vulnerability(_ id: String) -> Endpoint<KnownVulnerability> { Endpoint("GET", "/vulnerabilities/\(escaped(id))") }
    public static func techniques(_ words: String) -> Endpoint<Page<Technique>> { Endpoint("GET", "/attack/techniques", query: ["q": words, "limit": "50"]) }
    public static func technique(_ id: String) -> Endpoint<PublishedTechnique> { Endpoint("GET", "/attack/techniques/\(escaped(id))") }

    /// A part of a path that a person typed, or that a server sent.
    static func escaped(_ part: String) -> String {
        part.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))) ?? ""
    }
}

/// The operations inside of a workspace.
public struct WorkspaceAPI: Sendable, Hashable {
    public let id: String
    public init(id: String) { self.id = id }

    private func path(_ parts: String...) -> String { "/workspaces/" + ([id] + parts).map { API.escaped($0) }.joined(separator: "/") }

    // Overview
    public var summary: Endpoint<Summary> { Endpoint("GET", path("summary")) }
    public var risks: Endpoint<Ranking> { Endpoint("GET", path("risks")) }
    public var events: Endpoint<Page<Event>> { Endpoint("GET", path("events"), query: ["limit": "100"]) }
    var stream: String { path("event-stream") }

    public var members: Endpoint<Page<Membership>> { Endpoint("GET", path("members"), query: ["limit": "200"]) }

    // Assets
    public struct NewAsset: Encodable, Sendable, Hashable {
        public var name: String, kind: AssetKind, criticality: Criticality, identifiers: [Asset.Identifier]

        public init(name: String, kind: AssetKind, criticality: Criticality, identifiers: [Asset.Identifier]) {
            self.name = name; self.kind = kind; self.criticality = criticality; self.identifiers = identifiers
        }
    }
    private struct AssetChange: Encodable, Sendable { var name: String, kind: AssetKind, criticality: Criticality, archived: Bool }

    private struct Accepted: Encodable, Sendable {
        var observations: [String]
        enum CodingKeys: String, CodingKey { case observations = "observation_ids" }
    }

    public func assets(after cursor: String? = nil) -> Endpoint<Page<Asset>> { Endpoint("GET", path("assets"), query: ["limit": "200", "cursor": cursor]) }
    public func asset(_ id: String) -> Endpoint<Asset> { Endpoint("GET", path("assets", id)) }
    public func create(_ asset: NewAsset) throws -> Endpoint<Asset> { try Endpoint("POST", path("assets"), sending: asset, isOnce: true) }
    public func update(_ a: Asset) throws -> Endpoint<Asset> {
        try Endpoint("PUT", path("assets", a.id), sending: AssetChange(name: a.name, kind: a.kind, criticality: a.criticality, archived: a.archived))
    }
    public func risk(of asset: String) -> Endpoint<AssetRisk> { Endpoint("GET", path("assets", asset, "risk")) }
    public func vulnerabilities(of asset: String) -> Endpoint<AssetVulnerabilities> { Endpoint("GET", path("assets", asset, "vulnerabilities")) }
    public func baseline(of asset: String) -> Endpoint<Comparisons> { Endpoint("GET", path("assets", asset, "baseline")) }
    /// Exactly these observations become the normal state of the asset.
    public func accept(_ observations: [String], of asset: String) throws -> Endpoint<Comparisons> {
        try Endpoint("PUT", path("assets", asset, "baseline"), sending: Accepted(observations: observations))
    }
    public func observations(of asset: String) -> Endpoint<Page<ObservationSummary>> {
        Endpoint("GET", path("observations"), query: ["asset_id": asset, "current": "true", "limit": "200"])
    }
    public func observation(_ id: String) -> Endpoint<DetailedObservation> { Endpoint("GET", path("observations", id)) }
    public var network: Endpoint<Network> { Endpoint("GET", path("network")) }

    // Findings
    private struct Verdict: Encodable, Sendable { var state: FindingState, reason: String }

    public func findings(asset: String? = nil, state: FindingState? = nil, severity: Severity? = nil, open: Bool = true, after cursor: String? = nil) -> Endpoint<Page<Finding>> {
        Endpoint("GET", path("findings"), query: ["asset_id": asset, "state": state?.rawValue, "severity": severity?.rawValue, "open": open ? "true" : nil,
                                                  "limit": "100", "cursor": cursor])
    }
    public func finding(_ id: String) -> Endpoint<DetailedFinding> { Endpoint("GET", path("findings", id)) }
    public func decide(_ finding: String, _ state: FindingState, reason: String) throws -> Endpoint<DetailedFinding> {
        try Endpoint("PUT", path("findings", finding, "decision"), sending: Verdict(state: state, reason: reason))
    }

    // Scopes
    public var scopes: Endpoint<Page<Scope>> { Endpoint("GET", path("scopes"), query: ["limit": "200"]) }
    public func scope(_ id: String) -> Endpoint<Scope> { Endpoint("GET", path("scopes", id)) }
    public func create(_ scope: ScopeInput) throws -> Endpoint<Scope> { try Endpoint("POST", path("scopes"), sending: scope, isOnce: true) }
    public func change(_ scope: String, to new: ScopeInput) throws -> Endpoint<Scope> { try Endpoint("POST", path("scopes", scope, "versions"), sending: new) }
    public func revoke(scope: String, reason: String) throws -> Endpoint<Scope> { try Endpoint("PUT", path("scopes", scope, "revocation"), sending: Reason(reason: reason)) }
    public func evaluate(_ task: TaskInput, in scope: String) throws -> Endpoint<Decision> { try Endpoint("POST", path("scopes", scope, "evaluations"), sending: task) }

    // Operations
    private struct Choice: Encodable, Sendable { var verdict: Approval.Verdict, digest: String, reason: String }

    public func operations(state: OperationState? = nil, after cursor: String? = nil) -> Endpoint<Page<SecurityOperation>> {
        Endpoint("GET", path("operations"), query: ["state": state?.rawValue, "limit": "50", "cursor": cursor])
    }
    public func operation(_ id: String) -> Endpoint<SecurityOperation> { Endpoint("GET", path("operations", id)) }
    public func runs(of operation: String) -> Endpoint<Page<TaskRun>> { Endpoint("GET", path("operations", operation, "runs")) }
    public func create(_ operation: OperationInput) throws -> Endpoint<SecurityOperation> { try Endpoint("POST", path("operations"), sending: operation, isOnce: true) }
    public func cancel(operation: String, reason: String) throws -> Endpoint<SecurityOperation> {
        try Endpoint("PUT", path("operations", operation, "cancellation"), sending: Reason(reason: reason))
    }
    public func approval(of operation: String) -> Endpoint<Approval> { Endpoint("GET", path("operations", operation, "approval")) }
    /// The digest is the one of the operation that the person read.
    public func decide(_ operation: SecurityOperation, _ verdict: Approval.Verdict, reason: String) throws -> Endpoint<Approval> {
        try Endpoint("PUT", path("operations", operation.id, "approval"), sending: Choice(verdict: verdict, digest: operation.digest, reason: reason))
    }
    public func emergencyStop(reason: String) throws -> Endpoint<Stopped> { try Endpoint("POST", path("emergency-stop"), sending: Reason(reason: reason)) }

    // Agents
    private struct NewAgent: Encodable, Sendable { var name: String }

    public var agents: Endpoint<Page<Agent>> { Endpoint("GET", path("agents"), query: ["limit": "200"]) }
    public func agent(_ id: String) -> Endpoint<Agent> { Endpoint("GET", path("agents", id)) }
    public func invite(agent name: String) throws -> Endpoint<Invitation> { try Endpoint("POST", path("agent-enrollments"), sending: NewAgent(name: name)) }
    public func revoke(agent: String, reason: String) throws -> Endpoint<Agent> { try Endpoint("PUT", path("agents", agent, "revocation"), sending: Reason(reason: reason)) }

    // Evidence
    public func evidence(asset: String? = nil) -> Endpoint<Page<Evidence>> { Endpoint("GET", path("evidence"), query: ["asset_id": asset, "limit": "200"]) }
    public func evidence(id: String) -> Endpoint<Evidence> { Endpoint("GET", path("evidence", id)) }
    public func custody(of evidence: String) -> Endpoint<Page<AuditEvent>> { Endpoint("GET", path("evidence", evidence, "custody"), query: ["limit": "100"]) }
    public func analysis(of evidence: String) -> Endpoint<EvidenceAnalysis> { Endpoint("GET", path("evidence", evidence, "analysis")) }
    public func analyse(evidence: String) -> Endpoint<EvidenceAnalysis> { Endpoint("POST", path("evidence", evidence, "analysis")) }
    public func verify(evidence: String) -> Endpoint<Evidence> { Endpoint("POST", path("evidence", evidence, "verifications")) }
    public func content(of evidence: String, limit: Int) -> Endpoint<Data> { .bytes(path("evidence", evidence, "content"), limit: limit) }
    public func add(evidence name: String, note: String, collectedAt: Date?, asset: String? = nil, body: RequestBody) -> Endpoint<Evidence> {
        var e = Endpoint<Evidence>("POST", path("evidence"), query: ["name": name, "note": note.isEmpty ? nil : note, "asset_id": asset,
                                                                     "collected_at": collectedAt.map { Wire.text($0) }], isOnce: true)
        e.body = body
        return e
    }

    // Threat intelligence
    public struct NewIndicator: Encodable, Sendable, Hashable {
        public var kind: Indicator.Kind, value: String, source: String, note: String, expiresAt: Date

        public init(kind: Indicator.Kind, value: String, source: String, note: String, expiresAt: Date) {
            self.kind = kind; self.value = value; self.source = source; self.note = note; self.expiresAt = expiresAt
        }
        enum CodingKeys: String, CodingKey {
            case kind, value, source, note
            case expiresAt = "expires_at"
        }
    }
    public var indicators: Endpoint<Page<Indicator>> { Endpoint("GET", path("indicators"), query: ["limit": "200"]) }
    public func watch(_ indicator: NewIndicator) throws -> Endpoint<Indicator> { try Endpoint("POST", path("indicators"), sending: indicator, isOnce: true) }
    public func forget(indicator: String) -> Endpoint<Nothing> { Endpoint("DELETE", path("indicators", indicator)) }

    // AI
    private struct Question: Encodable, Sendable {
        var task: AiTask, subject: String, provider: String, language = "fr"
        enum CodingKeys: String, CodingKey { case task, provider, language, subject = "subject_id" }
    }
    private struct Consent: Encodable, Sendable {
        var digest: String
        enum CodingKeys: String, CodingKey { case digest = "prompt_sha256" }
    }
    private struct Answer: Encodable, Sendable { var model, text: String }

    public var providers: Endpoint<AiProviders> { Endpoint("GET", path("ai", "providers")) }
    public func analyses(about subject: String? = nil) -> Endpoint<Page<AiAnalysis>> { Endpoint("GET", path("ai", "analyses"), query: ["subject_id": subject, "limit": "50"]) }
    public func analysis(_ id: String) -> Endpoint<AiAnalysis> { Endpoint("GET", path("ai", "analyses", id)) }
    public func ask(_ task: AiTask, about subject: String, provider: String) throws -> Endpoint<AiAnalysis> {
        try Endpoint("POST", path("ai", "analyses"), sending: Question(task: task, subject: subject, provider: provider), isOnce: true)
    }
    /// The exact text that a model would read.
    public func prompt(of analysis: String) -> Endpoint<AiPrompt> { Endpoint("GET", path("ai", "analyses", analysis, "prompt")) }
    public func consent(to prompt: AiPrompt, of analysis: String) throws -> Endpoint<AiAnalysis> {
        try Endpoint("PUT", path("ai", "analyses", analysis, "consent"), sending: Consent(digest: prompt.sha256))
    }
    public func answer(_ analysis: String, model: String, text: String) throws -> Endpoint<AiAnalysis> {
        try Endpoint("PUT", path("ai", "analyses", analysis, "answer"), sending: Answer(model: model, text: text))
    }
    public func cancel(analysis: String) -> Endpoint<AiAnalysis> { Endpoint("PUT", path("ai", "analyses", analysis, "cancellation")) }

    // Reports
    public struct NewReport: Encodable, Sendable, Hashable {
        public enum Findings: String, Encodable, Sendable, CaseIterable { case confirmed, open, all }
        public var title: String, introduction: String, assets: [String], findings: Findings

        public init(title: String, introduction: String, assets: [String], findings: Findings) {
            self.title = title; self.introduction = introduction; self.assets = assets; self.findings = findings
        }
        enum CodingKeys: String, CodingKey { case title, introduction, findings, language, assets = "asset_ids" }
        public func encode(to encoder: any Encoder) throws {
            var box = encoder.container(keyedBy: CodingKeys.self)
            try box.encode(title, forKey: .title)
            try box.encode("fr", forKey: .language)
            try box.encode(assets, forKey: .assets)
            try box.encode(findings, forKey: .findings)
            if !introduction.isEmpty { try box.encode(introduction, forKey: .introduction) }
        }
    }
    public var reports: Endpoint<Page<Report>> { Endpoint("GET", path("reports"), query: ["limit": "100"]) }
    public func create(_ report: NewReport) throws -> Endpoint<Report> { try Endpoint("POST", path("reports"), sending: report, isOnce: true) }
    /// A page without script, to read or to print.
    public func document(of report: String) -> Endpoint<Data> { .bytes(path("reports", report, "document"), query: ["format": "html"], limit: 32 << 20) }

    // Automations
    public var automations: Endpoint<Page<Automation>> { Endpoint("GET", path("automations"), query: ["limit": "200"]) }
    public func automation(_ id: String) -> Endpoint<Automation> { Endpoint("GET", path("automations", id)) }
    public func create(_ rule: AutomationInput) throws -> Endpoint<Automation> { try Endpoint("POST", path("automations"), sending: rule, isOnce: true) }
    public func change(_ rule: String, to new: AutomationInput) throws -> Endpoint<Automation> { try Endpoint("PUT", path("automations", rule), sending: new) }
    public func set(_ a: Automation, enabled: Bool) throws -> Endpoint<Automation> {
        try change(a.id, to: AutomationInput(name: a.name, enabled: enabled, trigger: a.trigger, action: a.action))
    }

    // History
    public var history: Endpoint<Page<AuditEvent>> { Endpoint("GET", path("audit-events"), query: ["limit": "100"]) }
    func checkHistory(_ noted: NotedHistory?) throws -> Endpoint<HistoryCheck> {
        guard let noted else { return Endpoint("POST", path("audit-verifications")) }
        return try Endpoint("POST", path("audit-verifications"), sending: noted)
    }
}
