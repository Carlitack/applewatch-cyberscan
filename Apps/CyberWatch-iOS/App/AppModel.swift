import BackgroundTasks
import CryptoSecurity
import CyberCore
import Database
import NetworkScanner
import SecurityEngine
import SwiftData
import SwiftUI
import UserNotifications
import VulnerabilityMonitor
import WiFiAnalyzer

/// Racine de composition : crée les services, les modèles de module et le pont vers la montre.
@Observable
final class AppModel {
    /// Lu dans Info.plist : AltStore renomme cet identifiant en même temps que l'app.
    static let refreshTaskID = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.first ?? "com.carlitack.cyberwatch.refresh"

    let container: ModelContainer
    let services: AppServices
    let network: NetworkModel
    let wifi: WiFiModel
    let bluetooth: BluetoothModel
    let audit: AuditModel
    let appAudit: AppAuditModel
    let flipper: FlipperModel
    let capture: CaptureModel
    let osint: OSINTModel
    let vulnerabilities: VulnerabilityModel
    let servers: ServersModel
    let watch: WatchCoordinator
    private(set) var posture = Posture(PostureFacts())
    private(set) var isLocked = false
    @ObservationIgnored private let presenter = NotificationPresenter()
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?

    init(container: ModelContainer, testing: Bool) throws {
        self.container = container
        let secrets: any SecretStore = testing ? InMemorySecretStore() : KeychainSecretStore()
        services = AppServices(repository: Repository(container: container), http: SecureHTTPClient(), secrets: secrets)
        let settings = try services.repository.settings()
        network = NetworkModel(services)
        wifi = WiFiModel(services)
        bluetooth = BluetoothModel(services)
        audit = AuditModel(services)
        appAudit = AppAuditModel(services)
        flipper = FlipperModel(services)
        capture = CaptureModel(services)
        osint = OSINTModel(services)
        vulnerabilities = VulnerabilityModel(services)
        servers = ServersModel(services)
        watch = WatchCoordinator(services, network: network, osint: osint, vulnerabilities: vulnerabilities, servers: servers)
        isLocked = settings.appLock
    }

    func start() {
        UNUserNotificationCenter.current().delegate = presenter
        services.operations.onChange = { [weak self] o in
            guard let self else { return }
            if o.status.isFinal { services.attempt { try services.repository.log(o) } }
            watch.operationChanged(o)
        }
        services.onDataChange = { [weak self] in self?.scheduleRefresh() }
        services.onAlert = { [weak self] in self?.watch.alertRaised($0) }
        watch.start()
        wifi.onConnect = { [weak self] s in self?.network.connected(s) }
        wifi.start()
        services.attempt { try services.repository.purge() }
    }

    /// Regroupe les rafales de modifications en un seul recalcul.
    private func scheduleRefresh() {
        guard pendingRefresh == nil else { return }
        pendingRefresh = Task {
            try? await Task.sleep(for: .milliseconds(300))
            pendingRefresh = nil
            refreshPosture()
        }
    }

    func refreshPosture() {
        do {
            posture = Posture(try facts())
            watch.publish(posture)
        } catch { services.message = error.localizedDescription }
    }

    private func facts() throws -> PostureFacts {
        let r = services.repository
        var f = PostureFacts()
        f.appLockEnabled = try r.settings().appLock
        f.wifiEncrypted = wifi.isEncrypted
        if let last = try r.fetch(nil as Predicate<ScanSessionRecord>?, sort: [SortDescriptor(\.finishedAt, order: .reverse)], limit: 1).first {
            f.lastScan = last.finishedAt
            f.unacknowledgedDevices = try r.count(#Predicate<DeviceRecord> { !$0.isAcknowledged && $0.respondedLastScan })
            let responding = try r.fetch(#Predicate<DeviceRecord> { $0.respondedLastScan })
            f.cleartextServices = responding.compactMap(\.decodedObservation).reduce(0) { n, h in n + h.openPorts.count { CleartextPorts.all.contains($0.port) } }
        }
        let software = try r.fetch(nil as Predicate<SoftwareRecord>?)
        f.softwareDeclared = software.count
        // La vérification n'est à jour que si chaque logiciel l'est.
        f.lastVulnerabilityCheck = software.contains { $0.lastCheckedAt == nil } ? nil : software.compactMap(\.lastCheckedAt).min()
        let matches = try r.fetch(#Predicate<VulnerabilityEntry> { $0.verdict != nil && !$0.isDismissed })
        f.exploitedMatches = matches.count(where: \.isExploited)
        f.criticalMatches = matches.count { !$0.isExploited && ($0.score ?? 0) >= 9 }
        let servers = try r.fetch(nil as Predicate<ServerRecord>?)
        f.serversTotal = servers.count
        f.serversChecked = servers.count { $0.lastCheckedAt != nil }
        f.serversWithIssues = servers.count { $0.lastIssue != nil }
        if try !r.fetch(nil as Predicate<PentestProjectRecord>?, limit: 1).isEmpty {
            f.openCriticalFindings = try r.count(#Predicate<PentestFindingRecord> { $0.status == "open" && ($0.severity == "high" || $0.severity == "critical") })
        }
        return f
    }

    // MARK: Cycle de vie

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            if (try? services.repository.settings().appLock) == true { isLocked = true }
            bluetooth.stop()
            Self.scheduleBackgroundRefresh()
        case .active: refreshPosture()
        default: break
        }
    }

    func unlock() async {
        do {
            try await services.gate.authenticate(reason: "Déverrouiller CYBER WATCH")
            isLocked = false
        } catch { services.message = error.localizedDescription }
    }

    static func scheduleBackgroundRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        // Échoue sur simulateur et si l'utilisateur a désactivé l'actualisation : sans conséquence, c'est un complément.
        try? BGTaskScheduler.shared.submit(r)
    }

    /// iOS décide du moment réel. Les analyses réseau et Bluetooth n'y sont jamais lancées.
    func backgroundRefresh() async {
        Self.scheduleBackgroundRefresh()
        await vulnerabilities.refreshDeclared()
        if !Task.isCancelled { await servers.checkAll() }
        refreshPosture()
    }
}
