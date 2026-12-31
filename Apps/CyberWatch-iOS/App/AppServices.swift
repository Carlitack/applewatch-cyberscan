import CyberCore
import Database
import Foundation

/// Dépendances partagées par les modèles de chaque écran (injection par initialiseur).
@Observable
final class AppServices {
    let repository: Repository
    let http: any HTTPClient
    let gate = BiometricGate()
    /// Message à présenter à l'utilisateur.
    var message: String?

    init(repository: Repository, http: any HTTPClient) { self.repository = repository; self.http = http }

    /// Exécute une écriture et présente l'erreur éventuelle au lieu de l'ignorer.
    @discardableResult
    func attempt<T>(_ body: () throws -> T) -> T? {
        do { return try body() } catch { message = error.localizedDescription; return nil }
    }
}
