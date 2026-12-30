import CyberCore
import Foundation

/// Actions que la montre peut demander. Volontairement fermé : aucune commande shell libre.
public enum WatchAction: Codable, Sendable, Equatable {
    case refresh
    case scanNetwork(scopeID: UUID)
    case lookup(domain: String)
    case refreshVulnerabilities
    case checkServer(id: UUID)
    case runCommand(serverID: UUID, commandID: String, confirmed: Bool)
    case acknowledgeAlert(id: UUID)
    case cancel(operationID: UUID)
    case stopAll
    /// Télécommande du scan et du mètre : un geste immédiat, sans effet si l'écran n'est pas ouvert sur l'iPhone.
    case survey(SurveyCommand)

    public var module: ModuleID {
        switch self {
        case .scanNetwork: .network
        case .lookup: .osint
        case .refreshVulnerabilities: .vulnerabilities
        case .checkServer, .runCommand: .servers
        case .refresh, .acknowledgeAlert, .cancel, .stopAll, .survey: .securityCenter
        }
    }
    public var title: String {
        switch self {
        case .refresh: "Actualisation"
        case .scanNetwork: "Analyse réseau"
        case .lookup(let d): "Recherche \(d)"
        case .refreshVulnerabilities: "Vérification CVE"
        case .checkServer: "État du serveur"
        case .runCommand: "Commande serveur"
        case .acknowledgeAlert: "Acquittement"
        case .cancel: "Annulation"
        case .stopAll: "Arrêt d'urgence"
        case .survey: "Plan 3D"
        }
    }
}

public enum MessageType: String, Codable, Sendable { case command, result, status, alert, synchronization, error }

public enum MessagePayload: Codable, Sendable, Equatable {
    case action(WatchAction)
    case operation(CyberOperation)
    case alert(WatchAlert)
    case snapshot(DashboardSnapshot)
    /// Message du labo, déjà encodé : ce module n'a pas à connaître son contenu.
    case lab(Data)
    case survey(SurveyStatus)
    case failure(String)
}

public struct WatchMessage: Codable, Sendable, Equatable, Identifiable {
    public static let currentVersion = 1
    public let version: Int
    /// Pour une commande, sert aussi d'identifiant d'opération : clé de l'anti-doublon.
    public let id: UUID
    public let date: Date
    public let module: ModuleID
    public let payload: MessagePayload

    public init(id: UUID = UUID(), date: Date = Date(), module: ModuleID, payload: MessagePayload) {
        version = Self.currentVersion
        self.id = id; self.date = date; self.module = module; self.payload = payload
    }
    public static func command(_ action: WatchAction, id: UUID = UUID(), date: Date = Date()) -> WatchMessage {
        WatchMessage(id: id, date: date, module: action.module, payload: .action(action))
    }
    public var type: MessageType {
        switch payload {
        case .action: .command
        case .operation(let o): o.status.isFinal ? .result : .status
        case .alert: .alert
        case .snapshot, .lab, .survey: .synchronization
        case .failure: .error
        }
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }
    public init(decoding data: Data) throws {
        struct Header: Decodable { let version: Int }
        guard let h = try? JSONDecoder().decode(Header.self, from: data) else { throw CyberError.malformedResponse("l'appareil jumelé") }
        guard h.version == Self.currentVersion else { throw CyberError.unavailable("Versions iPhone et Watch incompatibles : mettez les deux apps à jour.") }
        self = try JSONDecoder().decode(Self.self, from: data)
    }
}

public struct WatchAlert: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, date: Date, module: ModuleID, severity: Severity, title: String, detail: String
    public init(id: UUID, date: Date, module: ModuleID, severity: Severity, title: String, detail: String) {
        self.id = id; self.date = date; self.module = module; self.severity = severity; self.title = title; self.detail = detail
    }
}

