import CyberCore
import Foundation

public struct DomainRegistration: Codable, Sendable, Equatable {
    public var name: String
    public var registrar: String?
    public var registeredAt: Date?
    public var expiresAt: Date?
    public var updatedAt: Date?
    public var status: [String]
    public var nameservers: [String]
    public var dnssecSigned: Bool?
}

public struct IPRegistration: Codable, Sendable, Equatable {
    public var address: String
    public var networkName: String?
    public var range: String?
    public var country: String?
    public var organization: String?
}

/// RDAP (RFC 9083) via le service d'amorçage rdap.org, qui redirige vers le registre compétent.
/// Les contacts personnels éventuellement renvoyés ne sont volontairement ni lus ni conservés.
public struct RDAPClient: Sendable {
    let http: any HTTPClient
    public init(http: any HTTPClient) { self.http = http }

    public func domain(_ name: String) async throws -> DomainRegistration {
        try Self.parseDomain(try await fetch("domain/\(name)"))
    }
    public func ip(_ address: String) async throws -> IPRegistration {
        try Self.parseIP(try await fetch("ip/\(address)"), address: address)
    }

    private func fetch(_ path: String) async throws -> Data {
        guard let url = URL(string: "https://rdap.org/" + path) else { throw CyberError.invalidInput(path) }
        return try await http.get(HTTPRequest(url, headers: ["Accept": "application/rdap+json"], maxBytes: 1_000_000))
    }

    static func parseDomain(_ data: Data) throws -> DomainRegistration {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let name = j["ldhName"] as? String else {
            throw CyberError.malformedResponse("RDAP")
        }
        let events = (j["events"] as? [[String: Any]] ?? []).reduce(into: [String: Date]()) { out, e in
            if let a = e["eventAction"] as? String, let d = (e["eventDate"] as? String).flatMap(date) { out[a] = d }
        }
        return DomainRegistration(
            name: name.lowercased(), registrar: organization(in: j, role: "registrar"),
            registeredAt: events["registration"], expiresAt: events["expiration"], updatedAt: events["last changed"],
            status: j["status"] as? [String] ?? [],
            nameservers: (j["nameservers"] as? [[String: Any]] ?? []).compactMap { ($0["ldhName"] as? String)?.lowercased() }.sorted(),
            dnssecSigned: (j["secureDNS"] as? [String: Any])?["delegationSigned"] as? Bool)
    }

    static func parseIP(_ data: Data, address: String) throws -> IPRegistration {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], j["objectClassName"] as? String == "ip network" else {
            throw CyberError.malformedResponse("RDAP")
        }
        let range = (j["startAddress"] as? String).flatMap { s in (j["endAddress"] as? String).map { "\(s) – \($0)" } }
        return IPRegistration(address: address, networkName: j["name"] as? String, range: range,
                              country: j["country"] as? String, organization: organization(in: j, role: "registrant"))
    }

    /// Nom d'une entité de rôle donné. Une fiche marquée « individual » est ignorée.
    private static func organization(in j: [String: Any], role: String) -> String? {
        for e in j["entities"] as? [[String: Any]] ?? [] where (e["roles"] as? [String])?.contains(role) == true {
            guard let card = (e["vcardArray"] as? [Any])?.last as? [[Any]] else { continue }
            func value(_ key: String) -> String? {
                card.first { $0.first as? String == key }.flatMap { $0.last as? String }.flatMap { $0.isEmpty ? nil : $0 }
            }
            if value("kind") == "individual" { continue }
            if let n = value("org") ?? value("fn") { return n }
        }
        return nil
    }

    static func date(_ s: String) -> Date? {
        (try? Date(s, strategy: .iso8601)) ?? (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}
