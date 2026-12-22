import CyberCore
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Chiffre les preuves de pentest (AES-256-GCM) avec une clé conservée dans le trousseau.
public struct EvidenceVault: Sendable {
    let store: any SecretStore
    let directory: URL
    public init(store: any SecretStore, directory: URL) { self.store = store; self.directory = directory }

    public struct Receipt: Sendable, Equatable {
        public let fileName: String
        /// Empreinte du contenu en clair, pour en démontrer l'intégrité.
        public let sha256: String
        public let size: Int
    }

    public func seal(_ data: Data, id: UUID = UUID()) throws -> Receipt {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = id.uuidString + ".sealed"
        // L'identifiant est authentifié : deux fichiers ne peuvent pas être intervertis.
        let box = try AES.GCM.seal(data, using: try key(create: true), authenticating: Data(name.utf8))
        guard let combined = box.combined else { throw CyberError.unavailable("Chiffrement impossible.") }
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try combined.write(to: directory.appendingPathComponent(name), options: options)
        return Receipt(fileName: name, sha256: Self.digest(data), size: data.count)
    }

    public func open(_ fileName: String, expecting sha256: String) throws -> Data {
        guard fileName == URL(fileURLWithPath: fileName).lastPathComponent else { throw CyberError.invalidInput("Nom de preuve invalide.") }
        let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: directory.appendingPathComponent(fileName)))
        let data = try AES.GCM.open(sealed, using: try key(create: false), authenticating: Data(fileName.utf8))
        guard Self.digest(data) == sha256 else { throw CyberError.unavailable("Intégrité de la preuve compromise.") }
        return data
    }

    public func delete(_ fileName: String) throws {
        let url = directory.appendingPathComponent(URL(fileURLWithPath: fileName).lastPathComponent)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Ne recrée jamais la clé à la lecture : une clé absente doit être signalée, pas masquée.
    private func key(create: Bool) throws -> SymmetricKey {
        if let raw = try store.load(SecretKey.evidenceKey) { return SymmetricKey(data: raw) }
        guard create else { throw CyberError.unavailable("Clé de déchiffrement des preuves absente du trousseau.") }
        let k = SymmetricKey(size: .bits256)
        try store.save(k.withUnsafeBytes { Data($0) }, for: SecretKey.evidenceKey)
        return k
    }
    static func digest(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}

/// Journal chaîné : modifier ou retirer une entrée intermédiaire invalide toutes les suivantes.
/// Ne protège pas d'une réécriture complète par quelqu'un disposant déjà de l'appareil déverrouillé.
public enum AuditChain {
    public struct Entry: Sendable, Equatable {
        public let content: String
        public let hash: String
        public init(content: String, hash: String) { self.content = content; self.hash = hash }
    }
    public static let genesis = String(repeating: "0", count: 64)
    public static func hash(previous: String, content: String) -> String { EvidenceVault.digest(Data((previous + "\n" + content).utf8)) }

    /// Indice de la première entrée incohérente, ou nil si le journal est intact.
    /// `anchor` : empreinte précédant la première entrée conservée (après purge).
    public static func firstBrokenIndex(_ entries: [Entry], anchor: String = genesis) -> Int? {
        var previous = anchor
        for (i, e) in entries.enumerated() {
            guard hash(previous: previous, content: e.content) == e.hash else { return i }
            previous = e.hash
        }
        return nil
    }
}
