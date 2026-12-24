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
        /// Appareils jamais vus ; vide lors de la première analyse, qui sert de référence.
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
        var fresh: [DeviceRecord] = []
        for h in report.hosts {
            let result = ScanResultRecord(ip: h.ip.description, hostname: h.hostname, openPorts: h.openPorts.map { Int($0.port) }, date: h.lastSeen)
            context.insert(result)
            result.session = session
            let device: DeviceRecord
            if let d = known[h.ip.description] { device = d }
            else {
                device = DeviceRecord(key: "\(key)|\(h.ip)", ip: h.ip, seen: h.lastSeen)
                context.insert(device)
                device.network = network
                known[device.ip] = device
                if previous != nil { fresh.append(device) }
            }
            device.hostname = h.hostname ?? device.hostname
            device.declaredModel = h.declaredModel ?? device.declaredModel
            device.declaredVendor = h.declaredVendor ?? device.declaredVendor
            device.lastSeen = h.lastSeen
            device.respondedLastScan = true
            device.observation = try JSONEncoder().encode(h)
        }
        try save()
        return ScanOutcome(session: session, diff: previous.map { ScanDiff(from: $0, to: report) }, newDevices: fresh)
    }
    public func decodeReport(_ s: ScanSessionRecord) throws -> ScanReport { try JSONDecoder().decode(ScanReport.self, from: s.report) }

    /// Résultat d'un test de ports ciblé sur un appareil déjà connu.
    public func update(_ device: DeviceRecord, with h: HostObservation) throws {
        device.hostname = h.hostname ?? device.hostname
        device.lastSeen = h.lastSeen
        device.respondedLastScan = true
        device.observation = try JSONEncoder().encode(h)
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

    /// Renvoie l'entrée et indique si elle est nouvelle.
    public func store(_ r: VulnerabilityRecord, software: DeclaredSoftware? = nil, verdict: MatchVerdict? = nil) throws -> (entry: VulnerabilityEntry, isNew: Bool) {
        let id = r.id, data = try JSONEncoder().encode(r)
        let existing = try fetch(#Predicate<VulnerabilityEntry> { $0.cveID == id }, limit: 1).first
        let e = existing ?? VulnerabilityEntry(cveID: r.id, summary: r.summary, score: r.cvss?.score, published: r.published, isExploited: r.kevAdded != nil, record: data)
        if existing == nil { context.insert(e) }
        e.summary = r.summary; e.score = r.cvss?.score; e.isExploited = r.kevAdded != nil; e.record = data; e.updatedAt = Date()
        if let software { e.matchedSoftware = software.title; e.verdict = verdict?.rawValue }
        return (e, existing == nil)
    }

    // MARK: Serveurs

    public func store(_ health: ServerHealth, for server: ServerRecord, at date: Date = Date()) throws {
        let m = ServerMetricRecord(date: date, cpu: health.cpuPercent, memory: health.memoryPercent,
                                   disk: health.disks.map(\.usedPercent).max(), health: try JSONEncoder().encode(health))
        context.insert(m)
        m.server = server
        server.lastCheckedAt = date
        server.lastIssue = health.issues.max { $0.severity < $1.severity }?.message
        try save()
    }

    // MARK: Alertes

    /// Renvoie nil si une alerte identique attend déjà d'être acquittée.
    @discardableResult
    public func raise(_ e: SecurityEvent) throws -> SecurityAlertRecord? {
        let key = e.key
        guard try count(#Predicate<SecurityAlertRecord> { $0.key == key && !$0.isAcknowledged }) == 0 else { return nil }
        let a = SecurityAlertRecord(uuid: e.id, key: e.key, date: e.date, module: e.module, severity: e.severity, title: e.title, detail: e.detail)
        context.insert(a)
        try save()
        return a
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

    /// Numéro de séquence de la première entrée altérée, ou nil si le journal est intact.
    public func firstTamperedSequence() throws -> Int? {
        let entries = try fetch(nil as Predicate<CommandHistoryRecord>?, sort: [SortDescriptor(\.sequence)])
        let i = AuditChain.firstBrokenIndex(entries.map { .init(content: $0.canonical, hash: $0.chainHash) }, anchor: try settings().auditAnchor)
        return i.map { entries[$0].sequence }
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
        if let last = old.last { s.auditAnchor = last.chainHash }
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
#endif
