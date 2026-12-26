// Écrit par le dépôt du serveur (make app). Ne pas modifier ici.

import Foundation

public struct NotedHistory: Codable, Sendable, Hashable {
    public var events: Int
    public var head: String

    public init(events: Int, head: String) {
        self.events = events
        self.head = head
    }

    enum CodingKeys: String, CodingKey {
        case events
        case head
    }
}

public struct Problem: Codable, Sendable, Hashable {
    public var type: String
    public var title: String
    public var status: Int
    public var code: String
    public var requestId: String
    public var detail: String?
    public var errors: [Error]?

    public init(type: String, title: String, status: Int, code: String, requestId: String, detail: String? = nil, errors: [Error]? = nil) {
        self.type = type
        self.title = title
        self.status = status
        self.code = code
        self.requestId = requestId
        self.detail = detail
        self.errors = errors
    }

    enum CodingKeys: String, CodingKey {
        case type
        case title
        case status
        case code
        case requestId = "request_id"
        case detail
        case errors
    }

    public struct Error: Codable, Sendable, Hashable {
        public var pointer: String
        public var code: String
        public var detail: String

        public init(pointer: String, code: String, detail: String) {
            self.pointer = pointer
            self.code = code
            self.detail = detail
        }

        enum CodingKeys: String, CodingKey {
            case pointer
            case code
            case detail
        }
    }
}

public enum Role: String, Word {
    case owner = "owner"
    case `operator` = "operator"
    case analyst = "analyst"
    case viewer = "viewer"
    /// A value that a newer server added.
    case unknown
}

public struct OpenSession: Codable, Sendable, Hashable {
    public var id: String
    public var device: String
    public var createdAt: Date
    public var expiresAt: Date
    public var current: Bool

    public init(id: String, device: String, createdAt: Date, expiresAt: Date, current: Bool) {
        self.id = id
        self.device = device
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.current = current
    }

    enum CodingKeys: String, CodingKey {
        case id
        case device
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case current
    }
}

public struct User: Codable, Sendable, Hashable {
    public var id: String
    public var username: String
    public var displayName: String
    public var isAdmin: Bool
    public var disabled: Bool

    public init(id: String, username: String, displayName: String, isAdmin: Bool, disabled: Bool) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.isAdmin = isAdmin
        self.disabled = disabled
    }

    enum CodingKeys: String, CodingKey {
        case id
        case username
        case displayName = "display_name"
        case isAdmin = "is_admin"
        case disabled
    }
}

public struct Membership: Codable, Sendable, Hashable {
    public var workspaceId: String
    public var userId: String
    public var username: String
    public var role: Role

    public init(workspaceId: String, userId: String, username: String, role: Role) {
        self.workspaceId = workspaceId
        self.userId = userId
        self.username = username
        self.role = role
    }

    enum CodingKeys: String, CodingKey {
        case workspaceId = "workspace_id"
        case userId = "user_id"
        case username
        case role
    }
}

public struct Workspace: Codable, Sendable, Hashable {
    public var id: String
    public var slug: String
    public var name: String
    public var allowSelfApproval: Bool
    public var allowRemoteAi: Bool
    public var createdAt: Date

    public init(id: String, slug: String, name: String, allowSelfApproval: Bool, allowRemoteAi: Bool, createdAt: Date) {
        self.id = id
        self.slug = slug
        self.name = name
        self.allowSelfApproval = allowSelfApproval
        self.allowRemoteAi = allowRemoteAi
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case slug
        case name
        case allowSelfApproval = "allow_self_approval"
        case allowRemoteAi = "allow_remote_ai"
        case createdAt = "created_at"
    }
}

public struct Principal: Codable, Sendable, Hashable {
    public var kind: Kind
    public var id: String

    public init(kind: Kind, id: String) {
        self.kind = kind
        self.id = id
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case id
    }

    public enum Kind: String, Word {
        case human = "human"
        case agent = "agent"
        case ai = "ai"
        case automation = "automation"
        case system = "system"
        /// A value that a newer server added.
        case unknown
    }
}

public enum Capability: String, Word {
    case hostInventory = "host.inventory"
    case hostHealth = "host.health"
    case hostPackages = "host.packages"
    case hostServices = "host.services"
    case hostLogsRead = "host.logs.read"
    case networkInterfaceInventory = "network.interface_inventory"
    case networkServiceObservation = "network.service_observation"
    case securityConfigurationAudit = "security.configuration_audit"
    case softwareVulnerabilityScan = "software.vulnerability_scan"
    case webExposureCheck = "web.exposure_check"
    case webVulnerabilityCheck = "web.vulnerability_check"
    case exerciseWindow = "exercise.window"
    /// A value that a newer server added.
    case unknown
}

public struct Target: Codable, Sendable, Hashable {
    public var kind: Kind
    public var value: String

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case value
    }

    public enum Kind: String, Word {
        case asset = "asset"
        case network = "network"
        case hostname = "hostname"
        case domain = "domain"
        /// A value that a newer server added.
        case unknown
    }
}

public struct Limits: Codable, Sendable, Hashable {
    public var maxRuntimeSeconds: Int
    public var maxTargets: Int
    public var maxRequestsPerMinute: Int

    public init(maxRuntimeSeconds: Int, maxTargets: Int, maxRequestsPerMinute: Int) {
        self.maxRuntimeSeconds = maxRuntimeSeconds
        self.maxTargets = maxTargets
        self.maxRequestsPerMinute = maxRequestsPerMinute
    }

    enum CodingKeys: String, CodingKey {
        case maxRuntimeSeconds = "max_runtime_seconds"
        case maxTargets = "max_targets"
        case maxRequestsPerMinute = "max_requests_per_minute"
    }
}

public struct ScopeContent: Codable, Sendable, Hashable {
    public var name: String
    public var authorizationReference: String
    public var mode: Mode
    public var targets: [Target]
    public var exclusions: [Target]
    public var capabilities: [Capability]
    public var limits: Limits
    public var notBefore: Date
    public var expiresAt: Date

    public init(name: String, authorizationReference: String, mode: Mode, targets: [Target], exclusions: [Target], capabilities: [Capability], limits: Limits, notBefore: Date, expiresAt: Date) {
        self.name = name
        self.authorizationReference = authorizationReference
        self.mode = mode
        self.targets = targets
        self.exclusions = exclusions
        self.capabilities = capabilities
        self.limits = limits
        self.notBefore = notBefore
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case name
        case authorizationReference = "authorization_reference"
        case mode
        case targets
        case exclusions
        case capabilities
        case limits
        case notBefore = "not_before"
        case expiresAt = "expires_at"
    }

    public enum Mode: String, Word {
        case readOnly = "read_only"
        case approvalRequired = "approval_required"
        /// A value that a newer server added.
        case unknown
    }
}

public struct ScopeInput: Codable, Sendable, Hashable {
    public var name: String
    public var authorizationReference: String
    public var mode: Mode
    public var targets: [Target]
    public var exclusions: [Target]
    public var capabilities: [Capability]
    public var limits: Limits
    public var notBefore: Date
    public var expiresAt: Date

    public init(name: String, authorizationReference: String, mode: Mode, targets: [Target], exclusions: [Target], capabilities: [Capability], limits: Limits, notBefore: Date, expiresAt: Date) {
        self.name = name
        self.authorizationReference = authorizationReference
        self.mode = mode
        self.targets = targets
        self.exclusions = exclusions
        self.capabilities = capabilities
        self.limits = limits
        self.notBefore = notBefore
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case name
        case authorizationReference = "authorization_reference"
        case mode
        case targets
        case exclusions
        case capabilities
        case limits
        case notBefore = "not_before"
        case expiresAt = "expires_at"
    }

    public enum Mode: String, Word {
        case readOnly = "read_only"
        case approvalRequired = "approval_required"
        /// A value that a newer server added.
        case unknown
    }
}

public struct Scope: Codable, Sendable, Hashable {
    public var name: String
    public var authorizationReference: String
    public var mode: Mode
    public var targets: [Target]
    public var exclusions: [Target]
    public var capabilities: [Capability]
    public var limits: Limits
    public var notBefore: Date
    public var expiresAt: Date
    public var id: String
    public var version: Int
    public var revoked: Bool
    public var createdBy: String
    public var createdAt: Date

    public init(name: String, authorizationReference: String, mode: Mode, targets: [Target], exclusions: [Target], capabilities: [Capability], limits: Limits, notBefore: Date, expiresAt: Date, id: String, version: Int, revoked: Bool, createdBy: String, createdAt: Date) {
        self.name = name
        self.authorizationReference = authorizationReference
        self.mode = mode
        self.targets = targets
        self.exclusions = exclusions
        self.capabilities = capabilities
        self.limits = limits
        self.notBefore = notBefore
        self.expiresAt = expiresAt
        self.id = id
        self.version = version
        self.revoked = revoked
        self.createdBy = createdBy
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case name
        case authorizationReference = "authorization_reference"
        case mode
        case targets
        case exclusions
        case capabilities
        case limits
        case notBefore = "not_before"
        case expiresAt = "expires_at"
        case id
        case version
        case revoked
        case createdBy = "created_by"
        case createdAt = "created_at"
    }

    public enum Mode: String, Word {
        case readOnly = "read_only"
        case approvalRequired = "approval_required"
        /// A value that a newer server added.
        case unknown
    }
}

public struct TaskInput: Codable, Sendable, Hashable {
    public var capability: Capability
    public var assetId: String?
    public var host: String?

    public init(capability: Capability, assetId: String? = nil, host: String? = nil) {
        self.capability = capability
        self.assetId = assetId
        self.host = host
    }

    enum CodingKeys: String, CodingKey {
        case capability
        case assetId = "asset_id"
        case host
    }
}

public struct OperationTaskInput: Codable, Sendable, Hashable {
    public var capability: Capability
    public var assetId: String?
    public var agentId: String?
    public var parameters: [String: JSONValue]?
    public var host: String?

    public init(capability: Capability, assetId: String? = nil, agentId: String? = nil, parameters: [String: JSONValue]? = nil, host: String? = nil) {
        self.capability = capability
        self.assetId = assetId
        self.agentId = agentId
        self.parameters = parameters
        self.host = host
    }

