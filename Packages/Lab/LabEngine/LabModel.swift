import LabClient
import LabCore
import Foundation
import Observation

/// Where the app keeps what nobody else may read.
public protocol SecretStore: Sendable {
    func read(_ name: String) throws -> String?
    func write(_ value: String, for name: String) throws
    func delete(_ name: String) throws
}

public enum Permission {
    /// What a role can do. The server decides again each time: this only hides
    /// buttons that it would refuse.
    case own, operate, analyse

    func isHeld(by role: Role?) -> Bool {
        switch self {
        case .own: role == .owner
        case .operate: role == .owner || role == .operator
        case .analyse: role == .owner || role == .operator || role == .analyst
        }
    }
}

/// What the iPhone app knows and does, without its screens.
@MainActor @Observable
public final class LabModel {
    public enum Phase: Hashable {
        /// No server yet.
        case unpaired
        case signedOut
        case ready
    }
    public enum Link: Hashable { case connecting, live, lost }

    public private(set) var phase = Phase.unpaired
    public private(set) var server: Server?
    public private(set) var user: User?
    public private(set) var workspaces: [Workspace] = []
    public private(set) var workspace: Workspace?
    public private(set) var link = Link.connecting
    /// Grows when something changed on the server: the screens read again.
    public private(set) var revision = 0
    public private(set) var recent: [Event] = []
    public private(set) var waiting: [PendingUpload] = []
    /// Names to show in place of numbers.
    public private(set) var names: [String: String] = [:]
    /// What the person should know now.
    public var message: String?

    private var memberships: [Membership] = []
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let store: any LocalStore
    @ObservationIgnored private let connect: @Sendable (Server) -> any Transport
    @ObservationIgnored private var transport: (any Transport)?
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var ledger = WristLedger()
    @ObservationIgnored private var refresh: Task<Void, Never>?

    /// The watch gets what changed.
    @ObservationIgnored public var onChange: ((WristMessage) -> Void)?

    public init(secrets: any SecretStore, store: any LocalStore, connect: @escaping @Sendable (Server) -> any Transport = { NetworkTransport(authority: $0.authority) }) {
        self.secrets = secrets
        self.store = store
        self.connect = connect
        do {
            guard let saved = try secrets.read("server") else { return }
            let server = try Wire.decoder.decode(Server.self, from: Data(saved.utf8))
            use(server)
            token = try secrets.read("token")
            phase = token == nil ? .signedOut : .ready
        } catch {
            message = "Les réglages enregistrés sont illisibles : \(error.localizedDescription)"
        }
    }

    // MARK: Server and session

    public var client: Client? {
        guard let server, let transport else { return nil }
        return Client(server: server, transport: transport, store: store, token: token)
    }
    public var api: WorkspaceAPI? { workspace.map { WorkspaceAPI(id: $0.id) } }
    public var role: Role? { workspace.flatMap { w in memberships.first { $0.workspaceId == w.id }?.role } }
    public func may(_ what: Permission) -> Bool { what.isHeld(by: role) }
    public func name(of id: String) -> String { names[id] ?? "…" + id.suffix(8) }

    private func use(_ server: Server) {
        self.server = server
        (transport as? NetworkTransport)?.close()
        transport = connect(server)
    }

    /// Registers a server, after it answered with a certificate of the authority
    /// that the person chose. It replaces the one before.
    public func pair(with server: Server) async throws {
        let transport = connect(server)
        defer { (transport as? NetworkTransport)?.close() }
        do {
            _ = try await Client(server: server, transport: transport, store: store, token: nil).call(API.live)
        } catch is DecodingError { throw Server.Refusal.notALink } catch let refusal as Refusal where refusal.status == 404 { throw Server.Refusal.notALink }
        try await forget()
        try secrets.write(String(decoding: Wire.encoder.encode(server), as: UTF8.self), for: "server")
        use(server)
        phase = .signedOut
    }

    public func signIn(username: String, password: String, device: String) async throws {
        guard let client else { return }
        let signed = try await client.call(API.signIn(username: username, password: password, device: device.isEmpty ? "iPhone" : String(device.prefix(100))))
        try secrets.write(signed.token, for: "token")
        token = signed.token
        user = signed.user
        phase = .ready
        await start()
    }

    /// Ends the session on the server too. Without the server, the phone forgets
    /// it all the same, and says so.
    public func signOut() async {
        if let client, token != nil {
            do { _ = try await client.call(API.signOut) } catch let refusal as Refusal where refusal.isSignedOut {} catch {
                message = "Le serveur n’a pas pu fermer la session. Fermez-la depuis les réglages du dashboard."
            }
        }
        do { try await endSession() } catch { message = error.localizedDescription }
    }

    /// Forgets the server and everything that came from it.
    public func forget() async throws {
        try await endSession()
        try secrets.delete("server")
        (transport as? NetworkTransport)?.close()
        transport = nil
        server = nil
        phase = .unpaired
    }

