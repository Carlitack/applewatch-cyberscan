import BackgroundTasks
import CryptoSecurity
import CyberCore
import Database
import LabScreens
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
    let map: MapModel
    let survey: SurveyModel
    let bluetooth: BluetoothModel
    let audit: AuditModel
    let appAudit: AppAuditModel
    let flipper: FlipperModel
    let capture: CaptureModel
    let osint: OSINTModel
    let vulnerabilities: VulnerabilityModel
    let servers: ServersModel
    let lab: Lab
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
        map = MapModel(services, testing: testing)
        survey = SurveyModel(services, testing: testing)
        bluetooth = BluetoothModel(services)
        audit = AuditModel(services)
        appAudit = AppAuditModel(services)
        flipper = FlipperModel(services)
        capture = CaptureModel(services)
        osint = OSINTModel(services)
        vulnerabilities = VulnerabilityModel(services)
        servers = ServersModel(services)
        lab = Lab(testing: testing)
        watch = WatchCoordinator(services, network: network, osint: osint, vulnerabilities: vulnerabilities, servers: servers, map: map, survey: survey, lab: lab)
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
        map.onPlacesChange = { [weak self] in self?.watch.republish() }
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
            posture = Posture(try services.repository.postureFacts(wifiEncrypted: wifi.isEncrypted))
            watch.publish(posture)
        } catch { services.message = error.localizedDescription }
    }

    // MARK: Cycle de vie

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            if (try? services.repository.settings().appLock) == true { isLocked = true }
            bluetooth.stop()
            lab.rest()
            Self.scheduleBackgroundRefresh()
        case .active:
            refreshPosture()
            lab.wake()
            // Réseau rejoint pendant que l'app était en arrière-plan.
            if let s = wifi.current { network.connected(s) }
        default: break
        }
    }

    /// Affiché sur l'écran de verrouillage, contrairement aux autres messages qui pourraient révéler une cible.
    private(set) var unlockError: String?

    func unlock() async {
        do {
            try await services.gate.authenticate(reason: "Déverrouiller CYBER WATCH")
            isLocked = false
            unlockError = nil
        } catch { unlockError = error.localizedDescription }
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
        if !Task.isCancelled { await servers.checkAll(inBackground: true) }
        refreshPosture()
    }
}
