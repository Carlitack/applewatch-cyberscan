import CyberCore
import Foundation

public struct OSINTReport: Codable, Sendable, Identifiable, Equatable {
    public enum Subject: String, Codable, Sendable { case domain, ip }
    public var id = UUID()
    public var query: String
    public var subject: Subject
    public var date: Date
    public var records: [DNSRecord] = []
    public var dnssecValidated: Bool?
    public var registration: DomainRegistration?
    public var ipRegistrations: [IPRegistration] = []
    public var tls: TLSInspection?
    /// Sources en échec : affichées pour ne pas confondre « absent » et « non obtenu ».
    public var failures: [String: String] = [:]

    public func json() throws -> Data { try JSONEncoder.export.encode(self) }

    /// Rapport textuel commun à l'affichage et au PDF.
    public func sections() -> [(title: String, lines: [String])] {
        func day(_ d: Date?) -> String { d.map { $0.formatted(.iso8601.year().month().day()) } ?? "non communiqué" }
        var out: [(String, [String])] = []
        if let r = registration {
            out.append(("Enregistrement (RDAP)", [
                "Registrar : \(r.registrar ?? "non communiqué")", "Créé le : \(day(r.registeredAt))",
                "Expire le : \(day(r.expiresAt))", "Modifié le : \(day(r.updatedAt))",
                "DNSSEC : \(r.dnssecSigned.map { $0 ? "signé" : "non signé" } ?? "non communiqué")",
                "Statut : \(r.status.isEmpty ? "—" : r.status.joined(separator: ", "))",
                "Serveurs DNS : \(r.nameservers.isEmpty ? "—" : r.nameservers.joined(separator: ", "))",
            ]))
        }
        if !records.isEmpty { out.append(("Enregistrements DNS", records.map { "\($0.type.name)  \($0.name) → \($0.value)  (TTL \($0.ttl))" })) }
        if let t = tls, let leaf = t.chain.first {
            out.append(("Certificat TLS", [
                "Sujet : \(leaf.subject)", "Émetteur : \(leaf.issuer)", "Valide du \(day(leaf.notBefore)) au \(day(leaf.notAfter))",
                "Validation système : \(t.trusted ? "réussie" : "échouée — \(t.trustError ?? "raison inconnue")")",
                "Protocole négocié : \(t.protocolVersion ?? "—")", "Noms couverts : \(leaf.alternativeNames.joined(separator: ", "))",
                "SHA-256 : \(leaf.sha256)",
            ]))
        }
        if !ipRegistrations.isEmpty {
            out.append(("Adresses IP (RDAP)", ipRegistrations.map {
                "\($0.address) : \($0.organization ?? $0.networkName ?? "—"), \($0.country ?? "pays non communiqué"), \($0.range ?? "—")"
            }))
        }
        if !failures.isEmpty { out.append(("Sources non obtenues", failures.sorted { $0.key < $1.key }.map { "\($0.key) : \($0.value)" })) }
        return out
    }
}

public struct OSINTInvestigator: Sendable {
    let dns: DNSClient
    let rdap: RDAPClient
    let tls: (any TLSInspecting)?
    public init(http: any HTTPClient, provider: DNSClient.Provider = .cloudflare, tls: (any TLSInspecting)?) {
        dns = DNSClient(http: http, provider: provider)
        rdap = RDAPClient(http: http)
        self.tls = tls
    }

    public func investigate(_ query: String) async throws -> OSINTReport {
        if let ip = IPv4(query.trimmingCharacters(in: .whitespaces)) { return try await investigate(ip: ip) }
        guard let name = Hostname.publicDomain(query) else {
            throw CyberError.invalidInput("Saisissez un nom de domaine (exemple.fr) ou une adresse IPv4 publique.")
        }
        return try await investigate(domain: name)
    }

    private func investigate(domain: String) async throws -> OSINTReport {
        var report = OSINTReport(query: domain, subject: .domain, date: Date())
        async let registration = attempt { try await registeredDomain(domain) }
        async let inspection = attempt { [tls] in try await tls?.inspect(host: domain) }

        let answers = await withTaskGroup(of: (DNSRecordType, Result<DNSAnswer, any Error>).self) { group in
            for type in DNSRecordType.domainTypes { group.addTask { [dns] in (type, await attempt { try await dns.query(domain, type) }) } }
            var out: [(DNSRecordType, Result<DNSAnswer, any Error>)] = []
            for await r in group { out.append(r) }
            return out
        }
        var records = Set<DNSRecord>()
        var validated: [Bool] = []
        for (type, result) in answers {
            switch result {
            case .success(let a):
                records.formUnion(a.records)
                if !a.records.isEmpty { validated.append(a.authenticated) }
            case .failure(let e): report.failures["DNS \(type.name)"] = e.localizedDescription
            }
        }
        report.records = records.sorted { ($0.type.name, $0.value) < ($1.type.name, $1.value) }
        report.dnssecValidated = validated.isEmpty ? nil : validated.allSatisfy { $0 }

        switch await registration {
        case .success(let r): report.registration = r
        case .failure(let e): report.failures["RDAP"] = e.localizedDescription
        }
        switch await inspection {
        case .success(let t): report.tls = t
        case .failure(let e): report.failures["TLS"] = e.localizedDescription
        }
        try Task.checkCancellation()

        // Trois adresses au plus : inutile de solliciter le registre pour tout un CDN.
        for ip in report.records.filter({ $0.type == .a }).prefix(3).map(\.value) {
            switch await attempt({ try await rdap.ip(ip) }) {
            case .success(let r): report.ipRegistrations.append(r)
            case .failure(let e): report.failures["RDAP \(ip)"] = e.localizedDescription
            }
        }
        try Task.checkCancellation()
        // Si toutes les sources ont échoué, il n'y a pas de rapport à montrer.
        if report.records.isEmpty && report.registration == nil && report.tls == nil { throw CyberError.notFound(domain) }
        return report
    }

    private func investigate(ip: IPv4) async throws -> OSINTReport {
        guard !ip.isPrivate, ip.value >> 24 != 127 else { throw CyberError.invalidInput("\(ip) est une adresse privée : aucune information publique n'existe.") }
        var report = OSINTReport(query: ip.description, subject: .ip, date: Date())
        let v = ip.value
        async let registration = attempt { try await rdap.ip(ip.description) }
        let reverse = await attempt { try await dns.query("\(v & 255).\(v >> 8 & 255).\(v >> 16 & 255).\(v >> 24).in-addr.arpa", .ptr) }
        switch reverse {
        case .success(let a): report.records = a.records
        case .failure(let e): report.failures["DNS PTR"] = e.localizedDescription
        }
        switch await registration {
        case .success(let r): report.ipRegistrations = [r]
        case .failure(let e): report.failures["RDAP"] = e.localizedDescription
        }
        try Task.checkCancellation()
        if report.records.isEmpty && report.ipRegistrations.isEmpty { throw CyberError.notFound(ip.description) }
        return report
    }

    /// RDAP ne connaît que le domaine enregistré : remonte les sous-domaines (a.b.exemple.fr → exemple.fr).
    private func registeredDomain(_ domain: String) async throws -> DomainRegistration {
        var labels = domain.split(separator: ".")
        while true {
            do { return try await rdap.domain(labels.joined(separator: ".")) }
            catch let e as CyberError {
                guard case .notFound = e, labels.count > 2 else { throw e }
                labels.removeFirst()
            }
        }
    }
}

private func attempt<T: Sendable>(_ body: @Sendable () async throws -> T) async -> Result<T, any Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}