    enum CodingKeys: String, CodingKey {
        case capability
        case assetId = "asset_id"
        case agentId = "agent_id"
        case parameters
        case host
    }
}

public struct PlannedTask: Codable, Sendable, Hashable {
    public var id: String
    public var capability: Capability
    public var assetId: String?
    public var host: String?
    public var agentId: String
    public var parameters: [String: JSONValue]

    public init(id: String, capability: Capability, assetId: String? = nil, host: String? = nil, agentId: String, parameters: [String: JSONValue]) {
        self.id = id
        self.capability = capability
        self.assetId = assetId
        self.host = host
        self.agentId = agentId
        self.parameters = parameters
    }

    enum CodingKeys: String, CodingKey {
        case id
        case capability
        case assetId = "asset_id"
        case host
        case agentId = "agent_id"
        case parameters
    }
}

public struct TechniqueName: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var tactics: [String]
    public var platforms: [String]
    public var url: String

    public init(id: String, name: String, tactics: [String], platforms: [String], url: String) {
        self.id = id
        self.name = name
        self.tactics = tactics
        self.platforms = platforms
        self.url = url
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case tactics
        case platforms
        case url
    }
}

public struct Technique: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var tactics: [String]
    public var platforms: [String]
    public var url: String
    public var tests: Int
    public var detections: [String]

    public init(id: String, name: String, tactics: [String], platforms: [String], url: String, tests: Int, detections: [String]) {
        self.id = id
        self.name = name
        self.tactics = tactics
        self.platforms = platforms
        self.url = url
        self.tests = tests
        self.detections = detections
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case tactics
        case platforms
        case url
        case tests
        case detections
    }
}

public struct AtomicTest: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var platforms: [String]
    public var elevated: Bool
    public var url: String

    public init(id: String, name: String, platforms: [String], elevated: Bool, url: String) {
        self.id = id
        self.name = name
        self.platforms = platforms
        self.elevated = elevated
        self.url = url
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case platforms
        case elevated
        case url
    }
}

public enum RunOutcome: String, Word {
    case executed = "executed"
    case failed = "failed"
    case blocked = "blocked"
    case skipped = "skipped"
    /// A value that a newer server added.
    case unknown
}

public struct ExerciseRun: Codable, Sendable, Hashable {
    public var id: String
    public var position: Int
    public var technique: String
    public var name: String
    public var source: Source
    public var outcome: RunOutcome
    public var startedAt: Date
    public var endedAt: Date
    public var notes: String
    public var recordedBy: String
    public var recordedAt: Date
    public var inWindow: Bool

    public init(id: String, position: Int, technique: String, name: String, source: Source, outcome: RunOutcome, startedAt: Date, endedAt: Date, notes: String, recordedBy: String, recordedAt: Date, inWindow: Bool) {
        self.id = id
        self.position = position
        self.technique = technique
        self.name = name
        self.source = source
        self.outcome = outcome
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.notes = notes
        self.recordedBy = recordedBy
        self.recordedAt = recordedAt
        self.inWindow = inWindow
    }

    enum CodingKeys: String, CodingKey {
        case id
        case position
        case technique
        case name
        case source
        case outcome
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case notes
        case recordedBy = "recorded_by"
        case recordedAt = "recorded_at"
        case inWindow = "in_window"
    }

    public enum Source: String, Word {
        case person = "person"
        case caldera = "caldera"
        /// A value that a newer server added.
        case unknown
    }
}

public enum Verdict: String, Word {
    case detected = "detected"
    case logged = "logged"
    case silent = "silent"
    case unknown = "unknown"
    case notRun = "not_run"
}

public struct Exercise: Codable, Sendable, Hashable {
    public var operationId: String
    public var assetId: String
    public var state: OperationState
    public var attackVersion: String
    public var sources: [String]
    public var minutes: Int
    public var openedAt: Date?
    public var closesAt: Date?
    public var closedAt: Date?
    public var steps: [Step]
    public var unplanned: [ExerciseRun]
    public var summary: [String: Int]
    public var limitations: [String]

    public init(operationId: String, assetId: String, state: OperationState, attackVersion: String, sources: [String], minutes: Int, openedAt: Date? = nil, closesAt: Date? = nil, closedAt: Date? = nil, steps: [Step], unplanned: [ExerciseRun], summary: [String: Int], limitations: [String]) {
        self.operationId = operationId
        self.assetId = assetId
        self.state = state
        self.attackVersion = attackVersion
        self.sources = sources
        self.minutes = minutes
        self.openedAt = openedAt
        self.closesAt = closesAt
        self.closedAt = closedAt
        self.steps = steps
        self.unplanned = unplanned
        self.summary = summary
        self.limitations = limitations
    }

    enum CodingKeys: String, CodingKey {
        case operationId = "operation_id"
        case assetId = "asset_id"
        case state
        case attackVersion = "attack_version"
        case sources
        case minutes
        case openedAt = "opened_at"
        case closesAt = "closes_at"
        case closedAt = "closed_at"
        case steps
        case unplanned
        case summary
        case limitations
    }

    public struct Step: Codable, Sendable, Hashable {
        public var position: Int
        public var technique: TechniqueName
        public var test: AtomicTest?
        public var verdict: Verdict
        public var lines: Int
        public var detections: [Detection]
        public var runs: [ExerciseRun]

        public init(position: Int, technique: TechniqueName, test: AtomicTest? = nil, verdict: Verdict, lines: Int, detections: [Detection], runs: [ExerciseRun]) {
            self.position = position
            self.technique = technique
            self.test = test
            self.verdict = verdict
            self.lines = lines
            self.detections = detections
            self.runs = runs
        }

        enum CodingKeys: String, CodingKey {
            case position
            case technique
            case test
            case verdict
            case lines
            case detections
            case runs
        }

        public struct Detection: Codable, Sendable, Hashable {
            public var rule: String
            public var title: String
            public var severity: Severity
            public var confidence: Confidence
            public var techniques: [String]
            public var count: Int
            public var firstAt: Date
            public var lastAt: Date

            public init(rule: String, title: String, severity: Severity, confidence: Confidence, techniques: [String], count: Int, firstAt: Date, lastAt: Date) {
                self.rule = rule
                self.title = title
                self.severity = severity
                self.confidence = confidence
                self.techniques = techniques
                self.count = count
                self.firstAt = firstAt
                self.lastAt = lastAt
            }

            enum CodingKeys: String, CodingKey {
                case rule
                case title
                case severity
                case confidence
                case techniques
                case count
                case firstAt = "first_at"
                case lastAt = "last_at"
            }
        }
    }
}

public struct TaskRun: Codable, Sendable, Hashable {
    public var taskId: String
    public var attempt: Int
    public var agentId: String
    public var status: Status?
    public var errorCode: String?
    public var errorDetail: String?
    public var claimedAt: Date
    public var finishedAt: Date?

    public init(taskId: String, attempt: Int, agentId: String, status: Status? = nil, errorCode: String? = nil, errorDetail: String? = nil, claimedAt: Date, finishedAt: Date? = nil) {
        self.taskId = taskId
        self.attempt = attempt
        self.agentId = agentId
        self.status = status
        self.errorCode = errorCode
        self.errorDetail = errorDetail
        self.claimedAt = claimedAt
        self.finishedAt = finishedAt
    }

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case attempt
        case agentId = "agent_id"
        case status
        case errorCode = "error_code"
        case errorDetail = "error_detail"
        case claimedAt = "claimed_at"
        case finishedAt = "finished_at"
    }

    public enum Status: String, Word {
        case completed = "completed"
        case partial = "partial"
        case failed = "failed"
        case refused = "refused"
        case cancelled = "cancelled"
        case expired = "expired"
        case lost = "lost"
        /// A value that a newer server added.
        case unknown
    }
}

public struct Agent: Codable, Sendable, Hashable {
    public var id: String
    public var assetId: String
    public var name: String
    public var os: String
    public var arch: String
    public var version: String
    public var capabilities: [Capability]
    public var state: State
    public var queuedResults: Int
    public var droppedResults: Int
    public var enrolledAt: Date
    public var lastSeenAt: Date
    public var certificateExpiresAt: Date

    public init(id: String, assetId: String, name: String, os: String, arch: String, version: String, capabilities: [Capability], state: State, queuedResults: Int, droppedResults: Int, enrolledAt: Date, lastSeenAt: Date, certificateExpiresAt: Date) {
        self.id = id
        self.assetId = assetId
        self.name = name
        self.os = os
        self.arch = arch
        self.version = version
        self.capabilities = capabilities
        self.state = state
        self.queuedResults = queuedResults
        self.droppedResults = droppedResults
        self.enrolledAt = enrolledAt
        self.lastSeenAt = lastSeenAt
        self.certificateExpiresAt = certificateExpiresAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case assetId = "asset_id"
        case name
        case os
        case arch
        case version
        case capabilities
        case state
        case queuedResults = "queued_results"
        case droppedResults = "dropped_results"
        case enrolledAt = "enrolled_at"
        case lastSeenAt = "last_seen_at"
        case certificateExpiresAt = "certificate_expires_at"
    }

    public enum State: String, Word {
        case online = "online"
        case offline = "offline"
        case revoked = "revoked"
        /// A value that a newer server added.
        case unknown
    }
}

public struct Decision: Codable, Sendable, Hashable {
    public var outcome: Outcome
    public var reason: Reason
    public var detail: String

    public init(outcome: Outcome, reason: Reason, detail: String) {
        self.outcome = outcome
        self.reason = reason
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case outcome
        case reason
        case detail
    }

    public enum Outcome: String, Word {
        case denied = "denied"
        case needsApproval = "needs_approval"
        case allowed = "allowed"
        /// A value that a newer server added.
        case unknown
    }

    public enum Reason: String, Word {
        case allowed = "allowed"
        case approvalRequired = "approval_required"
        case scopeInvalid = "scope_invalid"
        case scopeRevoked = "scope_revoked"
        case scopeNotStarted = "scope_not_started"
        case scopeExpired = "scope_expired"
        case capabilityUnknown = "capability_unknown"
        case capabilityNotGranted = "capability_not_granted"
        case scopeReadOnly = "scope_read_only"
        case targetInvalid = "target_invalid"
        case targetForbidden = "target_forbidden"
        case targetExcluded = "target_excluded"
        case targetNotInScope = "target_not_in_scope"
        case nameUnresolved = "name_unresolved"
        case addressMismatch = "address_mismatch"
        /// A value that a newer server added.
        case unknown
    }
}

