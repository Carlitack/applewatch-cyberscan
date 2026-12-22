import Crypto
import CyberCore
import Foundation
import NIOSSH

/// Clé Ed25519 propre à un serveur. La valeur brute (32 octets) ne quitte jamais le trousseau.
public struct SSHKeyPair: Sendable {
    let key: Curve25519.Signing.PrivateKey
    public init() { key = Curve25519.Signing.PrivateKey() }
    public init(rawRepresentation: Data) throws { key = try Curve25519.Signing.PrivateKey(rawRepresentation: rawRepresentation) }
    public var rawRepresentation: Data { key.rawRepresentation }

    /// Ligne à ajouter à `~/.ssh/authorized_keys`.
    public func authorizedKeysLine(comment: String = "cyberwatch") -> String {
        let safe = comment.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "@._-".contains($0)) }
        return String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey) + " " + safe
    }

    /// Importe une clé privée OpenSSH Ed25519 non chiffrée (« BEGIN OPENSSH PRIVATE KEY »).
    public init(openSSHPrivateKey pem: String) throws {
        let bad = CyberError.invalidInput("Clé privée OpenSSH invalide.")
        let lines = pem.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "-----BEGIN OPENSSH PRIVATE KEY-----", lines.last == "-----END OPENSSH PRIVATE KEY-----",
              let blob = Data(base64Encoded: lines.dropFirst().dropLast().joined()) else { throw bad }
        let magic = Data("openssh-key-v1\0".utf8)
        guard blob.starts(with: magic) else { throw bad }
        var r = WireReader(Array(blob.dropFirst(magic.count)))
        guard let cipher = r.string(), r.string() != nil, r.string() != nil, r.uint32() == 1, r.string() != nil, let secret = r.string() else { throw bad }
        guard cipher == Array("none".utf8) else {
            throw CyberError.invalidInput("Clé protégée par une phrase secrète : non prise en charge. Générez plutôt une clé dédiée dans l'app.")
        }
        var s = WireReader(secret)
        guard let check1 = s.uint32(), check1 == s.uint32(), let type = s.string() else { throw bad }
        guard type == Array("ssh-ed25519".utf8) else { throw CyberError.invalidInput("Seules les clés Ed25519 sont prises en charge.") }
        guard let pub = s.string(), let priv = s.string(), priv.count == 64 else { throw bad }
        key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(priv.prefix(32)))
        guard Array(key.publicKey.rawRepresentation) == pub else { throw bad }
    }

    private struct WireReader {
        var bytes: ArraySlice<UInt8>
        init(_ b: [UInt8]) { bytes = b[...] }
        mutating func uint32() -> UInt32? {
            guard bytes.count >= 4 else { return nil }
            defer { bytes = bytes.dropFirst(4) }
            return bytes.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
        }
        mutating func string() -> [UInt8]? {
            guard let n = uint32(), bytes.count >= Int(n) else { return nil }
            defer { bytes = bytes.dropFirst(Int(n)) }
            return Array(bytes.prefix(Int(n)))
        }
    }
}

public enum HostKeyFingerprint {
    /// Format « SHA256:… » identique à `ssh-keygen -lf`.
    public static func sha256(openSSHPublicKey line: String) -> String? {
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return nil }
        return "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
}

public enum SSHError: Error, LocalizedError, Equatable, Sendable {
    /// Premier contact : l'utilisateur doit comparer l'empreinte hors bande avant de l'accepter.
    case unknownHostKey(fingerprint: String)
    /// Jamais contournable automatiquement : possible interception.
    case hostKeyChanged(expected: String, received: String)
    case authenticationFailed
    case connectionFailed(String)
    case outputTooLarge
    case timeout

    public var errorDescription: String? {
        switch self {
        case .unknownHostKey(let f): "Clé d'hôte inconnue (\(f)). Vérifiez l'empreinte avant de l'approuver."
        case .hostKeyChanged(let e, let r): "ALERTE : la clé d'hôte a changé. Attendu \(e), reçu \(r). Connexion refusée."
        case .authenticationFailed: "Authentification refusée. La clé publique est-elle dans authorized_keys ?"
        case .connectionFailed(let m): "Connexion SSH impossible : \(m)"
        case .outputTooLarge: "Sortie trop volumineuse, commande interrompue."
        case .timeout: "Le serveur n'a pas répondu à temps."
        }
    }
}
