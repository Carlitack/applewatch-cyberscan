import CyberCore
import Foundation
import OSINT
import PentestManager

/// Un échange avec un service : ce que l'on envoie, puis quand cesser de lire.
public struct Step: Sendable {
    public let send: Data?
    /// Vrai quand la réponse est complète ; sinon la lecture s'arrête au délai ou à la fermeture.
    public let isComplete: @Sendable (Data) -> Bool
    public init(_ send: Data? = nil, until isComplete: @escaping @Sendable (Data) -> Bool) { self.send = send; self.isComplete = isComplete }
    public init(_ line: String, until isComplete: @escaping @Sendable (Data) -> Bool) { self.init(Data(line.utf8), until: isComplete) }
}

public protocol AuditTransport: Sendable {
    /// Renvoie une réponse par étape (vide si le service s'est tu). Échoue seulement si la connexion ne s'ouvre pas.
    /// `tls` : session chiffrée SANS vérifier le certificat, pour lire les services auto-signés. Aucun secret n'y transite.
    func exchange(host: String, port: UInt16, tls: Bool, steps: [Step], timeout: Duration) async throws -> [Data]
}

/// Logiciel annoncé par le service, avec ses identifiants CPE quand ils sont connus.
public struct DetectedSoftware: Codable, Sendable, Hashable {
    public let vendor: String, product: String, version: String
    public let title: String
    /// Suffixe de distribution présent : des correctifs ont pu être rétroportés sans changer la version.
    public let isDistributionBuild: Bool
}

public struct AuditedService: Codable, Sendable, Identifiable, Equatable {
    public var id: UInt16 { port }
    public let port: UInt16
    /// Protocole reconnu dans la réponse ; nil si le service n'a rien dit d'identifiable.
    public var name: String?
    public var software: [DetectedSoftware] = []
    /// Extrait imprimable de la réponse.
    public var banner: String?
    public var tls: [String] = []
    public var certificate: CertificateInfo?
    public init(port: UInt16) { self.port = port }
}

public struct AuditFinding: Codable, Sendable, Identifiable, Equatable {
    public var id: String { "\(check)|\(port)" }
    public let check: String
    public let port: UInt16
    public let title: String
    public let category: PentestCategory
    public let severity: Severity
    /// Ce que le service a réellement répondu.
    public let evidence: String
    public let recommendation: String
    /// Référence CWE.
    public let reference: String
    public init(_ check: String, port: UInt16, _ title: String, _ category: PentestCategory, _ severity: Severity,
                evidence: String, recommendation: String, reference: String) {
        self.check = check; self.port = port; self.title = title; self.category = category; self.severity = severity
        self.evidence = evidence; self.recommendation = recommendation; self.reference = reference
    }
}

public struct AuditReport: Codable, Sendable, Equatable {
    public let host: String
    public let startedAt: Date
    public var finishedAt: Date
    public var accessChecks: Bool
    public var services: [AuditedService]
    public var findings: [AuditFinding]
    public init(host: String, startedAt: Date, finishedAt: Date, accessChecks: Bool, services: [AuditedService], findings: [AuditFinding]) {
        self.host = host; self.startedAt = startedAt; self.finishedAt = finishedAt; self.accessChecks = accessChecks
        self.services = services; self.findings = findings
    }
    public func json() throws -> Data { try JSONEncoder.export.encode(self) }
    /// Logiciels distincts, à rapprocher des CVE.
    public var software: [DetectedSoftware] {
        var seen = Set<DetectedSoftware>()
        return services.flatMap(\.software).filter { seen.insert($0).inserted }
    }
}
