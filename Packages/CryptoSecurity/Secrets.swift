import CyberCore
import Foundation

/// Stockage de secrets. Les modèles SwiftData ne contiennent que la clé de référence.
public protocol SecretStore: Sendable {
    func save(_ data: Data, for key: String) throws
    func load(_ key: String) throws -> Data?
    func delete(_ key: String) throws
}

public enum SecretKey {
    public static let nvdAPIKey = "nvd.apikey"
    public static let evidenceKey = "evidence.aes256"
    public static func sshKey(_ server: UUID) -> String { "ssh.ed25519.\(server.uuidString)" }
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    public init() {}
    public func save(_ data: Data, for key: String) { lock.withLock { items[key] = data } }
    public func load(_ key: String) -> Data? { lock.withLock { items[key] } }
    public func delete(_ key: String) { lock.withLock { items[key] = nil } }
}

#if canImport(Security)
import Security

/// Trousseau, non synchronisé iCloud et lié à l'appareil.
/// `AfterFirstUnlock` est nécessaire : la montre peut demander l'état d'un serveur alors que l'iPhone est verrouillé.
public struct KeychainSecretStore: SecretStore {
    let service: String
    public init(service: String = "com.carlitack.cyberwatch") { self.service = service }

    private func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key,
         kSecAttrSynchronizable: false, kSecUseDataProtectionKeychain: true]
    }
    public func save(_ data: Data, for key: String) throws {
        let attributes: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(key).merging(attributes) { $1 } as CFDictionary, nil)
        }
        try check(status)
    }
    public func load(_ key: String) throws -> Data? {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query(key).merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return out as? Data
    }
    public func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw CyberError.unavailable("Trousseau : \(SecCopyErrorMessageString(status, nil) as String? ?? "erreur \(status)")")
        }
    }
}
#endif

#if canImport(LocalAuthentication)
import LocalAuthentication

public struct BiometricGate: Sendable {
    public init() {}
    /// Face ID / Touch ID, avec repli sur le code de l'appareil.
    public func authenticate(reason: String) async throws {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw CyberError.permissionDenied("Définissez un code sur l'iPhone pour utiliser le verrouillage.")
        }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else {
            throw CyberError.permissionDenied("Authentification refusée.")
        }
    }
}
#endif