/// Instantané envoyé à la montre. Listes tronquées : l'applicationContext doit rester petit.
/// Ne contient jamais de secret.
public struct DashboardSnapshot: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var id: String, title: String, detail: String, severity: Severity?
        public init(id: String, title: String, detail: String, severity: Severity? = nil) {
            self.id = id; self.title = title; self.detail = detail; self.severity = severity
        }
    }
    public struct ServerItem: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID, name: String, checkedAt: Date?, cpu: Double?, memory: Double?, disk: Int?, issue: String?
        public init(id: UUID, name: String, checkedAt: Date?, cpu: Double?, memory: Double?, disk: Int?, issue: String?) {
            self.id = id; self.name = name; self.checkedAt = checkedAt; self.cpu = cpu; self.memory = memory; self.disk = disk; self.issue = issue
        }
    }
    public struct ScopeItem: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID, label: String, network: String
        public init(id: UUID, label: String, network: String) { self.id = id; self.label = label; self.network = network }
    }
    public struct CommandItem: Codable, Sendable, Equatable, Identifiable {
        public var id: String, title: String, symbol: String, sensitive: Bool
        public init(id: String, title: String, symbol: String, sensitive: Bool) { self.id = id; self.title = title; self.symbol = symbol; self.sensitive = sensitive }
    }
    /// Point de la carte. Icône et couleur en texte : une montre pas encore à jour garde le reste de l'instantané.
    public struct PlaceItem: Codable, Sendable, Hashable, Identifiable {
        public var id: UUID, name: String, latitude: Double, longitude: Double, icon: String, tint: String
        public init(id: UUID, name: String, latitude: Double, longitude: Double, icon: String, tint: String) {
            self.id = id; self.name = name; self.latitude = latitude; self.longitude = longitude; self.icon = icon; self.tint = tint
        }
    }
    public static let listLimit = 15
    public static let placeLimit = 60

    public var date = Date.distantPast
    public var score: Int?
    public var coverage = 0
    public var deviceCount = 0
    public var alertCount = 0
    public var vulnerabilityCount = 0
    public var lastAnalysis: Date?
    public var scopes: [ScopeItem] = []
    public var devices: [Item] = []
    public var bluetooth: [Item] = []
    public var vulnerabilities: [Item] = []
    public var projects: [Item] = []
    public var lookups: [Item] = []
    public var alerts: [WatchAlert] = []
    public var servers: [ServerItem] = []
    public var commands: [CommandItem] = []
    public var networkRisk: Severity?
    public var networkRiskCount = 0
    public var flipper: Item?
    /// Réseau dont viennent `devices` et `deviceCount`. Optionnels : absents des instantanés des versions précédentes.
    public var networkName: String?
    public var networkDate: Date?
    /// Nombre total d'inconnus, alors que `devices` est tronquée.
    public var unknownDevices: Int?
    public var places: [PlaceItem]?
    /// Destination choisie sur l'iPhone.
    public var destination: PlaceItem?
    public init() {}

    public var serversWithIssues: Int { servers.count { $0.issue != nil } }

    /// Intègre une alerte reçue à part. Renvoie vrai s'il faut la signaler : une alerte aggravée garde son identifiant,
    /// et une alerte plus ancienne que l'instantané, mais absente de lui, a déjà été acquittée.
    public mutating func receive(_ a: WatchAlert) -> Bool {
        if let i = alerts.firstIndex(where: { $0.id == a.id }) {
            if a.date >= alerts[i].date { alerts[i] = a }
            return true
        }
        guard a.date > date else { return alertCount > alerts.count }
        alerts.insert(a, at: 0)
        alertCount += 1
        return true
    }

    public func trimmed() -> DashboardSnapshot {
        func cut(_ s: String) -> String { s.count > 120 ? String(s.prefix(119)) + "…" : s }
        func items(_ l: [Item]) -> [Item] { l.prefix(Self.listLimit).map { Item(id: $0.id, title: cut($0.title), detail: cut($0.detail), severity: $0.severity) } }
        var s = self
        s.devices = items(devices); s.bluetooth = items(bluetooth); s.vulnerabilities = items(vulnerabilities)
        s.projects = items(projects); s.lookups = items(lookups)
        s.scopes = Array(scopes.prefix(Self.listLimit)); s.servers = Array(servers.prefix(Self.listLimit))
        s.alerts = alerts.prefix(Self.listLimit).map { WatchAlert(id: $0.id, date: $0.date, module: $0.module, severity: $0.severity, title: cut($0.title), detail: cut($0.detail)) }
        s.places = places.map { $0.prefix(Self.placeLimit).map { var p = $0; p.name = cut(p.name); return p } }
        s.destination?.name = cut(destination?.name ?? "")
        return s
    }
}

/// Côté iPhone : décide si une commande reçue doit être exécutée. Persisté pour survivre à un redémarrage de l'app.
public struct CommandLedger: Codable, Sendable {
    public enum Decision: Sendable, Equatable {
        case execute(WatchAction)
        /// Déjà reçue (renvoi après coupure) : renvoyer l'état connu, ne rien relancer.
        case duplicate
        case reject(String)
    }
    /// Une commande différée trop longtemps ne reflète plus l'intention de l'utilisateur.
    public static let timeToLive: TimeInterval = 120
    private var seen: [UUID: Date] = [:]
    /// Dernier arrêt d'urgence demandé. Optionnel : absent des registres écrits par les versions précédentes.
    private var lastStop: Date?
    public init() {}