public enum OperationState: String, Word {
    case draft = "draft"
    case awaitingApproval = "awaiting_approval"
    case approved = "approved"
    case running = "running"
    case cancelling = "cancelling"
    case completed = "completed"
    case failed = "failed"
    case cancelled = "cancelled"
    case rejected = "rejected"
    case expired = "expired"
    /// A value that a newer server added.
    case unknown
}

public struct OperationInput: Codable, Sendable, Hashable {
    public var scopeId: String
    public var purpose: String
    public var tasks: [OperationTaskInput]
    public var limits: Limits
    public var expiresAt: Date

    public init(scopeId: String, purpose: String, tasks: [OperationTaskInput], limits: Limits, expiresAt: Date) {
        self.scopeId = scopeId
        self.purpose = purpose
        self.tasks = tasks
        self.limits = limits
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case scopeId = "scope_id"
        case purpose
        case tasks
        case limits
        case expiresAt = "expires_at"
    }
}

public struct SecurityOperation: Codable, Sendable, Hashable {
    public var id: String
    public var scopeId: String
    public var scopeVersion: Int
    public var requestedBy: Principal
    public var onBehalfOf: String?
    public var purpose: String
    public var tasks: [PlannedTask]
    public var limits: Limits
    public var state: OperationState
    public var digest: String
    public var expiresAt: Date
    public var createdAt: Date
    public var startedAt: Date?

    public init(id: String, scopeId: String, scopeVersion: Int, requestedBy: Principal, onBehalfOf: String? = nil, purpose: String, tasks: [PlannedTask], limits: Limits, state: OperationState, digest: String, expiresAt: Date, createdAt: Date, startedAt: Date? = nil) {
        self.id = id
        self.scopeId = scopeId
        self.scopeVersion = scopeVersion
        self.requestedBy = requestedBy
        self.onBehalfOf = onBehalfOf
        self.purpose = purpose
        self.tasks = tasks
        self.limits = limits
        self.state = state
        self.digest = digest
        self.expiresAt = expiresAt
        self.createdAt = createdAt
        self.startedAt = startedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case scopeId = "scope_id"
        case scopeVersion = "scope_version"
        case requestedBy = "requested_by"
        case onBehalfOf = "on_behalf_of"
        case purpose
        case tasks
        case limits
        case state
        case digest
        case expiresAt = "expires_at"
        case createdAt = "created_at"
        case startedAt = "started_at"
    }
}

public struct Approval: Codable, Sendable, Hashable {
    public var id: String
    public var operationId: String
    public var digest: String
    public var verdict: Verdict
    public var decidedBy: Principal?
    public var decidedAt: Date?
    public var reason: String?
    public var expiresAt: Date

    public init(id: String, operationId: String, digest: String, verdict: Verdict, decidedBy: Principal? = nil, decidedAt: Date? = nil, reason: String? = nil, expiresAt: Date) {
        self.id = id
        self.operationId = operationId
        self.digest = digest
        self.verdict = verdict
        self.decidedBy = decidedBy
        self.decidedAt = decidedAt
        self.reason = reason
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case operationId = "operation_id"
        case digest
        case verdict
        case decidedBy = "decided_by"
        case decidedAt = "decided_at"
        case reason
        case expiresAt = "expires_at"
    }

    public enum Verdict: String, Word {
        case pending = "pending"
        case granted = "granted"
        case refused = "refused"
        /// A value that a newer server added.
        case unknown
    }
}

public enum AssetKind: String, Word {
    case host = "host"
    case networkDevice = "network_device"
    case application = "application"
    case unknown = "unknown"
}

public enum Criticality: String, Word {
    case low = "low"
    case medium = "medium"
    case high = "high"
    case critical = "critical"
    /// A value that a newer server added.
    case unknown
}

public struct Asset: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var kind: AssetKind
    public var criticality: Criticality
    public var source: Source
    public var identifiers: [Identifier]
    public var agentId: String?
    public var createdAt: Date
    public var lastSeenAt: Date
    public var archived: Bool
    public var mergedInto: String?

    public init(id: String, name: String, kind: AssetKind, criticality: Criticality, source: Source, identifiers: [Identifier], agentId: String? = nil, createdAt: Date, lastSeenAt: Date, archived: Bool, mergedInto: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.criticality = criticality
        self.source = source
        self.identifiers = identifiers
        self.agentId = agentId
        self.createdAt = createdAt
        self.lastSeenAt = lastSeenAt
        self.archived = archived
        self.mergedInto = mergedInto
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case kind
        case criticality
        case source
        case identifiers
        case agentId = "agent_id"
        case createdAt = "created_at"
        case lastSeenAt = "last_seen_at"
        case archived
        case mergedInto = "merged_into"
    }

    public enum Source: String, Word {
        case agent = "agent"
        case observation = "observation"
        case `import` = "import"
        case `operator` = "operator"
        /// A value that a newer server added.
        case unknown
    }

    public struct Identifier: Codable, Sendable, Hashable {
        public var kind: Kind
        public var value: String

        public init(kind: Kind, value: String) {
            self.kind = kind
            self.value = value
        }

        enum CodingKeys: String, CodingKey {
            case kind
            case value
        }

        public enum Kind: String, Word {
            case machine = "machine"
            case mac = "mac"
            case ip = "ip"
            case hostname = "hostname"
            /// A value that a newer server added.
            case unknown
        }
    }
}

public enum Trust: String, Word {
    case unverified = "unverified"
    case declared = "declared"
    case inferred = "inferred"
    case observed = "observed"
    case confirmed = "confirmed"
    /// A value that a newer server added.
    case unknown
}

public struct ObservationSummary: Codable, Sendable, Hashable {
    public var id: String
    public var assetId: String
    public var type: String
    public var subject: String
    public var trust: Trust
    public var source: Source
    public var producer: String
    public var version: String
    public var producerId: String?
    public var operationId: String?
    public var taskId: String?
    public var observedAt: Date
    public var receivedAt: Date

    public init(id: String, assetId: String, type: String, subject: String, trust: Trust, source: Source, producer: String, version: String, producerId: String? = nil, operationId: String? = nil, taskId: String? = nil, observedAt: Date, receivedAt: Date) {
        self.id = id
        self.assetId = assetId
        self.type = type
        self.subject = subject
        self.trust = trust
        self.source = source
        self.producer = producer
        self.version = version
        self.producerId = producerId
        self.operationId = operationId
        self.taskId = taskId
        self.observedAt = observedAt
        self.receivedAt = receivedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case assetId = "asset_id"
        case type
        case subject
        case trust
        case source
        case producer
        case version
        case producerId = "producer_id"
        case operationId = "operation_id"
        case taskId = "task_id"
        case observedAt = "observed_at"
        case receivedAt = "received_at"
    }

    public enum Source: String, Word {
        case agent = "agent"
        case adapter = "adapter"
        case `import` = "import"
        case `operator` = "operator"
        case ai = "ai"
        /// A value that a newer server added.
        case unknown
    }
}

public struct Comparisons: Codable, Sendable, Hashable {
    public var items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case items
    }

    public struct Item: Codable, Sendable, Hashable {
        public var type: String
        public var subject: String
        public var currentObservationId: String
        public var observedAt: Date
        public var baselineObservationId: String?
        public var acceptedBy: String?
        public var acceptedAt: Date?
        public var changes: [Change]

        public init(type: String, subject: String, currentObservationId: String, observedAt: Date, baselineObservationId: String? = nil, acceptedBy: String? = nil, acceptedAt: Date? = nil, changes: [Change]) {
            self.type = type
            self.subject = subject
            self.currentObservationId = currentObservationId
            self.observedAt = observedAt
            self.baselineObservationId = baselineObservationId
            self.acceptedBy = acceptedBy
            self.acceptedAt = acceptedAt
            self.changes = changes
        }

        enum CodingKeys: String, CodingKey {
            case type
            case subject
            case currentObservationId = "current_observation_id"
            case observedAt = "observed_at"
            case baselineObservationId = "baseline_observation_id"
            case acceptedBy = "accepted_by"
            case acceptedAt = "accepted_at"
            case changes
        }

        public struct Change: Codable, Sendable, Hashable {
            public var item: String
            public var before: String
            public var after: String

            public init(item: String, before: String, after: String) {
                self.item = item
                self.before = before
                self.after = after
            }

            enum CodingKeys: String, CodingKey {
                case item
                case before
                case after
            }
        }
    }
}

public enum Severity: String, Word {
    case info = "info"
    case low = "low"
    case medium = "medium"
    case high = "high"
    case critical = "critical"
    /// A value that a newer server added.
    case unknown
}

public enum Confidence: String, Word {
    case low = "low"
    case medium = "medium"
    case high = "high"
    /// A value that a newer server added.
    case unknown
}

public enum Exploitability: String, Word {
    case unknown = "unknown"
    case noneKnown = "none_known"
    case publicExploit = "public_exploit"
    case exploitedInTheWild = "exploited_in_the_wild"
    case demonstratedInScope = "demonstrated_in_scope"
}

public enum FindingState: String, Word {
    case suspected = "suspected"
    case confirmed = "confirmed"
    case dismissed = "dismissed"
    case resolved = "resolved"
    /// A value that a newer server added.
    case unknown
}

public struct Finding: Codable, Sendable, Hashable {
    public var id: String
    public var assetId: String
    public var rule: String
    public var title: String
    public var detail: String
    public var remediation: String
    public var techniques: [String]
    public var severity: Severity
    public var confidence: Confidence
    public var exploitability: Exploitability
    public var coverage: Coverage
    public var state: FindingState
    public var firstSeenAt: Date
    public var lastSeenAt: Date
    public var clearedAt: Date?
    public var decision: Decision?

