import CryptoSecurity
import CyberCore
import Database
import Foundation
import SecurityEngine
import SwiftData
import UserNotifications
import VulnerabilityMonitor
import WiFiAnalyzer

/// Dépendances partagées par les modèles de chaque module (injection par initialiseur).
@Observable
final class AppServices {
    let repository: Repository
    let operations = OperationCenter()
    let http: any HTTPClient
    let secrets: any SecretStore
    let vault: EvidenceVault
    let gate = BiometricGate()
    /// Unique : le quota de NVD se compte sur l'ensemble des écrans qui l'interrogent.
    let vulnerabilitySource: VulnerabilityService
    /// Réseaux déclarés pour chaque périmètre, propres à cet iPhone.
    var bindings: NetworkBindings {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(bindings), forKey: "network.bindings") }
    }
    /// Message à présenter à l'utilisateur.
    var message: String?
    @ObservationIgnored var onAlert: ((SecurityAlertRecord) -> Void)?
    @ObservationIgnored var onDataChange: (() -> Void)?

    init(repository: Repository, http: any HTTPClient, secrets: any SecretStore) {
        bindings = UserDefaults.standard.data(forKey: "network.bindings").flatMap { try? JSONDecoder().decode(NetworkBindings.self, from: $0) } ?? NetworkBindings()
        self.repository = repository; self.http = http; self.secrets = secrets
        vulnerabilitySource = VulnerabilityService(http: http) { (try? secrets.load(SecretKey.nvdAPIKey)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) } }
        vault = EvidenceVault(store: secrets, directory: URL.applicationSupportDirectory.appending(path: "Evidence"))
    }

    /// Exécute une écriture et présente l'erreur éventuelle au lieu de l'ignorer.
    @discardableResult
    func attempt<T>(_ body: () throws -> T) -> T? {
        do {
            let v = try body()
            onDataChange?()
            return v
        } catch { message = error.localizedDescription; return nil }
    }

    /// Présente la raison d'un échec. Une annulation, voulue par l'utilisateur, n'est pas signalée.
    @discardableResult
    func report(_ o: CyberOperation) -> CyberOperation {
        if o.status == .failed { message = o.result }
        return o
    }

    /// L'iPhone est-il là où cette cible a été déclarée ? nil si la question ne se pose pas : cible publique ou hors périmètre.
    func presence(for target: AuthorizedScope.Target, scope: UUID? = nil) async throws -> NetworkPresence? {
        guard target.isLocal else { return nil }
        let covering = try repository.policy().covering(target).map(\.id).filter { scope == nil || $0 == scope }
        guard !covering.isEmpty, let here = await ConnectionMonitor.current() else { return nil }
        let network: IPv4Network? = if case .network(let n) = target { n } else { nil }
        return bindings.presence(of: network, scopes: covering, on: here)
    }

    /// Qui demande : devant l'iPhone, l'utilisateur voit où il est ; depuis la montre, seul un réseau reconnu est accepté.
    enum Origin { case phone, watch }

    /// Refuse d'analyser une adresse privée ailleurs que sur le réseau déclaré pour elle.
    func verifyPresence(on target: IPv4Network, scope: UUID? = nil, origin: Origin = .phone) async throws {
        guard let p = try await presence(for: .network(target), scope: scope) else { return }
        switch p {
        case .confirmed: return
        case .unverifiable where origin == .phone: return
        case .unverifiable: throw CyberError.unavailable("Ce réseau n'est pas identifiable (ni nom de Wi-Fi, ni IPv6). Lancez l'analyse depuis l'iPhone.")
        case .undeclared: throw CyberError.unavailable("Confirmez d'abord que ce réseau est bien celui que vous avez déclaré : sur l'iPhone, Réseau › Lancer l'analyse.")
        case .elsewhere, .offline: throw absent(p)
        }
    }
    func absent(_ p: NetworkPresence) -> CyberError {
        .unavailable(p == .offline ? "Adresse locale : connectez l'iPhone au réseau déclaré pour elle." : "L'iPhone n'est pas sur le réseau déclaré pour cette adresse. Si c'est bien lui, déclarez-le de nouveau dans Réseau.")
    }

    func raise(_ event: SecurityEvent) {
        guard let created = attempt({ try repository.raise(event) }), let alert = created else { return }
        onAlert?(alert)
        Notifier.post(alert, settings: try? repository.settings())
    }
}

enum Notifier {
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func post(_ a: SecurityAlertRecord, settings: SettingsRecord?) {
        guard let s = settings, s.notificationsEnabled, !s.mutedModules.contains(a.module),
              a.level >= Severity(rawValue: s.minimumNotificationSeverity) ?? .medium else { return }
        let content = UNMutableNotificationContent()
        content.title = a.title
        content.body = a.detail
        content.threadIdentifier = a.module
        content.sound = a.level >= .high ? .default : nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: a.uuid.uuidString, content: content, trigger: nil))
    }
}

/// Affiche aussi les notifications lorsque l'app est au premier plan.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }
}
