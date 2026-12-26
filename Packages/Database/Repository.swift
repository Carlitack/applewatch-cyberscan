#if canImport(SwiftData)
import CryptoSecurity
import CyberCore
import Foundation
import NetworkScanner
import OSINT
import SecurityEngine
import SSHManager
import SwiftData
import VulnerabilityMonitor

public enum CyberDatabase {
    public static func container(inMemory: Bool = false) throws -> ModelContainer {
        // Absent au tout premier lancement : CoreData s'en remet, mais après une longue série d'erreurs.
        if !inMemory { try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true) }
        let schema = Schema(versionedSchema: SchemaV1.self)
        let configuration = ModelConfiguration("CyberWatch", schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        // Sans plan : un plan refuse toute base dont l'empreinte n'y figure pas. La migration légère automatique
        // accepte les ajouts dotés d'une valeur par défaut, quelle que soit la version installée auparavant.
        return try ModelContainer(for: schema, configurations: configuration)
    }
}

/// Toutes les écritures passent ici ; les vues lisent avec `@Query`.
@MainActor
public final class Repository {
    public let context: ModelContext
    /// Retenu explicitement : `mainContext` ne garde pas son conteneur en vie.
    private let container: ModelContainer
    public init(container: ModelContainer) { self.container = container; context = container.mainContext }

    public func fetch<T: PersistentModel>(_ predicate: Predicate<T>? = nil, sort: [SortDescriptor<T>] = [], limit: Int? = nil) throws -> [T] {
        var d = FetchDescriptor(predicate: predicate, sortBy: sort)
        d.fetchLimit = limit
        return try context.fetch(d)
    }
    public func count<T: PersistentModel>(_ predicate: Predicate<T>) throws -> Int { try context.fetchCount(FetchDescriptor(predicate: predicate)) }
    public func save() throws { if context.hasChanges { try context.save() } }

    // MARK: Réglages et périmètre

    public func settings() throws -> SettingsRecord {
        if let s = try fetch(nil as Predicate<SettingsRecord>?, limit: 1).first { return s }
        let s = SettingsRecord()
        context.insert(s)
        try save()
        return s
    }
    public func policy() throws -> ScopePolicy { ScopePolicy(scopes: try fetch(nil as Predicate<ScopeRecord>?).compactMap(\.value)) }

    /// Retire l'autorisation et les réseaux, appareils et analyses qui en dépendent.
    public func delete(_ scope: ScopeRecord) throws {
        let prefix = scope.uuid.uuidString
        try fetch(nil as Predicate<NetworkRecord>?).filter { $0.key.hasPrefix(prefix) }.forEach(context.delete)
        context.delete(scope)
        try save()
    }

    // MARK: Réseau

    public struct ScanOutcome {
        public let session: ScanSessionRecord
        public let diff: ScanDiff?
        /// Appareils jamais vus ; vide tant qu'aucun appareil n'est connu : la première analyse sert de référence.
        public let newDevices: [DeviceRecord]
    }