    private func endSession() async throws {
        listening?.cancel()
        listening = nil
        token = nil
        user = nil
        workspaces = []
        workspace = nil
        memberships = []
        names = [:]
        recent = []
        waiting = []
        phase = server == nil ? .unpaired : .signedOut
        onChange?(.ended)
        try secrets.delete("token")
        try secrets.delete("workspace")
        try await store.erase()
    }

    /// Shows an error, and goes back to the sign-in page when the session ended.
    public func report(_ error: any Error) {
        if error is CancellationError { return }
        message = error.localizedDescription
        lookAt(error)
    }

    func lookAt(_ error: any Error) {
        guard let refusal = error as? Refusal, refusal.isSignedOut, phase == .ready else { return }
        listening?.cancel()
        listening = nil
        token = nil
        try? secrets.delete("token")
        phase = .signedOut
        message = "La session du labo est terminée. Connectez-vous de nouveau."
    }

    // MARK: Workspace

    /// Reads who the person is and where they were, then listens. Without a word
    /// when it is quiet: the person is somewhere else in the app.
    public func start(quietly: Bool = false) async {
        guard phase == .ready, let client else { return }
        do {
            let session = try await client.read(API.session).value
            let known = try await client.read(API.workspaces).value.items
            user = session.user
            memberships = session.memberships
            workspaces = known
            let last = try secrets.read("workspace")
            let chosen = workspaces.first { $0.id == last } ?? workspaces.first
            if chosen?.id != workspace?.id || listening == nil { choose(chosen) }
            waiting = await store.uploads()
            await sendWaiting()
        } catch { if quietly { lookAt(error) } else { report(error) } }
    }

    public func choose(_ new: Workspace?) {
        listening?.cancel()
        listening = nil
        workspace = new
        recent = []
        names = [:]
        link = .connecting
        guard let new else { return }
        do { try secrets.write(new.id, for: "workspace") } catch { report(error) }
        listen()
        Task { await readNames() }
    }

    /// Listens again after the app was away.
    public func listen() {
        guard listening == nil, let client, let api else { return }
        listening = Task { [weak self] in
            for await live in client.live(api) {
                guard let self, !Task.isCancelled else { return }
                await self.hear(live)
            }
        }
    }

    /// The system stops the network of an app that is not on screen.
    public func pause() {
        listening?.cancel()
        listening = nil
        link = .connecting
    }

    func hear(_ live: Client.Live) async {
        switch live {
        case .connected:
            link = .live
            changed()
            await sendWaiting()
        case .lost: link = .lost
        case .signedOut: lookAt(Refusal(ended: ()))
        case .event(let e):
            recent.insert(e, at: 0)
            if recent.count > 50 { recent.removeLast() }
            if e.type.hasPrefix("asset.") || e.type.hasPrefix("agent.") || e.type.hasPrefix("member.") { await readNames() }
            changed()
        }
    }

