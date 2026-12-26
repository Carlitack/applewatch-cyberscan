#if canImport(SwiftData)
import CyberCore
import Foundation
import SwiftData

/// Seuls des ajouts optionnels ou dotés d'une valeur par défaut sont permis (migration légère automatique).
/// Toute autre évolution passe par un SchemaV2 et un plan. `Scripts/upgrade-test.sh` vérifie la mise à jour réelle.
/// Aucun secret ici : les clés SSH et d'API sont dans le trousseau, référencées par l'UUID du modèle.
public enum SchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)
    public static var models: [any PersistentModel.Type] {
        [Scope.self, Network.self, Device.self, ScanSession.self, ScanResult.self, BluetoothDevice.self, Domain.self, IPAddress.self,
         Vulnerability.self, Software.self, PentestProject.self, PentestFinding.self, PentestEvidence.self, Server.self,
         ServerMetric.self, CommandHistory.self, SecurityAlert.self, LatencySample.self, ApplicationSettings.self]
    }

    /// Liste blanche des cibles autorisées.
    @Model public final class Scope {
        @Attribute(.unique) public var uuid: UUID
        public var label: String
        public var target: String
        public var justification: String
        public var expiresAt: Date?
        public var createdAt: Date
        @Relationship(inverse: \PentestProject.scopes) public var projects: [PentestProject] = []
        public init(_ s: AuthorizedScope) {
            uuid = s.id; label = s.label; target = s.target.description
            justification = s.justification; expiresAt = s.expiresAt; createdAt = Date()
        }
        /// nil si l'entrée n'est plus valide : elle n'autorise alors rien.
        public var value: AuthorizedScope? {
            guard let t = try? AuthorizedScope.Target(parsing: target) else { return nil }
            return try? AuthorizedScope(id: uuid, label: label, target: t, justification: justification, expiresAt: expiresAt)
        }
    }

    @Model public final class Network {
        /// « périmètre|CIDR » : deux sites peuvent partager 192.168.1.0/24.
        @Attribute(.unique) public var key: String
        public var cidr: String
        public var label: String
        public var createdAt: Date
        public var updatedAt: Date
        @Relationship(deleteRule: .cascade, inverse: \Device.network) public var devices: [Device] = []
        @Relationship(deleteRule: .cascade, inverse: \ScanSession.network) public var sessions: [ScanSession] = []
        public init(key: String, cidr: String, label: String) {
            self.key = key; self.cidr = cidr; self.label = label; createdAt = Date(); updatedAt = Date()
        }
    }

    @Model public final class Device {
        /// « réseau|IP ». Sans adresse MAC (inaccessible sur iOS), un changement de bail DHCP crée un nouvel appareil.
        @Attribute(.unique) public var key: String
        public var ip: String
        public var sortKey: Int
        public var hostname: String?
        public var customName: String?
        public var declaredModel: String?
        public var declaredVendor: String?
        public var isAcknowledged: Bool
        public var respondedLastScan: Bool
        public var firstSeen: Date
        public var lastSeen: Date
        /// `HostObservation` encodée.
        public var observation: Data?
        public var network: Network?
        public init(key: String, ip: IPv4, seen: Date) {
            self.key = key; self.ip = ip.description; sortKey = Int(ip.value); isAcknowledged = false
            respondedLastScan = true; firstSeen = seen; lastSeen = seen
        }
        public var displayName: String { customName ?? hostname ?? ip }
    }

    @Model public final class ScanSession {
        @Attribute(.unique) public var uuid: UUID
        public var startedAt: Date
        public var finishedAt: Date
        public var hostCount: Int
        public var portCount: Int
        /// `ScanReport` encodé, source des comparaisons et exports.
        @Attribute(.externalStorage) public var report: Data
        public var network: Network?
        @Relationship(deleteRule: .cascade, inverse: \ScanResult.session) public var results: [ScanResult] = []
        public init(uuid: UUID, startedAt: Date, finishedAt: Date, hostCount: Int, portCount: Int, report: Data) {
            self.uuid = uuid; self.startedAt = startedAt; self.finishedAt = finishedAt
            self.hostCount = hostCount; self.portCount = portCount; self.report = report
        }
    }

    /// Résumé interrogeable d'un hôte dans une analyse.
    @Model public final class ScanResult {
        @Attribute(.unique) public var uuid: UUID
        public var ip: String
        public var hostname: String?
        public var openPorts: [Int]
        public var date: Date
        public var session: ScanSession?
        public init(ip: String, hostname: String?, openPorts: [Int], date: Date) {
            uuid = UUID(); self.ip = ip; self.hostname = hostname; self.openPorts = openPorts; self.date = date
        }
    }

    @Model public final class BluetoothDevice {
        /// Identifiant CoreBluetooth, propre à cet iPhone.
        @Attribute(.unique) public var uuid: UUID
        public var name: String
        public var services: [String]
        public var company: String?
        public var lastRSSI: Int
        public var firstSeen: Date
        public var lastSeen: Date
        public init(uuid: UUID, name: String, services: [String], company: String?, lastRSSI: Int, seen: Date) {
            self.uuid = uuid; self.name = name; self.services = services; self.company = company
            self.lastRSSI = lastRSSI; firstSeen = seen; lastSeen = seen
        }
    }

    @Model public final class Domain {
        @Attribute(.unique) public var name: String
        public var isFavorite: Bool
        public var createdAt: Date
        public var updatedAt: Date
        /// Dernier `OSINTReport` encodé.
        @Attribute(.externalStorage) public var report: Data
        @Relationship(deleteRule: .cascade, inverse: \IPAddress.domain) public var addresses: [IPAddress] = []
        public init(name: String, report: Data) {
            self.name = name; isFavorite = false; createdAt = Date(); updatedAt = Date(); self.report = report
        }
    }

    @Model public final class IPAddress {
        @Attribute(.unique) public var uuid: UUID
        public var address: String
        public var organization: String?
        public var country: String?
        public var domain: Domain?
        public init(address: String, organization: String?, country: String?) {
            uuid = UUID(); self.address = address; self.organization = organization; self.country = country
        }
    }

    @Model public final class Vulnerability {
        @Attribute(.unique) public var cveID: String
        public var summary: String
        public var score: Double?
        public var published: Date?
        public var isExploited: Bool
        public var isFavorite: Bool
        public var isDismissed: Bool
        /// Logiciel déclaré à l'origine du rapprochement et verdict (`MatchVerdict`).
        public var matchedSoftware: String?
        public var verdict: String?
        public var createdAt: Date
        public var updatedAt: Date
        /// `VulnerabilityRecord` encodé.
        @Attribute(.externalStorage) public var record: Data
        public init(cveID: String, summary: String, score: Double?, published: Date?, isExploited: Bool, record: Data) {
            self.cveID = cveID; self.summary = summary; self.score = score; self.published = published; self.isExploited = isExploited
            self.record = record; isFavorite = false; isDismissed = false; createdAt = Date(); updatedAt = Date()
        }
    }

    @Model public final class Software {
        @Attribute(.unique) public var uuid: UUID
        public var vendor: String
        public var product: String
        public var version: String
        public var createdAt: Date
        public var lastCheckedAt: Date?
        /// Dernière lecture de tout l'historique NVD du produit ; les autres contrôles ne lisent que les modifications.
        public var lastFullCheckAt: Date?
        public init(uuid: UUID, vendor: String, product: String, version: String) {
            self.uuid = uuid; self.vendor = vendor; self.product = product; self.version = version; createdAt = Date()
        }
    }

    @Model public final class PentestProject {
        @Attribute(.unique) public var uuid: UUID
        public var name: String
        public var client: String
        public var notes: String
        public var isArchived: Bool
        public var createdAt: Date
        public var updatedAt: Date
        /// État par identifiant de checklist, encodé en JSON.
        public var checklist: Data
        public var scopes: [Scope] = []
        @Relationship(deleteRule: .cascade, inverse: \PentestFinding.project) public var findings: [PentestFinding] = []
        public init(name: String, client: String) {
            uuid = UUID(); self.name = name; self.client = client; notes = ""; isArchived = false
            createdAt = Date(); updatedAt = Date(); checklist = Data("{}".utf8)
        }
        public var checklistStates: [String: String] {
            get { (try? JSONDecoder().decode([String: String].self, from: checklist)) ?? [:] }
            set { checklist = (try? JSONEncoder().encode(newValue)) ?? checklist; updatedAt = Date() }
        }
    }

    @Model public final class PentestFinding {
        @Attribute(.unique) public var uuid: UUID
        public var title: String
        public var category: String
        public var severity: String
        public var status: String
        public var target: String
        public var cvssVector: String
        public var details: String
        public var recommendation: String
        public var createdAt: Date
        public var updatedAt: Date
        public var project: PentestProject?
        @Relationship(deleteRule: .cascade, inverse: \PentestEvidence.finding) public var evidence: [PentestEvidence] = []
        public init(title: String, category: String, severity: Severity) {
            uuid = UUID(); self.title = title; self.category = category; self.severity = severity.rawValue; status = "open"
            target = ""; cvssVector = ""; details = ""; recommendation = ""; createdAt = Date(); updatedAt = Date()
        }
    }

    /// Le fichier est chiffré par `EvidenceVault` ; seule sa référence est stockée ici.
    @Model public final class PentestEvidence {
        @Attribute(.unique) public var uuid: UUID
        public var caption: String
        public var fileName: String
        public var sha256: String
        public var size: Int
        public var createdAt: Date
        public var finding: PentestFinding?
        public init(caption: String, fileName: String, sha256: String, size: Int) {
            uuid = UUID(); self.caption = caption; self.fileName = fileName; self.sha256 = sha256; self.size = size; createdAt = Date()
        }
    }

    @Model public final class Server {
        @Attribute(.unique) public var uuid: UUID
        public var name: String
        public var host: String
        public var port: Int
        public var user: String
        /// Empreinte de clé d'hôte approuvée par l'utilisateur.
        public var trustedFingerprint: String?
        public var services: [String]
        public var lastCheckedAt: Date?
        public var lastIssue: String?
        /// Dernier essai sans réponse. Effacé dès qu'un contrôle aboutit.
        public var lastFailure: String?
        public var lastFailureAt: Date?
        public var createdAt: Date
        public var updatedAt: Date
        @Relationship(deleteRule: .cascade, inverse: \ServerMetric.server) public var metrics: [ServerMetric] = []
        public init(name: String, host: String, port: Int, user: String) {
            uuid = UUID(); self.name = name; self.host = host; self.port = port; self.user = user; services = []
            createdAt = Date(); updatedAt = Date()
        }
    }

    @Model public final class ServerMetric {
        @Attribute(.unique) public var uuid: UUID
        public var date: Date
        public var cpu: Double?
        public var memory: Double?
        public var disk: Int?
        /// `ServerHealth` encodé.
        public var health: Data
        public var server: Server?
        public init(date: Date, cpu: Double?, memory: Double?, disk: Int?, health: Data) {
            uuid = UUID(); self.date = date; self.cpu = cpu; self.memory = memory; self.disk = disk; self.health = health
        }
    }

    /// Journal des opérations terminées, chaîné par empreinte (`AuditChain`).
    @Model public final class CommandHistory {
        @Attribute(.unique) public var uuid: UUID
        public var sequence: Int
        public var date: Date
        public var finishedAt: Date
        public var module: String
        public var action: String
        public var scope: String?
        public var status: String
        public var result: String?
        /// Ne pas nommer « hash » : collision avec NSObject.hash à la lecture par CoreData.
        public var chainHash: String
        public init(operation o: CyberOperation, sequence: Int) {
            uuid = o.id; self.sequence = sequence; date = o.createdAt; finishedAt = o.updatedAt; module = o.module.rawValue
            action = o.action; scope = o.scope; status = o.status.rawValue; result = o.result; chainHash = ""
        }
        /// Forme canonique signée par la chaîne. L'encodage JSON évite toute ambiguïté de séparateur.
        public var canonical: String {
            let f = ["\(sequence)", uuid.uuidString, "\(Int64(date.timeIntervalSince1970 * 1000))", "\(Int64(finishedAt.timeIntervalSince1970 * 1000))",
                     module, action, scope ?? "", status, result ?? ""]
            return String(decoding: (try? JSONEncoder().encode(f)) ?? Data(), as: UTF8.self)
        }
    }

    @Model public final class SecurityAlert {
        @Attribute(.unique) public var uuid: UUID
        public var key: String
        public var date: Date
        public var module: String
        public var severity: String
        public var title: String
        public var detail: String
        public var isAcknowledged: Bool
        public init(uuid: UUID, key: String, date: Date, module: ModuleID, severity: Severity, title: String, detail: String) {
            self.uuid = uuid; self.key = key; self.date = date; self.module = module.rawValue; self.severity = severity.rawValue
            self.title = title; self.detail = detail; isAcknowledged = false
        }
        public var level: Severity { Severity(rawValue: severity) ?? .info }
        public var moduleID: ModuleID { ModuleID(rawValue: module) ?? .securityCenter }
    }

    @Model public final class LatencySample {
        @Attribute(.unique) public var uuid: UUID
        public var date: Date
        public var target: String
        public var ssid: String?
        public var averageMS: Double
        public var jitterMS: Double
        public var lossPercent: Double
        public init(target: String, ssid: String?, averageMS: Double, jitterMS: Double, lossPercent: Double) {
            uuid = UUID(); date = Date(); self.target = target; self.ssid = ssid
            self.averageMS = averageMS; self.jitterMS = jitterMS; self.lossPercent = lossPercent
        }
    }

    @Model public final class ApplicationSettings {
        @Attribute(.unique) public var key: String
        public var appLock: Bool
        public var allowSensitiveFromWatch: Bool
        public var autoScanKnownNetworks: Bool = true
        public var notificationsEnabled: Bool
        public var minimumNotificationSeverity: String
        public var mutedModules: [String]
        public var dnsProvider: String
        public var retentionDays: Int
        /// Empreinte de la dernière entrée de journal purgée.
        public var auditAnchor: String
        public var auditSequence: Int
        /// Numéro de la dernière entrée purgée. Nil pour une base antérieure à ce suivi, jusqu'à sa prochaine purge.
        public var auditPurgedThrough: Int?
        public init() {
            key = "default"; appLock = false; allowSensitiveFromWatch = false; autoScanKnownNetworks = true; notificationsEnabled = false
            minimumNotificationSeverity = Severity.medium.rawValue; mutedModules = []; dnsProvider = "cloudflare"; retentionDays = 90
            auditAnchor = String(repeating: "0", count: 64); auditSequence = 0; auditPurgedThrough = 0
        }
    }
}

public typealias ScopeRecord = SchemaV1.Scope
public typealias NetworkRecord = SchemaV1.Network
public typealias DeviceRecord = SchemaV1.Device
public typealias ScanSessionRecord = SchemaV1.ScanSession
public typealias ScanResultRecord = SchemaV1.ScanResult
public typealias BluetoothDeviceRecord = SchemaV1.BluetoothDevice
public typealias DomainRecord = SchemaV1.Domain
public typealias IPAddressRecord = SchemaV1.IPAddress
public typealias VulnerabilityEntry = SchemaV1.Vulnerability
public typealias SoftwareRecord = SchemaV1.Software
public typealias PentestProjectRecord = SchemaV1.PentestProject
public typealias PentestFindingRecord = SchemaV1.PentestFinding
public typealias PentestEvidenceRecord = SchemaV1.PentestEvidence
public typealias ServerRecord = SchemaV1.Server
public typealias ServerMetricRecord = SchemaV1.ServerMetric
public typealias CommandHistoryRecord = SchemaV1.CommandHistory
public typealias SecurityAlertRecord = SchemaV1.SecurityAlert
public typealias LatencySampleRecord = SchemaV1.LatencySample
public typealias SettingsRecord = SchemaV1.ApplicationSettings
#endif