    public func store(_ report: ScanReport, scope: AuthorizedScope) throws -> ScanOutcome {
        let key = "\(scope.id.uuidString)|\(report.network)"
        let network: NetworkRecord
        if let n = try fetch(#Predicate<NetworkRecord> { $0.key == key }, limit: 1).first { network = n }
        else { network = NetworkRecord(key: key, cidr: report.network.description, label: scope.label); context.insert(network) }
        network.updatedAt = report.finishedAt
        let previous = network.sessions.max { $0.startedAt < $1.startedAt }.flatMap { try? decodeReport($0) }

        let session = ScanSessionRecord(uuid: report.id, startedAt: report.startedAt, finishedAt: report.finishedAt,
                                        hostCount: report.hosts.count, portCount: report.ports.count, report: try JSONEncoder().encode(report))
        context.insert(session)
        session.network = network

        var known = Dictionary(network.devices.map { ($0.ip, $0) }, uniquingKeysWith: { a, _ in a })
        known.values.forEach { $0.respondedLastScan = false }
        // Les appareils connus survivent à la purge des analyses : ce sont eux la référence, pas l'analyse précédente.
        let hasBaseline = !known.isEmpty
        var fresh: [DeviceRecord] = []
        let tested = Set(report.ports)
        for h in report.hosts {
            let result = ScanResultRecord(ip: h.ip.description, hostname: h.hostname, openPorts: h.openPorts.map { Int($0.port) }, date: h.lastSeen)
            context.insert(result)
            result.session = session
            let device: DeviceRecord
            let before = known[h.ip.description]?.lastObservation
            if let d = known[h.ip.description] { device = d }
            else {
                device = DeviceRecord(key: "\(key)|\(h.ip)", ip: h.ip, seen: h.lastSeen)
                context.insert(device)
                device.network = network
                known[device.ip] = device
                if hasBaseline { fresh.append(device) }
            }
            device.hostname = h.hostname ?? device.hostname
            device.declaredModel = h.declaredModel ?? device.declaredModel
            device.declaredVendor = h.declaredVendor ?? device.declaredVendor
            device.lastSeen = h.lastSeen
            device.respondedLastScan = true
            device.observation = try JSONEncoder().encode(h.completed(by: before, tested: tested))
        }
        try save()
        return ScanOutcome(session: session, diff: previous.map { ScanDiff(from: $0, to: report) }, newDevices: fresh)
    }
    public func decodeReport(_ s: ScanSessionRecord) throws -> ScanReport { try JSONDecoder().decode(ScanReport.self, from: s.report) }

    /// Résultat d'un test de ports ciblé sur un appareil déjà connu.
    public func update(_ device: DeviceRecord, with h: HostObservation, tested: [UInt16]) throws {
        device.hostname = h.hostname ?? device.hostname
        device.lastSeen = h.lastSeen
        device.respondedLastScan = true
        device.observation = try JSONEncoder().encode(h.completed(by: device.lastObservation, tested: Set(tested)))
        try save()
    }

    // MARK: OSINT

    @discardableResult
    public func store(_ report: OSINTReport) throws -> DomainRecord {
        let name = report.query, data = try JSONEncoder().encode(report)
        let domain: DomainRecord
        if let d = try fetch(#Predicate<DomainRecord> { $0.name == name }, limit: 1).first {
            domain = d
            d.report = data; d.updatedAt = Date()
            d.addresses.forEach(context.delete)
        } else { domain = DomainRecord(name: name, report: data); context.insert(domain) }
        for ip in report.ipRegistrations {
            let a = IPAddressRecord(address: ip.address, organization: ip.organization ?? ip.networkName, country: ip.country)
            context.insert(a)
            a.domain = domain
        }
        try save()
        return domain
    }

    // MARK: Vulnérabilités

    /// Renvoie l'entrée, indique si elle est nouvelle, et si son exploitation vient d'être constatée.
    @discardableResult
    public func store(_ r: VulnerabilityRecord, software: DeclaredSoftware? = nil, verdict: MatchVerdict? = nil) throws -> (entry: VulnerabilityEntry, isNew: Bool, becameExploited: Bool) {
        let id = r.id, existing = try fetch(#Predicate<VulnerabilityEntry> { $0.cveID == id }, limit: 1).first
        var r = r
        // KEV ou EPSS injoignable : l'absence de réponse n'efface pas ce qui était établi.
        if let old = existing?.decoded { r.kevAdded = r.kevAdded ?? old.kevAdded; r.epss = r.epss ?? old.epss }
        let data = try JSONEncoder().encode(r)
        let e = existing ?? VulnerabilityEntry(cveID: r.id, summary: r.summary, score: r.cvss?.score, published: r.published, isExploited: r.kevAdded != nil, record: data)
        if existing == nil { context.insert(e) }
        // Un favori déjà enregistré est nouveau pour le logiciel qui vient de lui correspondre.
        let isNew = software == nil ? existing == nil : existing?.verdict == nil
        let becameExploited = existing?.isExploited == false && r.kevAdded != nil
        // Traitée avant que l'exploitation soit connue : la décision est à revoir.
        if becameExploited { e.isDismissed = false }
        e.summary = r.summary; e.score = r.cvss?.score; e.isExploited = r.kevAdded != nil; e.record = data; e.updatedAt = Date()
        if let software { e.matchedSoftware = software.title; e.verdict = verdict?.rawValue }
        return (e, isNew, becameExploited && !isNew)
    }

    /// Retire les correspondances qui n'ont plus lieu d'être : logiciel supprimé, ou publication corrigée par NVD (`gone`).
    /// Une CVE qui concerne aussi un autre logiciel déclaré lui est rattachée ; un favori est conservé.
    @discardableResult
    public func reconcileVulnerabilities(with software: DeclaredSoftware? = nil, gone: (String) -> Bool = { _ in true }) throws -> Int {
        let declared = try fetch(nil as Predicate<SoftwareRecord>?).compactMap { try? DeclaredSoftware(id: $0.uuid, vendor: $0.vendor, product: $0.product, version: $0.version) }
        let titles = Set(declared.map(\.title)), entries = try fetch(#Predicate<VulnerabilityEntry> { $0.verdict != nil })
        var removed = 0
        for e in entries {
            let isStale = if let software { e.matchedSoftware == software.title && gone(e.cveID) } else { !titles.contains(e.matchedSoftware ?? "") }
            guard isStale else { continue }
            let other = e.decoded.flatMap { r in
                declared.lazy.filter { $0.id != software?.id }.map { ($0, MatchingEngine.evaluate($0, against: r)) }.first { $0.1.needsReview }
            }
            if let other { e.matchedSoftware = other.0.title; e.verdict = other.1.rawValue; continue }
            e.matchedSoftware = nil; e.verdict = nil; removed += 1
            if !e.isFavorite { context.delete(e) }
        }
        try save()
        return removed
    }
    public func delete(_ software: [SoftwareRecord]) throws {
        software.forEach(context.delete)
        try save()
        try reconcileVulnerabilities()
    }

    // MARK: Serveurs

    public func store(_ health: ServerHealth, for server: ServerRecord, at date: Date = Date()) throws {
        let m = ServerMetricRecord(date: date, cpu: health.cpuPercent, memory: health.memoryPercent,
                                   disk: health.disks.map(\.usedPercent).max(), health: try JSONEncoder().encode(health))
        context.insert(m)
        m.server = server
        server.lastCheckedAt = date
        server.lastIssue = health.issues.max { $0.severity < $1.severity }?.message
        server.lastFailure = nil; server.lastFailureAt = nil
        try save()
    }

    /// Contrôle sans réponse : l'ancien résultat ne prouve plus rien. Renvoie vrai si le serveur répondait jusque-là.
    public func storeFailure(_ reason: String, for server: ServerRecord, at date: Date = Date()) throws -> Bool {
        let wasReachable = server.lastFailure == nil
        server.lastFailure = reason; server.lastFailureAt = date
        try save()
        return wasReachable
    }

    // MARK: Alertes

    /// Renvoie l'alerte à signaler, ou nil si une alerte au moins aussi grave attend déjà d'être acquittée.
    /// Une aggravation met à jour l'alerte en attente et doit être signalée de nouveau.
    @discardableResult
    public func raise(_ e: SecurityEvent) throws -> SecurityAlertRecord? {
        let key = e.key
        let waiting = try fetch(#Predicate<SecurityAlertRecord> { $0.key == key && !$0.isAcknowledged })
        if let worst = waiting.max(by: { $0.level < $1.level }) {
            guard e.severity > worst.level else { return nil }
            worst.severity = e.severity.rawValue; worst.title = e.title; worst.detail = e.detail; worst.date = e.date
            try save()
            return worst
        }
        let a = SecurityAlertRecord(uuid: e.id, key: e.key, date: e.date, module: e.module, severity: e.severity, title: e.title, detail: e.detail)
        context.insert(a)
        try save()
        return a
    }

    // MARK: Score

    /// Faits mesurés, hors chiffrement du Wi-Fi que seul l'iPhone connaît. Ce qui n'a pas été vérifié récemment reste nil.
    public func postureFacts(wifiEncrypted: Bool?, now: Date = Date()) throws -> PostureFacts {
        let limit = now.addingTimeInterval(-Posture.freshness)
        var f = PostureFacts()
        f.appLockEnabled = try settings().appLock
        f.wifiEncrypted = wifiEncrypted
        // Une analyse sans aucune réponse ne dit rien du réseau.
        f.lastScan = try fetch(#Predicate<ScanSessionRecord> { $0.hostCount > 0 }, sort: [SortDescriptor(\.finishedAt, order: .reverse)], limit: 1).first?.finishedAt
        // Les réseaux analysés il y a longtemps ne comptent plus.
        let present = try fetch(#Predicate<DeviceRecord> { $0.respondedLastScan && $0.lastSeen > limit })
        if !present.isEmpty {
            f.unacknowledgedDevices = present.count { !$0.isAcknowledged }
            let seen = present.map(\.lastObservation)
            f.cleartextServices = seen.reduce(0) { n, h in n + (h?.openPorts.count { WellKnownPorts.cleartext.contains($0.port) } ?? 0) }
            f.cleartextUntested = seen.count { ($0?.cleartextCheckedAt ?? .distantPast) <= limit }
        }
        let software = try fetch(nil as Predicate<SoftwareRecord>?)
        f.softwareDeclared = software.count
        // La vérification n'est à jour que si chaque logiciel l'est.
        f.lastVulnerabilityCheck = software.contains { $0.lastCheckedAt == nil } ? nil : software.compactMap(\.lastCheckedAt).min()
        let matches = try fetch(#Predicate<VulnerabilityEntry> { $0.verdict != nil && !$0.isDismissed })
        f.exploitedMatches = matches.count(where: \.isExploited)
        f.criticalMatches = matches.count { !$0.isExploited && ($0.score ?? 0) >= 9 }
        let servers = try fetch(nil as Predicate<ServerRecord>?).map { $0.condition(at: now) }
        f.serversTotal = servers.count
        f.serversWithIssues = servers.count { if case .problem = $0 { true } else { false } }
        f.serversChecked = f.serversWithIssues + servers.count { $0 == .good }
        if try !fetch(nil as Predicate<PentestProjectRecord>?, limit: 1).isEmpty {
            f.openCriticalFindings = try count(#Predicate<PentestFindingRecord> { $0.status == "open" && ($0.severity == "high" || $0.severity == "critical") })
        }
        return f
    }

    // MARK: Journal

    public func log(_ o: CyberOperation) throws {
        guard o.status.isFinal else { return }
        let id = o.id
        guard try count(#Predicate<CommandHistoryRecord> { $0.uuid == id }) == 0 else { return }
        let s = try settings()
        let last = try fetch(nil as Predicate<CommandHistoryRecord>?, sort: [SortDescriptor(\.sequence, order: .reverse)], limit: 1).first
        s.auditSequence += 1
        let entry = CommandHistoryRecord(operation: o, sequence: s.auditSequence)
        entry.chainHash = AuditChain.hash(previous: last?.chainHash ?? s.auditAnchor, content: entry.canonical)
        context.insert(entry)
        try save()
    }

    /// État final déjà inscrit au journal, y compris avant un redémarrage de l'app.
    public func loggedOperation(_ id: UUID) throws -> CyberOperation? {
        guard let e = try fetch(#Predicate<CommandHistoryRecord> { $0.uuid == id }, limit: 1).first,
              let module = ModuleID(rawValue: e.module), let status = OperationStatus(rawValue: e.status) else { return nil }
        var o = CyberOperation(id: id, createdAt: e.date, module: module, action: e.action, scope: e.scope)
        if status == .completed { try o.transition(to: .running, at: e.date) }
        try o.transition(to: status, result: e.result, at: e.finishedAt)
        return o
    }

    /// Numéro de séquence de la première entrée altérée ou manquante, ou nil si le journal est intact.
    public func firstTamperedSequence() throws -> Int? {
        let entries = try fetch(nil as Predicate<CommandHistoryRecord>?, sort: [SortDescriptor(\.sequence)])
        let s = try settings()
        if let i = AuditChain.firstBrokenIndex(entries.map { .init(content: $0.canonical, hash: $0.chainHash) }, anchor: s.auditAnchor) { return entries[i].sequence }
        // La chaîne ne voit pas l'effacement des dernières entrées : le compteur, si.
        guard let last = entries.last?.sequence ?? s.auditPurgedThrough else { return nil }
        return last == s.auditSequence ? nil : last + 1
    }

    // MARK: Rétention

    /// Supprime l'historique technique au-delà de la durée choisie. Projets, favoris et appareils sont conservés.
    public func purge(now: Date = Date()) throws {
        let s = try settings()
        let limit = now.addingTimeInterval(-Double(s.retentionDays) * 86400)
        try fetch(#Predicate<ScanSessionRecord> { $0.startedAt < limit }).forEach(context.delete)
        try fetch(#Predicate<ServerMetricRecord> { $0.date < limit }).forEach(context.delete)
        try fetch(#Predicate<LatencySampleRecord> { $0.date < limit }).forEach(context.delete)
        try fetch(#Predicate<BluetoothDeviceRecord> { $0.lastSeen < limit }).forEach(context.delete)
        try fetch(#Predicate<SecurityAlertRecord> { $0.isAcknowledged && $0.date < limit }).forEach(context.delete)
        // Purge un préfixe continu du journal, puis ancre la chaîne sur la dernière entrée retirée.
        let old = try fetch(nil as Predicate<CommandHistoryRecord>?, sort: [SortDescriptor(\.sequence)]).prefix { $0.finishedAt < limit }
        if let last = old.last { s.auditAnchor = last.chainHash; s.auditPurgedThrough = last.sequence }
        old.forEach(context.delete)
        try save()
    }

    /// Export lisible du journal (JSON).
    public func exportHistory() throws -> Data {
        struct Row: Encodable { let sequence: Int, date: Date, module: String, action: String, scope: String?, status: String, result: String?, hash: String }
        return try JSONEncoder.export.encode(try fetch(nil as Predicate<CommandHistoryRecord>?, sort: [SortDescriptor(\.sequence)]).map {
            Row(sequence: $0.sequence, date: $0.date, module: $0.module, action: $0.action, scope: $0.scope, status: $0.status, result: $0.result, hash: $0.chainHash)
        })
    }
}

extension VulnerabilityEntry {
    public var decoded: VulnerabilityRecord? { try? JSONDecoder().decode(VulnerabilityRecord.self, from: record) }
}

extension DeviceRecord {
    /// Dernière observation, complétée par les ports que l'analyse la plus récente n'a pas testés.
    public var lastObservation: HostObservation? { observation.flatMap { try? JSONDecoder().decode(HostObservation.self, from: $0) } }
}

extension ServerRecord {
    public enum Condition: Sendable, Equatable {
        case never, good
        /// Dernier contrôle trop ancien pour conclure.
        case stale
        case problem(String)
        /// Ce qui empêche de considérer le serveur comme sain.
        public var issue: String? {
            switch self {
            case .problem(let s): s
            case .stale: "Dernier contrôle il y a plus de 7 jours"
            case .never, .good: nil
            }
        }
    }
    public func condition(at date: Date = Date()) -> Condition {
        if let f = lastFailure { return .problem("Injoignable : \(f)") }
        guard let checked = lastCheckedAt else { return .never }
        if let i = lastIssue { return .problem(i) }
        return date.timeIntervalSince(checked) < Posture.freshness ? .good : .stale
    }
}
#endif