    public init(id: String, assetId: String, rule: String, title: String, detail: String, remediation: String, techniques: [String], severity: Severity, confidence: Confidence, exploitability: Exploitability, coverage: Coverage, state: FindingState, firstSeenAt: Date, lastSeenAt: Date, clearedAt: Date? = nil, decision: Decision? = nil) {
        self.id = id
        self.assetId = assetId
        self.rule = rule
        self.title = title
        self.detail = detail
        self.remediation = remediation
        self.techniques = techniques
        self.severity = severity
        self.confidence = confidence
        self.exploitability = exploitability
        self.coverage = coverage
        self.state = state
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.clearedAt = clearedAt
        self.decision = decision
    }

    enum CodingKeys: String, CodingKey {
        case id
        case assetId = "asset_id"
        case rule
        case title
        case detail
        case remediation
        case techniques
        case severity
        case confidence
        case exploitability
        case coverage
        case state
        case firstSeenAt = "first_seen_at"
        case lastSeenAt = "last_seen_at"
        case clearedAt = "cleared_at"
        case decision
    }

    public enum Coverage: String, Word {
        case unknown = "unknown"
        case partial = "partial"
        case complete = "complete"
    }

    public struct Decision: Codable, Sendable, Hashable {
        public var by: String
        public var at: Date
        public var reason: String

        public init(by: String, at: Date, reason: String) {
            self.by = by
            self.at = at
            self.reason = reason
        }

        enum CodingKeys: String, CodingKey {
            case by
            case at
            case reason
        }
    }
}

public struct DetailedFinding: Codable, Sendable, Hashable {
    public var id: String
    public var assetId: String
    public var rule: String
    public var title: String
    public var detail: String
    public var remediation: String
    public var techniques: [String]
    public var severity: Severity
    public var confidence: Confidence
    public var exploitability: Exploitability
    public var coverage: Coverage
    public var state: FindingState
    public var firstSeenAt: Date
    public var lastSeenAt: Date
    public var clearedAt: Date?
    public var decision: Decision?
    public var observationIds: [String]
    public var evidenceIds: [String]

    public init(id: String, assetId: String, rule: String, title: String, detail: String, remediation: String, techniques: [String], severity: Severity, confidence: Confidence, exploitability: Exploitability, coverage: Coverage, state: FindingState, firstSeenAt: Date, lastSeenAt: Date, clearedAt: Date? = nil, decision: Decision? = nil, observationIds: [String], evidenceIds: [String]) {
        self.id = id
        self.assetId = assetId
        self.rule = rule
        self.title = title
        self.detail = detail
        self.remediation = remediation
        self.techniques = techniques
        self.severity = severity
        self.confidence = confidence
        self.exploitability = exploitability
        self.coverage = coverage
        self.state = state
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.clearedAt = clearedAt
        self.decision = decision
        self.observationIds = observationIds
        self.evidenceIds = evidenceIds
    }

    enum CodingKeys: String, CodingKey {
        case id
        case assetId = "asset_id"
        case rule
        case title
        case detail
        case remediation
        case techniques
        case severity
        case confidence
        case exploitability
        case coverage
        case state
        case firstSeenAt = "first_seen_at"
        case lastSeenAt = "last_seen_at"
        case clearedAt = "cleared_at"
        case decision
        case observationIds = "observation_ids"
        case evidenceIds = "evidence_ids"
    }

    public enum Coverage: String, Word {
        case unknown = "unknown"
        case partial = "partial"
        case complete = "complete"
    }

    public struct Decision: Codable, Sendable, Hashable {
        public var by: String
        public var at: Date
        public var reason: String

        public init(by: String, at: Date, reason: String) {
            self.by = by
            self.at = at
            self.reason = reason
        }

        enum CodingKeys: String, CodingKey {
            case by
            case at
            case reason
        }
    }
}

public struct Known: Codable, Sendable, Hashable {
    public var id: String
    public var summary: String
    public var cvssScore: Double?
    public var cvssVector: String
    public var publicExploit: Bool
    public var exploited: Bool
    public var ransomware: Bool
    public var epss: Double?

    public init(id: String, summary: String, cvssScore: Double? = nil, cvssVector: String, publicExploit: Bool, exploited: Bool, ransomware: Bool, epss: Double? = nil) {
        self.id = id
        self.summary = summary
        self.cvssScore = cvssScore
        self.cvssVector = cvssVector
        self.publicExploit = publicExploit
        self.exploited = exploited
        self.ransomware = ransomware
        self.epss = epss
    }

    enum CodingKeys: String, CodingKey {
        case id
        case summary
        case cvssScore = "cvss_score"
        case cvssVector = "cvss_vector"
        case publicExploit = "public_exploit"
        case exploited
        case ransomware
        case epss
    }
}

public struct Tool: Codable, Sendable, Hashable {
    public var name: String
    public var version: String
    public var databaseAt: Date?

    public init(name: String, version: String, databaseAt: Date? = nil) {
        self.name = name
        self.version = version
        self.databaseAt = databaseAt
    }

    enum CodingKeys: String, CodingKey {
        case name
        case version
        case databaseAt = "database_at"
    }
}

public struct Feeds: Codable, Sendable, Hashable {
    public var enabled: Bool
    public var items: [Item]

    public init(enabled: Bool, items: [Item]) {
        self.enabled = enabled
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case items
    }

    public struct Item: Codable, Sendable, Hashable {
        public var name: String
        public var publishedAt: Date?
        public var checkedAt: Date
        public var updatedAt: Date?
        public var entries: Int
        public var stale: Bool
        public var error: String

        public init(name: String, publishedAt: Date? = nil, checkedAt: Date, updatedAt: Date? = nil, entries: Int, stale: Bool, error: String) {
            self.name = name
            self.publishedAt = publishedAt
            self.checkedAt = checkedAt
            self.updatedAt = updatedAt
            self.entries = entries
            self.stale = stale
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case name
            case publishedAt = "published_at"
            case checkedAt = "checked_at"
            case updatedAt = "updated_at"
            case entries
            case stale
            case error
        }
    }
}

public struct Indicator: Codable, Sendable, Hashable {
    public var id: String
    public var kind: Kind
    public var value: String
    public var source: String
    public var note: String
    public var expiresAt: Date
    public var createdBy: String
    public var createdAt: Date

    public init(id: String, kind: Kind, value: String, source: String, note: String, expiresAt: Date, createdBy: String, createdAt: Date) {
        self.id = id
        self.kind = kind
        self.value = value
        self.source = source
        self.note = note
        self.expiresAt = expiresAt
        self.createdBy = createdBy
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case value
        case source
        case note
        case expiresAt = "expires_at"
        case createdBy = "created_by"
        case createdAt = "created_at"
    }

    public enum Kind: String, Word {
        case ip = "ip"
        case domain = "domain"
        case sha256 = "sha256"
        /// A value that a newer server added.
        case unknown
    }
}

public struct Evidence: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var note: String
    public var collectedAt: Date?
    public var assetId: String?
    public var operationId: String?
    public var sha256: String
    public var format: Format
    public var size: Int
    public var addedBy: String
    public var addedAt: Date
    public var watchedBy: String
    public var verification: Verification?
    public var analysedAt: Date?
    public var destruction: Destruction?

    public init(id: String, name: String, note: String, collectedAt: Date? = nil, assetId: String? = nil, operationId: String? = nil, sha256: String, format: Format, size: Int, addedBy: String, addedAt: Date, watchedBy: String, verification: Verification? = nil, analysedAt: Date? = nil, destruction: Destruction? = nil) {
        self.id = id
        self.name = name
        self.note = note
        self.collectedAt = collectedAt
        self.assetId = assetId
        self.operationId = operationId
        self.sha256 = sha256
        self.format = format
        self.size = size
        self.addedBy = addedBy
        self.addedAt = addedAt
        self.watchedBy = watchedBy
        self.verification = verification
        self.analysedAt = analysedAt
        self.destruction = destruction
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case note
        case collectedAt = "collected_at"
        case assetId = "asset_id"
        case operationId = "operation_id"
        case sha256
        case format
        case size
        case addedBy = "added_by"
        case addedAt = "added_at"
        case watchedBy = "watched_by"
        case verification
        case analysedAt = "analysed_at"
        case destruction
    }

    public enum Format: String, Word {
        case pcap = "pcap"
        case pcapng = "pcapng"
        case flipper = "flipper"
        case text = "text"
        case other = "other"
        /// A value that a newer server added.
        case unknown
    }

    public struct Verification: Codable, Sendable, Hashable {
        public var intact: Bool
        public var at: Date

        public init(intact: Bool, at: Date) {
            self.intact = intact
            self.at = at
        }

        enum CodingKeys: String, CodingKey {
            case intact
            case at
        }
    }

    public struct Destruction: Codable, Sendable, Hashable {
        public var by: String
        public var at: Date
        public var reason: String

        public init(by: String, at: Date, reason: String) {
            self.by = by
            self.at = at
            self.reason = reason
        }

        enum CodingKeys: String, CodingKey {
            case by
            case at
            case reason
        }
    }
}

public struct EvidenceAnalysis: Codable, Sendable, Hashable {
    public var evidenceId: String
    public var version: String
    public var analysedBy: String
    public var analysedAt: Date
    public var capture: Capture?
    public var signal: Signal?
    public var assets: [Asset]
    public var watched: [Watched]
    public var limitations: [String]

    public init(evidenceId: String, version: String, analysedBy: String, analysedAt: Date, capture: Capture? = nil, signal: Signal? = nil, assets: [Asset], watched: [Watched], limitations: [String]) {
        self.evidenceId = evidenceId
        self.version = version
        self.analysedBy = analysedBy
        self.analysedAt = analysedAt
        self.capture = capture
        self.signal = signal
        self.assets = assets
        self.watched = watched
        self.limitations = limitations
    }

    enum CodingKeys: String, CodingKey {
        case evidenceId = "evidence_id"
        case version
        case analysedBy = "analysed_by"
        case analysedAt = "analysed_at"
        case capture
        case signal
        case assets
        case watched
        case limitations
    }

    public struct Asset: Codable, Sendable, Hashable {
        public var address: String
        public var assetId: String
        public var matchedBy: MatchedBy

        public init(address: String, assetId: String, matchedBy: MatchedBy) {
            self.address = address
            self.assetId = assetId
            self.matchedBy = matchedBy
        }

