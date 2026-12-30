import Database
import Foundation
import Security

/// Ce que les outils retirés (réseau, serveurs, pentest, labo, Flipper Zero) ont laissé sur l'iPhone jusqu'à la version 2137.
/// Rien n'est effacé sans que l'utilisateur le demande.
enum PreviousData {
    private static let folder = URL.applicationSupportDirectory
    private static var files: [URL] {
        let base = CyberDatabase.previousName
        return ["\(base).store", "\(base).store-wal", "\(base).store-shm", ".\(base)_SUPPORT", "Evidence", "Audits", "Lab"].map { folder.appending(path: $0) }
    }
    private static let keychainServices = ["com.carlitack.cyberwatch", "com.carlitack.cyberwatch.lab"]
    private static let defaultsKeys = ["network.bindings", "watch.ledger", "flipper.lastStatus"]

    static var isPresent: Bool { files.contains { FileManager.default.fileExists(atPath: $0.path) } }

    /// Efface la base d'origine, les preuves, les audits et les clés du trousseau. Plans, carte, trajets et réglages ont d'autres fichiers.
    static func erase() throws {
        for s in keychainServices { SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: s, kSecUseDataProtectionKeychain: true] as CFDictionary) }
        for k in defaultsKeys { UserDefaults.standard.removeObject(forKey: k) }
        for f in files where FileManager.default.fileExists(atPath: f.path) { try FileManager.default.removeItem(at: f) }
    }
}
