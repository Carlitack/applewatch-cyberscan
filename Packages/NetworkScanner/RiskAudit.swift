import CyberCore
import Foundation

/// Évalue le risque d'un scan réseau : services dangereux exposés, postes d'administration accessibles, etc.
/// Analyse purement défensive d'un rapport déjà obtenu dans le périmètre autorisé.
public struct NetworkFinding: Codable, Sendable, Identifiable, Equatable {
    public var id: String { "\(check)|\(host)" }
    public let check: String
    public let title: String
    public let host: String
    public let severity: Severity
    public let detail: String
    public let recommendation: String
    public init(_ check: String, _ title: String, host: String, _ severity: Severity, _ detail: String, _ recommendation: String) {
        self.check = check; self.title = title; self.host = host; self.severity = severity; self.detail = detail; self.recommendation = recommendation
    }
}

public enum NetworkRisk {
    /// Port → (identifiant, intitulé, gravité, explication, recommandation).
    struct Rule { let title: String; let severity: Severity; let why: String; let fix: String }
    static let rules: [UInt16: Rule] = [
        23: Rule(title: "Telnet exposé (en clair)", severity: .high, why: "Telnet transmet identifiants et commandes sans chiffrement.", fix: "Désactivez Telnet ; utilisez SSH."),
        21: Rule(title: "FTP exposé (en clair)", severity: .high, why: "FTP envoie les identifiants en clair.", fix: "Passez à SFTP/FTPS, ou coupez le service."),
        3389: Rule(title: "Bureau à distance (RDP) exposé", severity: .high, why: "RDP ouvert sur le réseau est une cible d'attaque et de force brute.", fix: "Restreignez par VPN/pare-feu, activez NLA et l'authentification forte."),
        5900: Rule(title: "VNC exposé", severity: .high, why: "VNC est souvent sans chiffrement et mal authentifié.", fix: "Tunnelisez via SSH/VPN ; exigez un mot de passe fort."),
        445: Rule(title: "Partage SMB exposé", severity: .medium, why: "SMB ouvert expose fichiers et identifiants (relais NTLM).", fix: "Limitez SMB au strict nécessaire, désactivez SMBv1, signez les sessions."),
        139: Rule(title: "NetBIOS exposé", severity: .medium, why: "NetBIOS révèle noms et partages, et facilite le relais.", fix: "Désactivez NetBIOS sur TCP/IP si inutile."),
        2375: Rule(title: "API Docker sans TLS", severity: .critical, why: "Le port 2375 donne un contrôle total de l'hôte Docker sans authentification.", fix: "Fermez 2375 ; n'exposez l'API qu'en TLS mutuel (2376) ou via socket local."),
        3306: Rule(title: "MySQL exposé au réseau", severity: .high, why: "Une base de données ne devrait pas être joignable depuis le réseau.", fix: "Liez MySQL à localhost ou filtrez par pare-feu ; mots de passe forts."),
        5432: Rule(title: "PostgreSQL exposé au réseau", severity: .high, why: "Base de données joignable depuis le réseau.", fix: "Écoute locale ou pare-feu ; pg_hba.conf restrictif."),
        6379: Rule(title: "Redis exposé", severity: .critical, why: "Redis est souvent sans authentification par défaut : lecture/écriture totale, voire exécution.", fix: "Activez requirepass, liez à localhost, mode protégé."),
        27017: Rule(title: "MongoDB exposé", severity: .high, why: "MongoDB exposé sans authentification = fuite de données classique.", fix: "Activez l'authentification, liez à localhost/pare-feu."),
        9200: Rule(title: "Elasticsearch exposé", severity: .high, why: "Elasticsearch ouvert expose les index sans authentification par défaut.", fix: "Activez la sécurité, filtrez par pare-feu."),
        5984: Rule(title: "CouchDB exposé", severity: .high, why: "CouchDB ouvert peut exposer toutes les bases.", fix: "Authentification, écoute restreinte."),
        11211: Rule(title: "Memcached exposé", severity: .high, why: "Memcached ouvert fuit des données et sert d'amplificateur DDoS.", fix: "Liez à localhost, désactivez UDP."),
        1433: Rule(title: "SQL Server exposé", severity: .high, why: "Base de données joignable depuis le réseau.", fix: "Pare-feu, écoute restreinte, comptes forts."),
    ]
    static let printers: Set<UInt16> = [9100, 515, 631]

    public static func assess(_ report: ScanReport) -> [NetworkFinding] { assess(hosts: report.hosts) }

    public static func assess(hosts: [HostObservation]) -> [NetworkFinding] {
        var out: [NetworkFinding] = []
        for host in hosts {
            let name = host.displayName
            let open = Set(host.openPorts.map(\.port))
            for p in host.openPorts.map(\.port) {
                if let r = rules[p] {
                    out.append(.init("svc-\(p)", r.title, host: name, r.severity, "\(r.why) (\(host.ip):\(p)) Déduit du numéro de port ouvert : le service n'a pas été interrogé. Lancez l'audit de cette machine pour le confirmer.", r.fix))
                }
            }
            if !open.isDisjoint(with: printers) {
                out.append(.init("printer", "Imprimante réseau exposée", host: name, .low, "Ports d'impression ouverts sur \(host.ip). Les imprimantes exposées fuient des documents et servent de point d'entrée.", "Placez les imprimantes sur un VLAN isolé, changez les identifiants d'administration."))
            }
            // Un hôte cumulant plusieurs services sensibles mérite une attention particulière.
            let sensitive = open.intersection(Set(rules.keys))
            if sensitive.count >= 3 {
                out.append(.init("multi", "Hôte très exposé", host: name, .high, "\(host.ip) expose \(sensitive.count) services sensibles : \(sensitive.sorted().map { "\($0)" }.joined(separator: ", ")).", "Réduisez la surface : ne gardez ouverts que les services indispensables, derrière un pare-feu."))
            }
        }
        // Tri du plus grave au moins grave.
        return out.sorted { $0.severity != $1.severity ? $0.severity > $1.severity : $0.id < $1.id }
    }

    /// Niveau de risque global, pour un résumé rapide.
    public static func level(_ findings: [NetworkFinding]) -> Severity {
        findings.map(\.severity).max() ?? .info
    }
}