        enum CodingKeys: String, CodingKey {
            case address
            case assetId = "asset_id"
            case matchedBy = "matched_by"
        }

        public enum MatchedBy: String, Word {
            case mac = "mac"
            case ip = "ip"
            /// A value that a newer server added.
            case unknown
        }
    }

    public struct Watched: Codable, Sendable, Hashable {
        public var kind: Kind
        public var value: String
        public var source: String
        public var seen: String

        public init(kind: Kind, value: String, source: String, seen: String) {
            self.kind = kind
            self.value = value
            self.source = source
            self.seen = seen
        }

        enum CodingKeys: String, CodingKey {
            case kind
            case value
            case source
            case seen
        }

        public enum Kind: String, Word {
            case ip = "ip"
            case domain = "domain"
            /// A value that a newer server added.
            case unknown
        }
    }
}

public struct Capture: Codable, Sendable, Hashable {
    public var format: Format
    public var links: [String]
    public var packets: Int
    public var bytes: Int
    public var startedAt: Date?
    public var endedAt: Date?
    public var complete: Bool
    public var unreadPackets: Int
    public var protocols: [ProtocolValue]
    public var hosts: [Host]
    public var conversations: [Conversation]
    public var names: [Name]
    public var exposures: [Exposure]
    public var timeline: Timeline
    public var omitted: Omitted

    public init(format: Format, links: [String], packets: Int, bytes: Int, startedAt: Date? = nil, endedAt: Date? = nil, complete: Bool, unreadPackets: Int, protocols: [ProtocolValue], hosts: [Host], conversations: [Conversation], names: [Name], exposures: [Exposure], timeline: Timeline, omitted: Omitted) {
        self.format = format
        self.links = links
        self.packets = packets
        self.bytes = bytes
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.complete = complete
        self.unreadPackets = unreadPackets
        self.protocols = protocols
        self.hosts = hosts
        self.conversations = conversations
        self.names = names
        self.exposures = exposures
        self.timeline = timeline
        self.omitted = omitted
    }

    enum CodingKeys: String, CodingKey {
        case format
        case links
        case packets
        case bytes
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case complete
        case unreadPackets = "unread_packets"
        case protocols
        case hosts
        case conversations
        case names
        case exposures
        case timeline
        case omitted
    }

    public enum Format: String, Word {
        case pcap = "pcap"
        case pcapng = "pcapng"
        /// A value that a newer server added.
        case unknown
    }

    public struct ProtocolValue: Codable, Sendable, Hashable {
        public var name: String
        public var packets: Int
        public var bytes: Int

        public init(name: String, packets: Int, bytes: Int) {
            self.name = name
            self.packets = packets
            self.bytes = bytes
        }

        enum CodingKeys: String, CodingKey {
            case name
            case packets
            case bytes
        }
    }

    public struct Host: Codable, Sendable, Hashable {
        public var address: String
        public var macs: [String]
        public var names: [String]
        public var sentBytes: Int
        public var receivedBytes: Int
        public var firstSeenAt: Date?
        public var lastSeenAt: Date?

        public init(address: String, macs: [String], names: [String], sentBytes: Int, receivedBytes: Int, firstSeenAt: Date? = nil, lastSeenAt: Date? = nil) {
            self.address = address
            self.macs = macs
            self.names = names
            self.sentBytes = sentBytes
            self.receivedBytes = receivedBytes
            self.firstSeenAt = firstSeenAt
            self.lastSeenAt = lastSeenAt
        }

        enum CodingKeys: String, CodingKey {
            case address
            case macs
            case names
            case sentBytes = "sent_bytes"
            case receivedBytes = "received_bytes"
            case firstSeenAt = "first_seen_at"
            case lastSeenAt = "last_seen_at"
        }
    }

    public struct Conversation: Codable, Sendable, Hashable {
        public var client: String
        public var server: String
        public var transport: Transport
        public var port: Int
        public var names: [String]
        public var packets: Int
        public var bytes: Int
        public var firstSeenAt: Date?
        public var lastSeenAt: Date?

        public init(client: String, server: String, transport: Transport, port: Int, names: [String], packets: Int, bytes: Int, firstSeenAt: Date? = nil, lastSeenAt: Date? = nil) {
            self.client = client
            self.server = server
            self.transport = transport
            self.port = port
            self.names = names
            self.packets = packets
            self.bytes = bytes
            self.firstSeenAt = firstSeenAt
            self.lastSeenAt = lastSeenAt
        }

        enum CodingKeys: String, CodingKey {
            case client
            case server
            case transport
            case port
            case names
            case packets
            case bytes
            case firstSeenAt = "first_seen_at"
            case lastSeenAt = "last_seen_at"
        }

        public enum Transport: String, Word {
            case tcp = "tcp"
            case udp = "udp"
            /// A value that a newer server added.
            case unknown
        }
    }

    public struct Name: Codable, Sendable, Hashable {
        public var name: String
        public var count: Int
        public var askedBy: [String]
        public var answers: [String]
        public var firstSeenAt: Date?

        public init(name: String, count: Int, askedBy: [String], answers: [String], firstSeenAt: Date? = nil) {
            self.name = name
            self.count = count
            self.askedBy = askedBy
            self.answers = answers
            self.firstSeenAt = firstSeenAt
        }

        enum CodingKeys: String, CodingKey {
            case name
            case count
            case askedBy = "asked_by"
            case answers
            case firstSeenAt = "first_seen_at"
        }
    }

    public struct Exposure: Codable, Sendable, Hashable {
        public var `protocol`: String
        public var what: What
        public var client: String
        public var server: String
        public var port: Int
        public var count: Int
        public var firstSeenAt: Date?

        public init(`protocol`: String, what: What, client: String, server: String, port: Int, count: Int, firstSeenAt: Date? = nil) {
            self.protocol = `protocol`
            self.what = what
            self.client = client
            self.server = server
            self.port = port
            self.count = count
            self.firstSeenAt = firstSeenAt
        }

        enum CodingKeys: String, CodingKey {
            case `protocol`
            case what
            case client
            case server
            case port
            case count
            case firstSeenAt = "first_seen_at"
        }

        public enum What: String, Word {
            case credentials = "credentials"
            case session = "session"
            /// A value that a newer server added.
            case unknown
        }
    }

    public struct Timeline: Codable, Sendable, Hashable {
        public var periodSeconds: Int
        public var packets: [Int]

        public init(periodSeconds: Int, packets: [Int]) {
            self.periodSeconds = periodSeconds
            self.packets = packets
        }

        enum CodingKeys: String, CodingKey {
            case periodSeconds = "period_seconds"
            case packets
        }
    }

    public struct Omitted: Codable, Sendable, Hashable {
        public var hosts: Int
        public var conversations: Int
        public var names: Int
        public var exposures: Int

        public init(hosts: Int, conversations: Int, names: Int, exposures: Int) {
            self.hosts = hosts
            self.conversations = conversations
            self.names = names
            self.exposures = exposures
        }

        enum CodingKeys: String, CodingKey {
            case hosts
            case conversations
            case names
            case exposures
        }
    }
}

public struct Signal: Codable, Sendable, Hashable {
    public var format: String
    public var kind: Kind
    public var fileType: String
    public var fileVersion: String
    public var technology: String
    public var details: [Detail]
    public var hidden: [String]
    public var buttons: [String]
    public var opinion: Opinion?
    public var complete: Bool

    public init(format: String, kind: Kind, fileType: String, fileVersion: String, technology: String, details: [Detail], hidden: [String], buttons: [String], opinion: Opinion? = nil, complete: Bool) {
        self.format = format
        self.kind = kind
        self.fileType = fileType
        self.fileVersion = fileVersion
        self.technology = technology
        self.details = details
        self.hidden = hidden
        self.buttons = buttons
        self.opinion = opinion
        self.complete = complete
    }

    enum CodingKeys: String, CodingKey {
        case format
        case kind
        case fileType = "file_type"
        case fileVersion = "file_version"
        case technology
        case details
        case hidden
        case buttons
        case opinion
        case complete
    }

    public enum Kind: String, Word {
        case nfc = "nfc"
        case rfid = "rfid"
        case ibutton = "ibutton"
        case subghz = "subghz"
        case infrared = "infrared"
        case other = "other"
        /// A value that a newer server added.
        case unknown
    }

    public struct Detail: Codable, Sendable, Hashable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }

        enum CodingKeys: String, CodingKey {
            case name
            case value
        }
    }

    public struct Opinion: Codable, Sendable, Hashable {
        public var level: Level
        public var reason: String

        public init(level: Level, reason: String) {
            self.level = level
            self.reason = reason
        }

        enum CodingKeys: String, CodingKey {
            case level
            case reason
        }

        public enum Level: String, Word {
            case weak = "weak"
            case depends = "depends"
            /// A value that a newer server added.
            case unknown
        }
    }
}

public struct Report: Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var language: Language
    public var sha256: String
    public var size: Int
    public var createdBy: String
    public var createdAt: Date

    public init(id: String, title: String, language: Language, sha256: String, size: Int, createdBy: String, createdAt: Date) {
        self.id = id
        self.title = title
        self.language = language
        self.sha256 = sha256
        self.size = size
        self.createdBy = createdBy
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case language
        case sha256
        case size
        case createdBy = "created_by"
        case createdAt = "created_at"
    }

    public enum Language: String, Word {
        case en = "en"
        case fr = "fr"
        /// A value that a newer server added.
        case unknown
    }
}

public struct AutomationInput: Codable, Sendable, Hashable {
    public var name: String
    public var enabled: Bool
    public var trigger: AutomationTrigger
    public var action: AutomationAction

    public init(name: String, enabled: Bool, trigger: AutomationTrigger, action: AutomationAction) {
        self.name = name
        self.enabled = enabled
        self.trigger = trigger
        self.action = action
    }

    enum CodingKeys: String, CodingKey {
        case name
        case enabled
        case trigger
        case action
    }
}

public struct AutomationTrigger: Codable, Sendable, Hashable {
    public var on: On
    public var everyHours: Int
    public var families: [Family]?
    public var minSeverity: MinSeverity?

