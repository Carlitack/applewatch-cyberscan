import CryptoSecurity
import CyberCore
import Database
import Foundation
import SecurityEngine
import SwiftData
import UserNotifications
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

    /// Refuse d'agir sur une adresse privée quand l'iPhone est sur un autre réseau que celui déclaré pour elle.
    func verifyPresence(on target: IPv4Network, scope: UUID? = nil) async throws {
        let covering = try repository.policy().scopes.filter {
            if case .network(let n) = $0.target { !$0.isExpired(at: Date()) && n.contains(target) && (scope == nil || $0.id == scope) } else { false }
        }
        guard !covering.isEmpty else { return }
        let here = await ConnectionMonitor.current()
        if let here, !covering.contains(where: { bindings.allows($0.id, on: here.identity) }) {
            throw CyberError.outOfScope("\(target) : l'iPhone n'est pas sur le réseau déclaré « \(covering[0].label) »\(here.ssid.map { ", mais sur « \($0) »" } ?? ""). Si c'est bien lui, déclarez-le de nouveau dans Réseau")
        }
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
