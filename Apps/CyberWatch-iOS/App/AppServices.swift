import CryptoSecurity
import CyberCore
import Database
import Foundation
import SecurityEngine
import SwiftData
import UserNotifications

/// Dépendances partagées par les modèles de chaque module (injection par initialiseur).
@Observable
final class AppServices {
    let repository: Repository
    let operations = OperationCenter()
    let http: any HTTPClient
    let secrets: any SecretStore
    let vault: EvidenceVault
    let gate = BiometricGate()
    /// Message à présenter à l'utilisateur.
    var message: String?
    @ObservationIgnored var onAlert: ((SecurityAlertRecord) -> Void)?
    @ObservationIgnored var onDataChange: (() -> Void)?

    init(repository: Repository, http: any HTTPClient, secrets: any SecretStore) {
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