    public init(on: On, everyHours: Int, families: [Family]? = nil, minSeverity: MinSeverity? = nil) {
        self.on = on
        self.everyHours = everyHours
        self.families = families
        self.minSeverity = minSeverity
    }

    enum CodingKeys: String, CodingKey {
        case on
        case everyHours = "every_hours"
        case families
        case minSeverity = "min_severity"
    }

    public enum On: String, Word {
        case schedule = "schedule"
        case finding = "finding"
        case baseline = "baseline"
        /// A value that a newer server added.
        case unknown
    }

    public enum Family: String, Word {
        case config = "config"
        case vuln = "vuln"
        case detect = "detect"
        case web = "web"
        /// A value that a newer server added.
        case unknown
    }

    public enum MinSeverity: String, Word {
        case info = "info"
        case low = "low"
        case medium = "medium"
        case high = "high"
        case critical = "critical"
        /// A value that a newer server added.
        case unknown
    }
}

public struct AutomationAction: Codable, Sendable, Hashable {
    public var scopeId: String
    public var purpose: String
    public var tasks: [AutomationTask]
    public var limits: Limits
    public var expiresAfterHours: Int

    public init(scopeId: String, purpose: String, tasks: [AutomationTask], limits: Limits, expiresAfterHours: Int) {
        self.scopeId = scopeId
        self.purpose = purpose
        self.tasks = tasks
        self.limits = limits
        self.expiresAfterHours = expiresAfterHours
    }

    enum CodingKeys: String, CodingKey {
        case scopeId = "scope_id"
        case purpose
        case tasks
        case limits
        case expiresAfterHours = "expires_after_hours"
    }
}

public struct AutomationTask: Codable, Sendable, Hashable {
    public var capability: Capability
    public var assetId: String?
    public var host: String?
    public var agentId: String?
    public var parameters: [String: JSONValue]?

    public init(capability: Capability, assetId: String? = nil, host: String? = nil, agentId: String? = nil, parameters: [String: JSONValue]? = nil) {
        self.capability = capability
        self.assetId = assetId
        self.host = host
        self.agentId = agentId
        self.parameters = parameters
    }

    enum CodingKeys: String, CodingKey {
        case capability
        case assetId = "asset_id"
        case host
        case agentId = "agent_id"
        case parameters
    }
}

public struct Automation: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var enabled: Bool
    public var trigger: AutomationTrigger
    public var action: AutomationAction
    public var author: String
    public var createdAt: Date
    public var updatedAt: Date
    public var archivedAt: Date?
    public var pausedReason: PausedReason?
    public var nextRunAt: Date?
    public var lastRun: LastRun?

    public init(id: String, name: String, enabled: Bool, trigger: AutomationTrigger, action: AutomationAction, author: String, createdAt: Date, updatedAt: Date, archivedAt: Date? = nil, pausedReason: PausedReason? = nil, nextRunAt: Date? = nil, lastRun: LastRun? = nil) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.trigger = trigger
        self.action = action
        self.author = author
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.archivedAt = archivedAt
        self.pausedReason = pausedReason
        self.nextRunAt = nextRunAt
        self.lastRun = lastRun
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case enabled
        case trigger
        case action
        case author
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case archivedAt = "archived_at"
        case pausedReason = "paused_reason"
        case nextRunAt = "next_run_at"
        case lastRun = "last_run"
    }

    public enum PausedReason: String, Word {
        case emergencyStop = "emergency_stop"
        case tooManyFailures = "too_many_failures"
        case authorNotAllowed = "author_not_allowed"
        /// A value that a newer server added.
        case unknown
    }

    public struct LastRun: Codable, Sendable, Hashable {
        public var at: Date
        public var operations: Int
        public var error: Error?

        public init(at: Date, operations: Int, error: Error? = nil) {
            self.at = at
            self.operations = operations
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case at
            case operations
            case error
        }

        public struct Error: Codable, Sendable, Hashable {
            public var code: String
            public var detail: String

            public init(code: String, detail: String) {
                self.code = code
                self.detail = detail
            }

            enum CodingKeys: String, CodingKey {
                case code
                case detail
            }
        }
    }
}

public enum AiTask: String, Word {
    case explainFinding = "explain_finding"
    case triageAsset = "triage_asset"
    case explainEvidence = "explain_evidence"
    case debriefExercise = "debrief_exercise"
    /// A value that a newer server added.
    case unknown
}

public enum AiLocation: String, Word {
    case local = "local"
    case device = "device"
    case remote = "remote"
    /// A value that a newer server added.
    case unknown
}

public struct AiProviders: Codable, Sendable, Hashable {
    public var items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case items
    }

    public struct Item: Codable, Sendable, Hashable {
        public var name: String
        public var location: AiLocation
        public var model: String
        public var available: Bool

        public init(name: String, location: AiLocation, model: String, available: Bool) {
            self.name = name
            self.location = location
            self.model = model
            self.available = available
        }

        enum CodingKeys: String, CodingKey {
            case name
            case location
            case model
            case available
        }
    }
}

public struct AiPrompt: Codable, Sendable, Hashable {
    public var sha256: String
    public var system: String
    public var user: String
    public var schema: [String: JSONValue]
    public var aliases: [String: String]

    public init(sha256: String, system: String, user: String, schema: [String: JSONValue], aliases: [String: String]) {
        self.sha256 = sha256
        self.system = system
        self.user = user
        self.schema = schema
        self.aliases = aliases
    }

    enum CodingKeys: String, CodingKey {
        case sha256
        case system
        case user
        case schema
        case aliases
    }
}

public struct AiAnalysis: Codable, Sendable, Hashable {
    public var id: String
    public var task: AiTask
    public var subject: Subject
    public var language: Language
    public var provider: String
    public var location: AiLocation
    public var model: String
    public var answeredBy: String
    public var state: State
    public var requestedBy: String
    public var requestedAt: Date
    public var consent: Consent?
    public var startedAt: Date?
    public var finishedAt: Date?
    public var promptVersion: String
    public var promptSha256: String
    public var removedSecrets: Int
    public var omittedItems: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var sources: [Source]
    public var result: AiResult?
    public var warnings: [Warning]
    public var error: Error?

    public init(id: String, task: AiTask, subject: Subject, language: Language, provider: String, location: AiLocation, model: String, answeredBy: String, state: State, requestedBy: String, requestedAt: Date, consent: Consent? = nil, startedAt: Date? = nil, finishedAt: Date? = nil, promptVersion: String, promptSha256: String, removedSecrets: Int, omittedItems: Int, inputTokens: Int, outputTokens: Int, sources: [Source], result: AiResult? = nil, warnings: [Warning], error: Error? = nil) {
        self.id = id
        self.task = task
        self.subject = subject
        self.language = language
        self.provider = provider
        self.location = location
        self.model = model
        self.answeredBy = answeredBy
        self.state = state
        self.requestedBy = requestedBy
        self.requestedAt = requestedAt
        self.consent = consent
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.promptVersion = promptVersion
        self.promptSha256 = promptSha256
        self.removedSecrets = removedSecrets
        self.omittedItems = omittedItems
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.sources = sources
        self.result = result
        self.warnings = warnings
        self.error = error
    }

    enum CodingKeys: String, CodingKey {
        case id
        case task
        case subject
        case language
        case provider
        case location
        case model
        case answeredBy = "answered_by"
        case state
        case requestedBy = "requested_by"
        case requestedAt = "requested_at"
        case consent
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case promptVersion = "prompt_version"
        case promptSha256 = "prompt_sha256"
        case removedSecrets = "removed_secrets"
        case omittedItems = "omitted_items"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case sources
        case result
        case warnings
        case error
    }

    public struct Subject: Codable, Sendable, Hashable {
        public var type: TypeValue
        public var id: String

        public init(type: TypeValue, id: String) {
            self.type = type
            self.id = id
        }

        enum CodingKeys: String, CodingKey {
            case type
            case id
        }

        public enum TypeValue: String, Word {
            case finding = "finding"
            case asset = "asset"
            case evidence = "evidence"
            case operation = "operation"
            /// A value that a newer server added.
            case unknown
        }
    }

    public enum Language: String, Word {
        case en = "en"
        case fr = "fr"
        /// A value that a newer server added.
        case unknown
    }

    public enum State: String, Word {
        case awaitingConsent = "awaiting_consent"
        case awaitingDevice = "awaiting_device"
        case queued = "queued"
        case running = "running"
        case done = "done"
        case failed = "failed"
        case cancelled = "cancelled"
        /// A value that a newer server added.
        case unknown
    }

    public struct Consent: Codable, Sendable, Hashable {
        public var by: String
        public var at: Date

        public init(by: String, at: Date) {
            self.by = by
            self.at = at
        }

        enum CodingKeys: String, CodingKey {
            case by
            case at
        }
    }

    public struct Source: Codable, Sendable, Hashable {
        public var item: String
        public var type: String
        public var id: String

        public init(item: String, type: String, id: String) {
            self.item = item
            self.type = type
            self.id = id
        }

        enum CodingKeys: String, CodingKey {
            case item
            case type
            case id
        }
    }

    public struct Warning: Codable, Sendable, Hashable {
        public var kind: Kind
        public var value: String

        public init(kind: Kind, value: String) {
            self.kind = kind
            self.value = value
        }

        enum CodingKeys: String, CodingKey {
            case kind
            case value
        }

        public enum Kind: String, Word {
            case notInTheData = "not_in_the_data"
            case link = "link"
            case riskyCommand = "risky_command"
            case instructionsInTheData = "instructions_in_the_data"
            /// A value that a newer server added.
            case unknown
        }
    }

    public struct Error: Codable, Sendable, Hashable {
        public var code: String
        public var detail: String

        public init(code: String, detail: String) {
            self.code = code
            self.detail = detail
        }

        enum CodingKeys: String, CodingKey {
            case code
            case detail
        }
    }
}

public struct AiResult: Codable, Sendable, Hashable {
    public var summary: String
    public var claims: [Claim]
    public var nextSteps: [NextStep]
    public var limitations: [String]

    public init(summary: String, claims: [Claim], nextSteps: [NextStep], limitations: [String]) {
        self.summary = summary
        self.claims = claims
        self.nextSteps = nextSteps
        self.limitations = limitations
    }

