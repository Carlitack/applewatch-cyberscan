import CyberCore
import Foundation

public enum DNSRecordType: Int, Codable, Sendable, CaseIterable, Identifiable {
    case a = 1, ns = 2, cname = 5, soa = 6, ptr = 12, mx = 15, txt = 16, aaaa = 28
    public var id: Int { rawValue }
    public var name: String {
        switch self {
        case .a: "A"; case .ns: "NS"; case .cname: "CNAME"; case .soa: "SOA"
        case .ptr: "PTR"; case .mx: "MX"; case .txt: "TXT"; case .aaaa: "AAAA"
        }
    }
    public static let domainTypes: [DNSRecordType] = [.a, .aaaa, .mx, .ns, .txt, .cname, .soa]
}

public struct DNSRecord: Codable, Sendable, Hashable {
    public let type: DNSRecordType
    public let name: String
    public let value: String
    public let ttl: Int
}

public struct DNSAnswer: Sendable, Equatable {
    public let records: [DNSRecord]
    /// Réponse validée par DNSSEC selon le résolveur interrogé.
    public let authenticated: Bool
    public let exists: Bool
}

/// DNS sur HTTPS (format JSON). Les noms recherchés sont donc transmis au résolveur choisi.
public struct DNSClient: Sendable {
    public enum Provider: String, Codable, Sendable, CaseIterable, Identifiable {
        case cloudflare, google
        public var id: String { rawValue }
        public var title: String { self == .cloudflare ? "Cloudflare" : "Google" }
        var endpoint: String { self == .cloudflare ? "https://cloudflare-dns.com/dns-query" : "https://dns.google/resolve" }
    }
    let http: any HTTPClient
    let provider: Provider
    public init(http: any HTTPClient, provider: Provider = .cloudflare) { self.http = http; self.provider = provider }

    public func query(_ name: String, _ type: DNSRecordType) async throws -> DNSAnswer {
        guard let name = Hostname.normalize(name) else { throw CyberError.invalidInput("Nom DNS invalide : « \(name) »") }
        var c = URLComponents(string: provider.endpoint)!
        c.queryItems = [.init(name: "name", value: name), .init(name: "type", value: type.name)]
        let data = try await http.get(HTTPRequest(c.url!, headers: ["Accept": "application/dns-json"], maxBytes: 512_000))
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> DNSAnswer {
        struct Body: Decodable {
            struct Answer: Decodable { let name: String; let type: Int; let TTL: Int?; let data: String }
            let Status: Int
            let AD: Bool?
            let Answer: [Answer]?
        }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw CyberError.malformedResponse("résolveur DNS") }
        // 0 = NOERROR, 3 = NXDOMAIN ; tout autre code est un échec de résolution.
        guard body.Status == 0 || body.Status == 3 else { throw CyberError.unavailable("Échec de résolution DNS (code \(body.Status)).") }
        let records = (body.Answer ?? []).compactMap { a in
            DNSRecordType(rawValue: a.type).map { type in
                DNSRecord(type: type, name: trimDot(a.name), value: type == .txt ? unquote(a.data) : trimDot(a.data), ttl: a.TTL ?? 0)
            }
        }
        return DNSAnswer(records: records, authenticated: body.AD ?? false, exists: body.Status == 0)
    }

    private static func trimDot(_ s: String) -> String { s.hasSuffix(".") && s.count > 1 ? String(s.dropLast()) : s }

    /// Un TXT peut être découpé en segments : "abc" "def" → abcdef.
    static func unquote(_ s: String) -> String {
        guard s.hasPrefix("\"") else { return s }
        var out = "", inside = false, escaped = false
        for ch in s {
            if escaped { out.append(ch); escaped = false }
            else if ch == "\\" && inside { escaped = true }
            else if ch == "\"" { inside.toggle() }
            else if inside { out.append(ch) }
        }
        return out
    }
}
