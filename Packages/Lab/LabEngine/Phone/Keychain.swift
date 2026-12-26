#if canImport(Security)
import Foundation
import Security

/// The session, and the server with its authority. They stay on this phone: they
/// are in no backup and no other device gets them. They can be read after the
/// first unlock, because the watch can ask for an emergency stop while the phone
/// is locked in a pocket.
public struct Keychain: SecretStore {
    private let service: String
    public init(service: String = "com.carlitack.cyberwatch.lab") { self.service = service }

    public struct Failure: LocalizedError {
        let status: OSStatus
        public var errorDescription: String? { "Trousseau : \(SecCopyErrorMessageString(status, nil) as String? ?? "erreur \(status)")" }
    }

    private func item(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecAttrSynchronizable: false, kSecUseDataProtectionKeychain: true]
    }

    public func read(_ name: String) throws -> String? {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(item(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return (out as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    public func write(_ value: String, for name: String) throws {
        let new: [CFString: Any] = [kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(item(name) as CFDictionary, new as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item(name).merging(new) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func delete(_ name: String) throws {
        let status = SecItemDelete(item(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
#endif
