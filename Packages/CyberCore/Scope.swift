import Foundation

/// Entrée de la liste blanche : ce que l'utilisateur déclare posséder ou être autorisé à tester.
public struct AuthorizedScope: Identifiable, Hashable, Codable, Sendable {
    public enum Target: Hashable, Codable, Sendable {
        case network(IPv4Network)
        /// Nom exact, ou « *.exemple.fr » pour les sous-domaines.
        case host(String)

        public init(parsing text: String) throws {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let n = IPv4Network(t) {
                // « 0.0.0.0/0 » autoriserait Internet entier : personne ne peut en répondre.
                guard n.prefix >= (n.base.isPrivate ? 8 : 16) else { throw CyberError.invalidInput("Plage trop large : « \(text) ». Déclarez seulement les réseaux dont vous êtes responsable.") }
                self = .network(n); return
            }
            let name = t.hasPrefix("*.") ? String(t.dropFirst(2)) : t
            // Un joker sur un TLD entier (« *.fr ») n'est pas une autorisation crédible.
            guard let clean = Hostname.normalize(name), !t.hasPrefix("*.") || clean.contains(".") else {
                throw CyberError.invalidInput("Cible invalide : « \(text) ». Exemples : 192.168.1.0/24, serveur.local, *.exemple.fr")
            }
            self = .host(t.hasPrefix("*.") ? "*." + clean : clean)
        }
        public var description: String {
            switch self { case .network(let n): n.description; case .host(let h): h }
        }
        /// N'a de sens que sur un réseau précis : la même adresse désigne une autre machine ailleurs.
        public var isLocal: Bool {
            switch self { case .network(let n): n.base.isPrivate; case .host(let h): Hostname.isLocal(h) }
        }
    }

    public let id: UUID
    public var label: String
    public var target: Target
    /// Base de l'autorisation (propriétaire, contrat, bon de commande…). Obligatoire.
    public var justification: String
    public var expiresAt: Date?

    public init(id: UUID = UUID(), label: String, target: Target, justification: String, expiresAt: Date? = nil) throws {
        let j = justification.trimmingCharacters(in: .whitespacesAndNewlines)
        guard j.count >= 5 else {
            throw CyberError.invalidInput("Précisez la base de l'autorisation (5 caractères minimum).")
        }
        self.id = id
        self.label = label.isEmpty ? target.description : label
        self.target = target
        self.justification = j
        self.expiresAt = expiresAt
    }

    public func isExpired(at date: Date) -> Bool { expiresAt.map { $0 <= date } ?? false }

    func covers(host: String) -> Bool {
        guard case .host(let pattern) = target else { return false }
        return pattern.hasPrefix("*.") ? host.hasSuffix(pattern.dropFirst(1)) : host == pattern
    }
    func covers(network: IPv4Network) -> Bool {
        if case .network(let n) = target { return n.contains(network) }
        return false
    }
}

/// Point de passage unique de toute opération active.
public struct ScopePolicy: Sendable {
    public let scopes: [AuthorizedScope]
    public init(scopes: [AuthorizedScope]) { self.scopes = scopes }

    @discardableResult
    public func authorize(network: IPv4Network, at date: Date = Date()) throws -> AuthorizedScope {
        try pick(scopes.filter { $0.covers(network: network) }, network.description, date)
    }

    /// `host` : adresse IPv4 ou nom. Un nom n'est jamais résolu ici : il doit être autorisé tel quel.
    @discardableResult
    public func authorize(host: String, at date: Date = Date()) throws -> AuthorizedScope {
        if let ip = IPv4(host) { return try authorize(network: IPv4Network(address: ip, prefix: 32)!, at: date) }
        guard let name = Hostname.normalize(host) else { throw CyberError.invalidInput("Nom d'hôte invalide : « \(host) »") }
        return try pick(scopes.filter { $0.covers(host: name) }, name, date)
    }

    /// Périmètres en cours de validité qui couvrent la cible.
    public func covering(_ target: AuthorizedScope.Target, at date: Date = Date()) -> [AuthorizedScope] {
        scopes.filter { s in
            guard !s.isExpired(at: date) else { return false }
            return switch target { case .network(let n): s.covers(network: n); case .host(let h): s.covers(host: h) }
        }
    }

    /// Mesure de latence : quelques connexions TCP ordinaires. Libre vers Internet ; sur un réseau local, limitée au périmètre et à la passerelle.
    public func authorizeLatency(host: String, gateway: String?, at date: Date = Date()) throws {
        guard IPv4(host) != nil || Hostname.normalize(host) != nil else { throw CyberError.invalidInput("Hôte invalide : « \(host) »") }
        guard try AuthorizedScope.Target(parsing: host).isLocal, host != gateway else { return }
        try authorize(host: host, at: date)
    }

    private func pick(_ candidates: [AuthorizedScope], _ name: String, _ date: Date) throws -> AuthorizedScope {
        guard !candidates.isEmpty else { throw CyberError.outOfScope(name) }
        guard let valid = candidates.first(where: { !$0.isExpired(at: date) }) else { throw CyberError.scopeExpired(name) }
        return valid
    }
}

public enum Hostname {
    /// Normalise un nom DNS (ASCII, minuscules, sans point final) ou renvoie nil s'il est invalide.
    public static func normalize(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasSuffix(".") { s.removeLast() }
        guard !s.isEmpty, s.utf8.count <= 253 else { return nil }
        for label in s.split(separator: ".", omittingEmptySubsequences: false) {
            guard (1...63).contains(label.utf8.count), label.first != "-", label.last != "-",
                  label.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
            else { return nil }
        }
        return s
    }

    /// Suffixes sans existence sur Internet : réservés (RFC 2606, 6761, 6762, 8375), par l'ICANN (« internal ») ou par l'usage des box.
    static let localSuffixes: Set<String> = ["local", "localhost", "localdomain", "lan", "home", "internal", "intranet", "private", "corp"]

    /// Nom résolu par le réseau local. Une étiquette seule l'est toujours.
    public static func isLocal(_ name: String) -> Bool {
        guard let s = normalize(name.hasPrefix("*.") ? String(name.dropFirst(2)) : name) else { return false }
        return !s.contains(".") || s.hasSuffix(".home.arpa") || localSuffixes.contains(String(s.split(separator: ".").last ?? ""))
    }

    /// Domaine public : au moins deux étiquettes, un TLD non numérique, et ni nom local ni nom réservé.
    public static func publicDomain(_ text: String) -> String? {
        guard let s = normalize(text), let tld = s.split(separator: ".").last, s.contains("."),
              !tld.utf8.allSatisfy({ (48...57).contains($0) }), !isLocal(s), !["test", "example", "invalid", "onion"].contains(tld) else { return nil }
        return s
    }
}