    enum CodingKeys: String, CodingKey {
        case summary
        case claims
        case nextSteps = "next_steps"
        case limitations
    }

    public struct Claim: Codable, Sendable, Hashable {
        public var statement: String
        public var kind: Kind
        public var evidence: [String]
        public var confidence: Confidence

        public init(statement: String, kind: Kind, evidence: [String], confidence: Confidence) {
            self.statement = statement
            self.kind = kind
            self.evidence = evidence
            self.confidence = confidence
        }

        enum CodingKeys: String, CodingKey {
            case statement
            case kind
            case evidence
            case confidence
        }

        public enum Kind: String, Word {
            case fact = "fact"
            case inference = "inference"
            case context = "context"
            /// A value that a newer server added.
            case unknown
        }

        public enum Confidence: String, Word {
            case low = "low"
            case medium = "medium"
            case high = "high"
            /// A value that a newer server added.
            case unknown
        }
    }

    public struct NextStep: Codable, Sendable, Hashable {
        public var action: String
        public var reason: String
        public var evidence: [String]

        public init(action: String, reason: String, evidence: [String]) {
            self.action = action
            self.reason = reason
            self.evidence = evidence
        }

        enum CodingKeys: String, CodingKey {
            case action
            case reason
            case evidence
        }
    }
}

public enum RiskLevel: String, Word {
    case notAssessed = "not_assessed"
    case nothing = "none"
    case low = "low"
    case medium = "medium"
    case high = "high"
    case critical = "critical"
    /// A value that a newer server added.
    case unknown
}

public struct RankedAsset: Codable, Sendable, Hashable {
    public var assetId: String
    public var name: String
    public var kind: AssetKind
    public var criticality: Criticality
    public var score: Int?
    public var level: RiskLevel
    public var openFindings: Int
    public var worst: String?

    public init(assetId: String, name: String, kind: AssetKind, criticality: Criticality, score: Int? = nil, level: RiskLevel, openFindings: Int, worst: String? = nil) {
        self.assetId = assetId
        self.name = name
        self.kind = kind
        self.criticality = criticality
        self.score = score
        self.level = level
        self.openFindings = openFindings
        self.worst = worst
    }

    enum CodingKeys: String, CodingKey {
        case assetId = "asset_id"
        case name
        case kind
        case criticality
        case score
        case level
        case openFindings = "open_findings"
        case worst
    }
}

public struct SeverityCounts: Codable, Sendable, Hashable {
    public var info: Int
    public var low: Int
    public var medium: Int
    public var high: Int
    public var critical: Int

    public init(info: Int, low: Int, medium: Int, high: Int, critical: Int) {
        self.info = info
        self.low = low
        self.medium = medium
        self.high = high
        self.critical = critical
    }

    enum CodingKeys: String, CodingKey {
        case info
        case low
        case medium
        case high
        case critical
    }
}

public struct Summary: Codable, Sendable, Hashable {
    public var computedAt: Date
    public var assetsByLevel: AssetsByLevel
    public var urgent: [RankedAsset]
    public var openFindings: SeverityCounts
    public var toReview: Int
    public var newFindings: [NewFinding]
    public var agents: Agents
    public var operations: Operations
    public var pausedAutomations: Int

    public init(computedAt: Date, assetsByLevel: AssetsByLevel, urgent: [RankedAsset], openFindings: SeverityCounts, toReview: Int, newFindings: [NewFinding], agents: Agents, operations: Operations, pausedAutomations: Int) {
        self.computedAt = computedAt
        self.assetsByLevel = assetsByLevel
        self.urgent = urgent
        self.openFindings = openFindings
        self.toReview = toReview
        self.newFindings = newFindings
        self.agents = agents
        self.operations = operations
        self.pausedAutomations = pausedAutomations
    }

    enum CodingKeys: String, CodingKey {
        case computedAt = "computed_at"
        case assetsByLevel = "assets_by_level"
        case urgent
        case openFindings = "open_findings"
        case toReview = "to_review"
        case newFindings = "new_findings"
        case agents
        case operations
        case pausedAutomations = "paused_automations"
    }

    public struct AssetsByLevel: Codable, Sendable, Hashable {
        public var notAssessed: Int
        public var none: Int
        public var low: Int
        public var medium: Int
        public var high: Int
        public var critical: Int

        public init(notAssessed: Int, none: Int, low: Int, medium: Int, high: Int, critical: Int) {
            self.notAssessed = notAssessed
            self.none = none
            self.low = low
            self.medium = medium
            self.high = high
            self.critical = critical
        }

        enum CodingKeys: String, CodingKey {
            case notAssessed = "not_assessed"
            case none
            case low
            case medium
            case high
            case critical
        }
    }

    public struct NewFinding: Codable, Sendable, Hashable {
        public var info: Int
        public var low: Int
        public var medium: Int
        public var high: Int
        public var critical: Int
        public var day: String

        public init(info: Int, low: Int, medium: Int, high: Int, critical: Int, day: String) {
            self.info = info
            self.low = low
            self.medium = medium
            self.high = high
            self.critical = critical
            self.day = day
        }

        enum CodingKeys: String, CodingKey {
            case info
            case low
            case medium
            case high
            case critical
            case day
        }
    }

    public struct Agents: Codable, Sendable, Hashable {
        public var online: Int
        public var offline: Int

        public init(online: Int, offline: Int) {
            self.online = online
            self.offline = offline
        }

        enum CodingKeys: String, CodingKey {
            case online
            case offline
        }
    }

    public struct Operations: Codable, Sendable, Hashable {
        public var awaitingApproval: Int
        public var active: Int

        public init(awaitingApproval: Int, active: Int) {
            self.awaitingApproval = awaitingApproval
            self.active = active
        }

        enum CodingKeys: String, CodingKey {
            case awaitingApproval = "awaiting_approval"
            case active
        }
    }
}

public struct AssetRisk: Codable, Sendable, Hashable {
    public var assetId: String
    public var name: String
    public var formula: String
    public var score: Int?
    public var level: RiskLevel
    public var criticality: Criticality
    public var factors: [Factor]
    public var coverage: [Coverage]
    public var computedAt: Date

    public init(assetId: String, name: String, formula: String, score: Int? = nil, level: RiskLevel, criticality: Criticality, factors: [Factor], coverage: [Coverage], computedAt: Date) {
        self.assetId = assetId
        self.name = name
        self.formula = formula
        self.score = score
        self.level = level
        self.criticality = criticality
        self.factors = factors
        self.coverage = coverage
        self.computedAt = computedAt
    }

    enum CodingKeys: String, CodingKey {
        case assetId = "asset_id"
        case name
        case formula
        case score
        case level
        case criticality
        case factors
        case coverage
        case computedAt = "computed_at"
    }

    public struct Factor: Codable, Sendable, Hashable {
        public var findingId: String
        public var rule: String
        public var title: String
        public var points: Int
        public var severity: Severity
        public var confidence: Confidence
        public var exploitability: Exploitability
        public var state: FindingState

        public init(findingId: String, rule: String, title: String, points: Int, severity: Severity, confidence: Confidence, exploitability: Exploitability, state: FindingState) {
            self.findingId = findingId
            self.rule = rule
            self.title = title
            self.points = points
            self.severity = severity
            self.confidence = confidence
            self.exploitability = exploitability
            self.state = state
        }

        enum CodingKeys: String, CodingKey {
            case findingId = "finding_id"
            case rule
            case title
            case points
            case severity
            case confidence
            case exploitability
            case state
        }
    }

    public struct Coverage: Codable, Sendable, Hashable {
        public var name: Name
        public var examinedAt: Date?
        public var stale: Bool

        public init(name: Name, examinedAt: Date? = nil, stale: Bool) {
            self.name = name
            self.examinedAt = examinedAt
            self.stale = stale
        }

        enum CodingKeys: String, CodingKey {
            case name
            case examinedAt = "examined_at"
            case stale
        }

        public enum Name: String, Word {
            case configuration = "configuration"
            case packages = "packages"
            case services = "services"
            case network = "network"
            case ports = "ports"
            /// A value that a newer server added.
            case unknown
        }
    }
}

public struct Event: Codable, Sendable, Hashable {
    public var envelope: String
    public var id: String
    public var type: String
    public var workspaceId: String
    public var occurredAt: Date
    public var actor: Principal
    public var subject: Subject
    public var data: [String: String]

    public init(envelope: String, id: String, type: String, workspaceId: String, occurredAt: Date, actor: Principal, subject: Subject, data: [String: String]) {
        self.envelope = envelope
        self.id = id
        self.type = type
        self.workspaceId = workspaceId
        self.occurredAt = occurredAt
        self.actor = actor
        self.subject = subject
        self.data = data
    }

    enum CodingKeys: String, CodingKey {
        case envelope
        case id
        case type
        case workspaceId = "workspace_id"
        case occurredAt = "occurred_at"
        case actor
        case subject
        case data
    }

    public struct Subject: Codable, Sendable, Hashable {
        public var type: String
        public var id: String

        public init(type: String, id: String) {
            self.type = type
            self.id = id
        }

        enum CodingKeys: String, CodingKey {
            case type
            case id
        }
    }
}

public struct AuditEvent: Codable, Sendable, Hashable {
    public var sequence: Int
    public var at: Date
    public var actor: Principal
    public var action: String
    public var subjectType: String
    public var subjectId: String
    public var outcome: Outcome
    public var details: [String: String]
    public var previousHash: String
    public var hash: String

    public init(sequence: Int, at: Date, actor: Principal, action: String, subjectType: String, subjectId: String, outcome: Outcome, details: [String: String], previousHash: String, hash: String) {
        self.sequence = sequence
        self.at = at
        self.actor = actor
        self.action = action
        self.subjectType = subjectType
        self.subjectId = subjectId
        self.outcome = outcome
        self.details = details
        self.previousHash = previousHash
        self.hash = hash
    }

    enum CodingKeys: String, CodingKey {
        case sequence
        case at
        case actor
        case action
        case subjectType = "subject_type"
        case subjectId = "subject_id"
        case outcome
        case details
        case previousHash = "previous_hash"
        case hash
    }

