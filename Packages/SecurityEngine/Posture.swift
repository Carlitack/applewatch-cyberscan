import CyberCore
import Foundation

public struct SecurityEvent: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let date: Date
    public let module: ModuleID
    public let severity: Severity
    public let title: String
    public let detail: String
    /// Deux événements de même clé décrivent la même situation : un seul est conservé tant qu'il n'est pas acquitté.
    public let key: String
    public init(id: UUID = UUID(), date: Date = Date(), module: ModuleID, severity: Severity, title: String, detail: String, key: String) {
        self.id = id; self.date = date; self.module = module; self.severity = severity; self.title = title; self.detail = detail; self.key = key
    }
}

/// Faits mesurés servant au calcul. nil = jamais mesuré : l'indicateur est alors exclu, jamais supposé bon.
public struct PostureFacts: Sendable, Equatable {
    public var appLockEnabled = false
    public var wifiEncrypted: Bool?
    public var lastScan: Date?
    public var unacknowledgedDevices: Int?
    public var cleartextServices: Int?
    /// Appareils présents dont les ports en clair n'ont pas été testés récemment.
    public var cleartextUntested = 0
    public var softwareDeclared = 0
    public var lastVulnerabilityCheck: Date?
    public var exploitedMatches = 0
    public var criticalMatches = 0
    public var serversTotal = 0
    /// Contrôlés récemment, ou injoignables au dernier essai.
    public var serversChecked = 0
    public var serversWithIssues = 0
    public var openCriticalFindings: Int?
    public init() {}
}

public struct PostureIndicator: Identifiable, Sendable, Equatable {
    public enum State: Sendable, Equatable { case good, partial, bad, unknown }
    public let id: String
    public let title: String
    public let weight: Int
    public let state: State
    public let explanation: String
    var points: Double { switch state { case .good: Double(weight); case .partial: Double(weight) / 2; default: 0 } }
}

/// score = 100 × Σ points des indicateurs mesurés / Σ poids des indicateurs mesurés.
/// La couverture indique la part (pondérée) réellement mesurée. Voir SPECIFICATIONS.md.
public struct Posture: Sendable, Equatable {
    public let indicators: [PostureIndicator]
    /// nil si moins de 30 % est mesuré : une note n'aurait pas de sens.
    public let score: Int?
    public let coveragePercent: Int
    public static let minimumCoverage = 30
    /// Au-delà, une mesure ne dit plus rien de l'état actuel.
    public static let freshness: TimeInterval = 7 * 86400

    public init(_ f: PostureFacts, now: Date = Date()) {
        func fresh(_ d: Date?) -> Bool { d.map { now.timeIntervalSince($0) < Self.freshness } ?? false }
        var list: [PostureIndicator] = []
        func add(_ id: String, _ title: String, _ weight: Int, _ state: PostureIndicator.State, _ why: String) {
            list.append(PostureIndicator(id: id, title: title, weight: weight, state: state, explanation: why))
        }
        add("lock", "Verrouillage de l'app", 10, f.appLockEnabled ? .good : .bad,
            f.appLockEnabled ? "Face ID ou code requis à l'ouverture." : "Activez le verrouillage dans Réglages.")
        add("wifi", "Chiffrement du Wi-Fi", 15, f.wifiEncrypted.map { $0 ? .good : .bad } ?? .unknown,
            f.wifiEncrypted.map { $0 ? "Le réseau actuel est chiffré." : "Réseau ouvert ou WEP : trafic local exposé." } ?? "Type de sécurité non communiqué par iOS.")
        add("devices", "Appareils du réseau reconnus", 15,
            !fresh(f.lastScan) ? .unknown : f.unacknowledgedDevices.map { $0 == 0 ? .good : $0 <= 2 ? .partial : .bad } ?? .unknown,
            !fresh(f.lastScan) ? "Aucune analyse réseau depuis 7 jours." : f.unacknowledgedDevices.map { "\($0) appareil(s) non reconnu(s)." } ?? "Aucun appareil n'a répondu.")
        add("cleartext", "Services non chiffrés", 15,
            // Un port trouvé ouvert suffit à conclure ; son absence ne vaut que si tous les appareils ont été testés.
            !fresh(f.lastScan) ? .unknown : f.cleartextServices.map { $0 > 0 ? .bad : f.cleartextUntested > 0 ? .unknown : .good } ?? .unknown,
            !fresh(f.lastScan) ? "Aucune analyse réseau depuis 7 jours."
                : f.cleartextServices == nil ? "Aucun appareil n'a répondu."
                : f.cleartextServices == 0 && f.cleartextUntested > 0 ? "FTP, Telnet et VNC non testés sur \(f.cleartextUntested) appareil(s) : lancez une analyse « Courant »."
                : "\(f.cleartextServices ?? 0) port(s) FTP, Telnet ou VNC ouvert(s).")
        let vulnerabilitiesKnown = f.softwareDeclared > 0 && fresh(f.lastVulnerabilityCheck)
        add("cve", "Vulnérabilités à vérifier", 25,
            !vulnerabilitiesKnown ? .unknown : f.exploitedMatches > 0 ? .bad : f.criticalMatches > 0 ? .partial : .good,
            f.softwareDeclared == 0 ? "Aucun logiciel déclaré." : !vulnerabilitiesKnown ? "Vérification datant de plus de 7 jours."
                : "\(f.exploitedMatches) exploitée(s) selon CISA, \(f.criticalMatches) critique(s) correspondant à vos versions.")
        add("servers", "Santé des serveurs", 10,
            f.serversChecked == 0 ? .unknown : f.serversWithIssues == 0 ? .good : f.serversWithIssues < f.serversChecked ? .partial : .bad,
            f.serversTotal == 0 ? "Aucun serveur configuré." : f.serversChecked == 0 ? "Aucun contrôle depuis 7 jours."
                : "\(f.serversWithIssues) serveur(s) en anomalie ou injoignable(s) sur \(f.serversChecked) contrôlé(s)."
                    + (f.serversTotal > f.serversChecked ? " \(f.serversTotal - f.serversChecked) sans contrôle récent." : ""))
        add("findings", "Constats de pentest ouverts", 10,
            f.openCriticalFindings.map { $0 == 0 ? .good : .bad } ?? .unknown,
            f.openCriticalFindings.map { "\($0) constat(s) élevé(s) ou critique(s) non corrigé(s)." } ?? "Aucun projet.")

        indicators = list
        let known = list.filter { $0.state != .unknown }
        let weight = known.reduce(0) { $0 + $1.weight }, total = list.reduce(0) { $0 + $1.weight }
        coveragePercent = weight * 100 / total
        score = coveragePercent < Self.minimumCoverage ? nil : Int((known.reduce(0) { $0 + $1.points } / Double(weight) * 100).rounded())
    }
}