    /// Many events come together: the screens read again once.
    func changed() {
        refresh?.cancel()
        refresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            self.revision += 1
            if let send = self.onChange, let snapshot = await self.snapshot() { send(.snapshot(snapshot)) }
        }
    }

    private func readNames() async {
        guard let client, let api else { return }
        var found: [String: String] = [:]
        do {
            for m in try await client.read(api.members).value.items { found[m.userId] = m.username }
            for a in try await client.read(api.agents).value.items { found[a.id] = a.name }
            var cursor: String?
            repeat {
                let page = try await client.read(api.assets(after: cursor)).value
                for a in page.items { found[a.id] = a.name }
                cursor = page.nextCursor
            } while cursor != nil && found.count < 5000
        } catch { lookAt(error) } // Numbers are shown instead.
        if api.id == workspace?.id { names.merge(found) { $1 } }
    }

    // MARK: Files that wait for the server

    /// Returns true when the file is in the vault, false when it waits.
    public func keep(_ content: Data, named name: String, note: String, collectedAt: Date) async throws -> Bool {
        guard let client, let workspace else { throw ConnectionFailure.unreachable("Choisissez d’abord un espace.") }
        let sent = try await client.upload(PendingUpload(workspace: workspace.id, name: name, note: note, collectedAt: collectedAt, content: content)) != nil
        waiting = await store.uploads()
        if sent { changed() }
        return sent
    }

    public func sendWaiting() async {
        guard let client else { return }
        do {
            if try await client.sendWaiting() > 0 { changed() }
        } catch { report(error) }
        waiting = await store.uploads()
    }

    public func discard(_ upload: PendingUpload) async {
        do { try await store.remove(upload: upload.id) } catch { report(error) }
        waiting = await store.uploads()
    }

    // MARK: Watch

    /// What the watch shows. Nil before the app is ready.
    public func snapshot() async -> WristSnapshot? {
        guard let client, let api, let workspace else { return nil }
        do {
            let summary = try await client.read(api.summary)
            async let agents = client.read(api.agents)
            async let active = client.read(api.operations(state: .running))
            async let pending = client.read(api.operations(state: .awaitingApproval))
            async let rules = client.read(api.automations)
            async let critical = client.read(api.findings(severity: .critical))
            async let high = client.read(api.findings(severity: .high))
            let s = summary.value, levels = s.assetsByLevel, open = s.openFindings
            let machines = try await agents.value.items.filter { $0.state != .revoked }
            let alerts = try await critical.value.items + high.value.items
            return WristSnapshot(
                at: summary.at, workspace: workspace.name,
                levels: [.critical: levels.critical, .high: levels.high, .medium: levels.medium, .low: levels.low, .nothing: levels.none, .notAssessed: levels.notAssessed],
                findings: [.critical: open.critical, .high: open.high, .medium: open.medium, .low: open.low, .info: open.info],
                toReview: s.toReview,
                machines: s.urgent.map { .init(id: $0.assetId, name: $0.name, level: $0.level, findings: $0.openFindings, worst: $0.worst.map(French.text)) },
                agents: machines.sorted { ($0.state == .offline ? 0 : 1, $0.name) < ($1.state == .offline ? 0 : 1, $1.name) }
                    .map { .init(id: $0.id, name: $0.name, state: $0.state, lastSeenAt: $0.lastSeenAt) },
                agentsOnline: s.agents.online, agentsOffline: s.agents.offline,
                operations: try await (pending.value.items + active.value.items).map {
                    .init(id: $0.id, purpose: $0.purpose, state: $0.state, tasks: $0.tasks.map { French.word(.capability, $0.capability) }, createdAt: $0.createdAt)
                },
                awaitingApproval: s.operations.awaitingApproval, activeOperations: s.operations.active,
                rules: try await rules.value.items.filter { $0.archivedAt == nil }.map { .init(id: $0.id, name: $0.name, enabled: $0.enabled) },
                alerts: alerts.sorted { $0.firstSeenAt > $1.firstSeenAt }
                    .map { .init(id: $0.id, title: French.text($0.title), machine: name(of: $0.assetId), severity: $0.severity, at: $0.firstSeenAt) },
                isOld: summary.isOld
            ).short
        } catch {
            lookAt(error)
            return nil
        }
    }

    /// Answers the watch. What it asks is done now or refused, never kept for
    /// later: an order that arrives late can do harm.
    public func handle(_ message: WristMessage) async -> WristMessage? {
        switch message {
        case .sweep(let sweep):
            do {
                _ = try await keep(sweep.file(), named: sweep.fileName, note: "Écoute Bluetooth faite avec l’Apple Watch", collectedAt: sweep.startedAt)
            } catch { report(error) }
            return nil
        case .reply, .snapshot, .ended: return nil
        case .request(let request):
            if case .answer(let known) = ledger.receive(request) { return .reply(known) }
            var reply = await perform(request)
            ledger.finish(reply)
            if reply.done, reply.snapshot == nil { reply.snapshot = await snapshot() }
            return .reply(reply)
        }
    }

    private func perform(_ request: WristRequest) async -> WristReply {
        func answer(_ text: String, done: Bool = true) -> WristReply { WristReply(id: request.id, text: text, done: done) }
        if workspace == nil { await start() } // The watch woke the app up.
        guard phase == .ready, let client, let api else { return answer("Connectez-vous au labo sur l’iPhone, dans CYBER WATCH.", done: false) }
        let reason = request.action.reason
        do {
            switch request.action {
            case .refresh:
                guard let s = await snapshot() else { return answer("Le serveur ne répond pas.", done: false) }
                var reply = answer(s.isOld ? "Serveur injoignable : dernières données connues." : "À jour")
                reply.snapshot = s
                return reply
            case .emergencyStop:
                let s = try await client.call(api.emergencyStop(reason: reason), key: request.id)
                return answer("Tout est arrêté : \(s.cancelled + s.cancelling) opération(s), \(s.paused) règle(s) en pause.")
            case .cancelOperation(let id):
                let o = try await client.call(api.cancel(operation: id, reason: reason))
                return answer(o.state == .cancelling ? "Annulation demandée à l’agent." : "Opération annulée.")
            case .refuseOperation(let id):
                let o = try await client.call(api.operation(id))
                _ = try await client.call(api.decide(o, .refused, reason: reason))
                return answer("Opération refusée.")
            case .pauseAutomation(let id):
                let rule = try await client.call(api.automation(id))
                _ = try await client.call(api.set(rule, enabled: false))
                return answer("Règle en pause.")
            }
        } catch {
            lookAt(error)
            return answer(error.localizedDescription, done: false)
        }
    }
}