    public enum Outcome: String, Word {
        case succeeded = "succeeded"
        case refused = "refused"
        case failed = "failed"
        /// A value that a newer server added.
        case unknown
    }
}

public struct SignedIn: Codable, Sendable, Hashable {
    public var token: String
    public var expiresAt: Date
    public var user: User

    public init(token: String, expiresAt: Date, user: User) {
        self.token = token
        self.expiresAt = expiresAt
        self.user = user
    }

    enum CodingKeys: String, CodingKey {
        case token
        case expiresAt = "expires_at"
        case user
    }
}

public struct CurrentSession: Codable, Sendable, Hashable {
    public var user: User
    public var expiresAt: Date
    public var memberships: [Membership]

    public init(user: User, expiresAt: Date, memberships: [Membership]) {
        self.user = user
        self.expiresAt = expiresAt
        self.memberships = memberships
    }

    enum CodingKeys: String, CodingKey {
        case user
        case expiresAt = "expires_at"
        case memberships
    }
}

public struct Invitation: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var token: String
    public var url: String
    public var authorityFingerprint: String
    public var expiresAt: Date

    public init(id: String, name: String, token: String, url: String, authorityFingerprint: String, expiresAt: Date) {
        self.id = id
        self.name = name
        self.token = token
        self.url = url
        self.authorityFingerprint = authorityFingerprint
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case token
        case url
        case authorityFingerprint = "authority_fingerprint"
        case expiresAt = "expires_at"
    }
}

public struct Stopped: Codable, Sendable, Hashable {
    public var cancelled: Int
    public var cancelling: Int
    public var paused: Int

    public init(cancelled: Int, cancelling: Int, paused: Int) {
        self.cancelled = cancelled
        self.cancelling = cancelling
        self.paused = paused
    }

    enum CodingKeys: String, CodingKey {
        case cancelled
        case cancelling
        case paused
    }
}

public struct Ranking: Codable, Sendable, Hashable {
    public var formula: String
    public var computedAt: Date
    public var items: [RankedAsset]
    public var omitted: Int

    public init(formula: String, computedAt: Date, items: [RankedAsset], omitted: Int) {
        self.formula = formula
        self.computedAt = computedAt
        self.items = items
        self.omitted = omitted
    }

    enum CodingKeys: String, CodingKey {
        case formula
        case computedAt = "computed_at"
        case items
        case omitted
    }
}

public struct Network: Codable, Sendable, Hashable {
    public var links: [Link]

    public init(links: [Link]) {
        self.links = links
    }

    enum CodingKeys: String, CodingKey {
        case links
    }

    public struct Link: Codable, Sendable, Hashable {
        public var from: String
        public var to: String
        public var gateway: Bool
        public var interface: String
        public var observedAt: Date

        public init(from: String, to: String, gateway: Bool, interface: String, observedAt: Date) {
            self.from = from
            self.to = to
            self.gateway = gateway
            self.interface = interface
            self.observedAt = observedAt
        }

        enum CodingKeys: String, CodingKey {
            case from
            case to
            case gateway
            case interface
            case observedAt = "observed_at"
        }
    }
}

public struct DetailedObservation: Codable, Sendable, Hashable {
    public var id: String
    public var assetId: String
    public var type: String
    public var subject: String
    public var trust: Trust
    public var source: Source
    public var producer: String
    public var version: String
    public var producerId: String?
    public var operationId: String?
    public var taskId: String?
    public var observedAt: Date
    public var receivedAt: Date
    public var data: [String: JSONValue]

    public init(id: String, assetId: String, type: String, subject: String, trust: Trust, source: Source, producer: String, version: String, producerId: String? = nil, operationId: String? = nil, taskId: String? = nil, observedAt: Date, receivedAt: Date, data: [String: JSONValue]) {
        self.id = id
        self.assetId = assetId
        self.type = type
        self.subject = subject
        self.trust = trust
        self.source = source
        self.producer = producer
        self.version = version
        self.producerId = producerId
        self.operationId = operationId
        self.taskId = taskId
        self.observedAt = observedAt
        self.receivedAt = receivedAt
        self.data = data
    }

    enum CodingKeys: String, CodingKey {
        case id
        case assetId = "asset_id"
        case type
        case subject
        case trust
        case source
        case producer
        case version
        case producerId = "producer_id"
        case operationId = "operation_id"
        case taskId = "task_id"
        case observedAt = "observed_at"
        case receivedAt = "received_at"
        case data
    }

    public enum Source: String, Word {
        case agent = "agent"
        case adapter = "adapter"
        case `import` = "import"
        case `operator` = "operator"
        case ai = "ai"
        /// A value that a newer server added.
        case unknown
    }
}

public struct AssetVulnerabilities: Codable, Sendable, Hashable {
    public var ecosystem: String
    public var compared: Bool
    public var why: String
    public var observedAt: Date?
    public var notCompared: [String: String]
    public var scans: [Scan]
    public var items: [Item]

    public init(ecosystem: String, compared: Bool, why: String, observedAt: Date? = nil, notCompared: [String: String], scans: [Scan], items: [Item]) {
        self.ecosystem = ecosystem
        self.compared = compared
        self.why = why
        self.observedAt = observedAt
        self.notCompared = notCompared
        self.scans = scans
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case ecosystem
        case compared
        case why
        case observedAt = "observed_at"
        case notCompared = "not_compared"
        case scans
        case items
    }

    public struct Scan: Codable, Sendable, Hashable {
        public var tool: Tool
        public var observedAt: Date
        public var limitations: [String]

        public init(tool: Tool, observedAt: Date, limitations: [String]) {
            self.tool = tool
            self.observedAt = observedAt
            self.limitations = limitations
        }

        enum CodingKeys: String, CodingKey {
            case tool
            case observedAt = "observed_at"
            case limitations
        }
    }

    public struct Item: Codable, Sendable, Hashable {
        public var id: String
        public var summary: String
        public var cvssScore: Double?
        public var cvssVector: String
        public var publicExploit: Bool
        public var exploited: Bool
        public var ransomware: Bool
        public var epss: Double?
        public var type: String
        public var package: String
        public var installed: String
        public var fixed: String
        public var path: String
        public var source: String
        public var severity: Severity
        public var rated: Bool

        public init(id: String, summary: String, cvssScore: Double? = nil, cvssVector: String, publicExploit: Bool, exploited: Bool, ransomware: Bool, epss: Double? = nil, type: String, package: String, installed: String, fixed: String, path: String, source: String, severity: Severity, rated: Bool) {
            self.id = id
            self.summary = summary
            self.cvssScore = cvssScore
            self.cvssVector = cvssVector
            self.publicExploit = publicExploit
            self.exploited = exploited
            self.ransomware = ransomware
            self.epss = epss
            self.type = type
            self.package = package
            self.installed = installed
            self.fixed = fixed
            self.path = path
            self.source = source
            self.severity = severity
            self.rated = rated
        }

        enum CodingKeys: String, CodingKey {
            case id
            case summary
            case cvssScore = "cvss_score"
            case cvssVector = "cvss_vector"
            case publicExploit = "public_exploit"
            case exploited
            case ransomware
            case epss
            case type
            case package
            case installed
            case fixed
            case path
            case source
            case severity
            case rated
        }
    }
}

public struct Catalogue: Codable, Sendable, Hashable {
    public var items: [Item]
    public var nextCursor: String?

    public init(items: [Item], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }

    public struct Item: Codable, Sendable, Hashable {
        public var id: Capability
        public var risk: Risk
        public var subject: Subject
        public var description: String

        public init(id: Capability, risk: Risk, subject: Subject, description: String) {
            self.id = id
            self.risk = risk
            self.subject = subject
            self.description = description
        }

        enum CodingKeys: String, CodingKey {
            case id
            case risk
            case subject
            case description
        }

        public enum Risk: String, Word {
            case passive = "passive"
            case active = "active"
            case intrusive = "intrusive"
            /// A value that a newer server added.
            case unknown
        }

        public enum Subject: String, Word {
            case host = "host"
            case network = "network"
            /// A value that a newer server added.
            case unknown
        }
    }
}

public struct KnownVulnerability: Codable, Sendable, Hashable {
    public var id: String
    public var summary: String
    public var cvssScore: Double?
    public var cvssVector: String
    public var publicExploit: Bool
    public var exploited: Bool
    public var ransomware: Bool
    public var epss: Double?
    public var exploitedSince: Date?
    public var requiredAction: String
    public var epssAt: Date?

    public init(id: String, summary: String, cvssScore: Double? = nil, cvssVector: String, publicExploit: Bool, exploited: Bool, ransomware: Bool, epss: Double? = nil, exploitedSince: Date? = nil, requiredAction: String, epssAt: Date? = nil) {
        self.id = id
        self.summary = summary
        self.cvssScore = cvssScore
        self.cvssVector = cvssVector
        self.publicExploit = publicExploit
        self.exploited = exploited
        self.ransomware = ransomware
        self.epss = epss
        self.exploitedSince = exploitedSince
        self.requiredAction = requiredAction
        self.epssAt = epssAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case summary
        case cvssScore = "cvss_score"
        case cvssVector = "cvss_vector"
        case publicExploit = "public_exploit"
        case exploited
        case ransomware
        case epss
        case exploitedSince = "exploited_since"
        case requiredAction = "required_action"
        case epssAt = "epss_at"
    }
}

public struct PublishedTechnique: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var tactics: [String]
    public var platforms: [String]
    public var url: String
    public var tests: Int
    public var detections: [String]
    public var published: [AtomicTest]

    public init(id: String, name: String, tactics: [String], platforms: [String], url: String, tests: Int, detections: [String], published: [AtomicTest]) {
        self.id = id
        self.name = name
        self.tactics = tactics
        self.platforms = platforms
        self.url = url
        self.tests = tests
        self.detections = detections
        self.published = published
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case tactics
        case platforms
        case url
        case tests
        case detections
        case published
    }
}

public struct HistoryCheck: Codable, Sendable, Hashable {
    public var valid: Bool
    public var events: Int
    public var head: String
    public var detail: String

    public init(valid: Bool, events: Int, head: String, detail: String) {
        self.valid = valid
        self.events = events
        self.head = head
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case valid
        case events
        case head
        case detail
    }
}