    public mutating func receive(_ message: WatchMessage, at now: Date = Date()) -> Decision {
        guard case .action(let action) = message.payload else { return .reject("Message inattendu.") }
        if seen[message.id] != nil { return .duplicate }
        // Les identifiants sont gardés bien au-delà de leur durée de vie : un renvoi tardif est de toute façon périmé.
        seen = seen.filter { now.timeIntervalSince($0.value) < Self.timeToLive * 10 }
        seen[message.id] = now
        let age = now.timeIntervalSince(message.date)
        guard age <= Self.timeToLive else { return .reject("Commande expirée (envoyée il y a \(Int(age)) s). Relancez-la.") }
        guard age >= -Self.timeToLive else { return .reject("Horloges iPhone et Watch désynchronisées.") }
        if action == .stopAll { lastStop = max(lastStop ?? .distantPast, message.date) }
        // Les deux dates viennent de la montre : l'ordre des gestes prime sur l'ordre d'arrivée.
        else if let stop = lastStop, message.date < stop { return .reject("Annulée par l'arrêt d'urgence.") }
        return .execute(action)
    }
}

/// Côté montre : une commande reste « en attente » tant que l'iPhone n'a pas confirmé.
public struct PendingCommands: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public let message: WatchMessage
        public var operation: CyberOperation
        public var acknowledged = false
        /// État final déduit par la montre seule, faute de nouvelles. Ce que dit l'iPhone, même tard, prévaut.
        public internal(set) var isPresumed = false
        public var id: UUID { message.id }
    }
    public static let silence: TimeInterval = 300
    public private(set) var entries: [Entry] = []
    public init() {}

    public mutating func add(_ message: WatchMessage) {
        guard case .action(let a) = message.payload else { return }
        // L'arrêt vaut aussi pour ce qui n'est pas encore parti : rien ne doit démarrer après lui.
        if a == .stopAll {
            for i in entries.indices where !entries[i].acknowledged && !entries[i].operation.status.isFinal {
                try? entries[i].operation.transition(to: .cancelled, result: "Annulée par l'arrêt d'urgence")
                entries[i].isPresumed = true
            }
        }
        entries.insert(Entry(message: message, operation: CyberOperation(id: message.id, createdAt: message.date, module: a.module, action: a.title)), at: 0)
        if entries.count > 20 { entries.removeLast() }
    }

    /// Applique un état reçu de l'iPhone, sans jamais revenir en arrière (messages reçus dans le désordre).
    public mutating func apply(_ o: CyberOperation) {
        guard let i = entries.firstIndex(where: { $0.id == o.id }) else { return }
        guard entries[i].isPresumed || entries[i].operation.status == o.status || entries[i].operation.status.canTransition(to: o.status)
            || (entries[i].operation.status == .pending && o.status.isFinal) else { return }
        entries[i].operation = o
        entries[i].acknowledged = true
        entries[i].isPresumed = false
    }

    public mutating func fail(_ id: UUID, reason: String, at date: Date = Date()) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        guard (try? entries[i].operation.transition(to: .failed, result: reason, at: date)) != nil else { return }
        entries[i].isPresumed = true
    }

    /// Commandes sans confirmation, encore valides : à renvoyer à la reconnexion avec le même identifiant, dans l'ordre où elles ont été données.
    public func resendable(at now: Date = Date()) -> [WatchMessage] {
        entries.filter { !$0.acknowledged && !$0.operation.status.isFinal && now.timeIntervalSince($0.message.date) < CommandLedger.timeToLive }.map(\.message).sorted { $0.date < $1.date }
    }

    public mutating func expire(at now: Date = Date()) {
        for e in entries where !e.acknowledged && !e.operation.status.isFinal && now.timeIntervalSince(e.message.date) >= CommandLedger.timeToLive {
            fail(e.id, reason: "Aucune confirmation de l'iPhone.", at: now)
        }
        // Confirmée mais sans nouvelles : l'app iPhone a pu être interrompue par le système.
        for e in entries where e.acknowledged && !e.operation.status.isFinal && now.timeIntervalSince(e.operation.updatedAt) >= Self.silence {
            fail(e.id, reason: "Plus de nouvelles de l'iPhone : résultat inconnu.", at: now)
        }
    }
}
