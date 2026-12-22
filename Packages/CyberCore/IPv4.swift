import Foundation

public struct IPv4: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let value: UInt32
    public init(value: UInt32) { self.value = value }

    /// Analyse stricte : quatre octets décimaux, sans zéro initial (évite les ambiguïtés octales).
    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var v: UInt32 = 0
        for p in parts {
            guard (1...3).contains(p.count), p.utf8.allSatisfy({ (48...57).contains($0) }),
                  p == "0" || p.first != "0", let o = UInt8(p) else { return nil }
            v = v << 8 | UInt32(o)
        }
        value = v
    }

    public var description: String {
        "\(value >> 24).\(value >> 16 & 255).\(value >> 8 & 255).\(value & 255)"
    }
    public static func < (a: IPv4, b: IPv4) -> Bool { a.value < b.value }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let ip = IPv4(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "IPv4 invalide")
        }
        self = ip
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    /// RFC 1918 + lien local.
    public var isPrivate: Bool {
        value >> 24 == 10 || value >> 20 == 0xAC1 || value >> 16 == 0xC0A8 || value >> 16 == 0xA9FE
    }
}

public struct IPv4Network: Hashable, Sendable, Codable, CustomStringConvertible {
    public let base: IPv4
    public let prefix: Int

    public init?(address: IPv4, prefix: Int) {
        guard (0...32).contains(prefix) else { return nil }
        self.prefix = prefix
        self.base = IPv4(value: address.value & Self.mask(prefix))
    }

    /// Accepte « 192.168.1.0/24 » ou une adresse seule (« /32 »).
    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false)
        guard let first = parts.first, let ip = IPv4(String(first)), parts.count <= 2 else { return nil }
        guard let p = parts.count == 2 ? Int(parts[1]) : 32 else { return nil }
        self.init(address: ip, prefix: p)
    }

    public init?(address: IPv4, netmask: IPv4) {
        let ones = netmask.value.nonzeroBitCount
        guard Self.mask(ones) == netmask.value else { return nil }
        self.init(address: address, prefix: ones)
    }

    static func mask(_ prefix: Int) -> UInt32 { prefix == 0 ? 0 : UInt32.max << UInt32(32 - prefix) }

    public var description: String { "\(base)/\(prefix)" }
    public var addressCount: Int { 1 << (32 - prefix) }
    public func contains(_ ip: IPv4) -> Bool { ip.value & Self.mask(prefix) == base.value }
    public func contains(_ n: IPv4Network) -> Bool { n.prefix >= prefix && contains(n.base) }

    /// Adresses d'hôtes, sans adresse réseau ni broadcast (sauf /31 et /32).
    public var hosts: [IPv4] {
        let last = base.value | ~Self.mask(prefix)
        if prefix >= 31 { return (base.value...last).map(IPv4.init(value:)) }
        return ((base.value + 1)...(last - 1)).map(IPv4.init(value:))
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        guard let n = IPv4Network(try c.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "CIDR invalide")
        }
        self = n
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}
