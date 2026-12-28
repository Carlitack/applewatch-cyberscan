import Foundation

/// The server that a person chose, and the authority that signs its certificate.
public struct Server: Codable, Sendable, Hashable, Identifiable {
    /// Scheme, host and port. Always https, except on this very machine.
    public let url: URL
    /// SHA-256 of the certificate of the authority, in hexadecimal. Nil for a
    /// server whose certificate the system already trusts.
    public let authority: String?
    public var id: String { url.absoluteString + (authority ?? "") }

    public enum Refusal: LocalizedError, Hashable {
        case notALink, notEncrypted, badFingerprint

        public var errorDescription: String? {
            switch self {
            case .notALink: "Ce n’est pas une adresse de serveur de labo CYBER WATCH."
            case .notEncrypted: "L’adresse doit commencer par https://. Sans chiffrement, votre mot de passe passerait en clair."
            case .badFingerprint: "L’empreinte doit avoir 64 caractères, de 0 à 9 et de A à F."
            }
        }
    }

    public init(address: String, authority: String?) throws {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.path.isEmpty || parts.path == "/" else { throw Refusal.notALink }
        guard parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)) else { throw Refusal.notEncrypted }
        var clean = URLComponents()
        clean.scheme = parts.scheme
        clean.host = host
        clean.port = parts.port
        guard let url = clean.url else { throw Refusal.notALink }
        self.url = url
        if let authority {
            // People copy it from a screen, in groups.
            let digits = authority.lowercased().filter { !$0.isWhitespace && $0 != ":" }
            guard digits.utf8.count == 64, digits.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw Refusal.badFingerprint }
            self.authority = digits
        } else {
            self.authority = nil
        }
    }

    /// Reads what the dashboard shows as a QR code:
    /// `cyberwatchx://pair?server=…&authority=…`. It holds no secret.
    public init(pairing link: String) throws {
        guard let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), parts.scheme == "cyberwatchx", parts.host == "pair" else {
            throw Refusal.notALink
        }
        func only(_ name: String) throws -> String {
            let found = (parts.queryItems ?? []).filter { $0.name == name }
            guard found.count == 1, let value = found[0].value, !value.isEmpty else { throw Refusal.notALink }
            return value
        }
        try self.init(address: only("server"), authority: only("authority"))
    }

    /// Whether the address only answers through Tailscale: 100.64.0.0/10,
    /// fd7a:115c:a1e0::/48 or a name in ts.net.
    public var isOnTailnet: Bool {
        guard let host = url.host()?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        if host.hasSuffix(".ts.net") || host.hasPrefix("fd7a:115c:a1e0:") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, !parts.contains(nil), parts[0] == 100, let second = parts[1] else { return false }
        return (64...127).contains(second)
    }

    /// The fingerprint in groups, to compare it with what a screen shows.
    public var readableAuthority: String? {
        authority.map { a in
            stride(from: 0, to: a.count, by: 4).map { String(a.uppercased().dropFirst($0).prefix(4)) }.joined(separator: " ")
        }
    }
}
