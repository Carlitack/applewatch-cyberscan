import CyberCore
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public struct CertificateInfo: Codable, Sendable, Equatable {
    public var subject: String
    public var issuer: String
    public var serial: String
    public var notBefore: Date
    public var notAfter: Date
    public var alternativeNames: [String]
    public var sha256: String

    public func daysRemaining(from date: Date = Date()) -> Int { Int((notAfter.timeIntervalSince(date) / 86400).rounded(.down)) }

    /// Lit les champs descriptifs d'un certificat X.509 (DER). N'effectue AUCUNE validation :
    /// la confiance est évaluée séparément par Security.framework.
    public init(der: Data) throws {
        let bad = CyberError.malformedResponse("certificat X.509")
        var root = DERReader(Array(der))
        guard var cert = root.sequence(), var tbs = cert.sequence() else { throw bad }
        if tbs.peekTag == 0xA0 { _ = tbs.next() }
        guard let serialNode = tbs.next(), tbs.next() != nil, let issuerNode = tbs.next(), var validity = tbs.sequence(),
              let subjectNode = tbs.next(), let from = validity.next().flatMap(Self.time), let to = validity.next().flatMap(Self.time)
        else { throw bad }
        serial = serialNode.body.map { String(format: "%02X", $0) }.joined(separator: ":")
        issuer = Self.name(issuerNode.body)
        subject = Self.name(subjectNode.body)
        notBefore = from
        notAfter = to
        alternativeNames = []
        while let node = tbs.next() {
            if node.tag == 0xA3 { alternativeNames = Self.alternativeNames(node.body) }
        }
        sha256 = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    private static func name(_ body: ArraySlice<UInt8>) -> String {
        var parts: [String: String] = [:]
        var rdns = DERReader(body)
        while var set = rdns.next().map({ DERReader($0.body) }) {
            while var attribute = set.sequence() {
                guard let oid = attribute.next(), let value = attribute.next() else { continue }
                let key: [UInt8: String] = [3: "CN", 10: "O", 6: "C"]
                if oid.body.starts(with: [0x55, 0x04]), let last = oid.body.last, let k = key[last] {
                    parts[k] = String(decoding: value.body, as: UTF8.self)
                }
            }
        }
        return ["CN", "O", "C"].compactMap { k in parts[k].map { "\(k)=\($0)" } }.joined(separator: ", ")
    }

    private static func alternativeNames(_ body: ArraySlice<UInt8>) -> [String] {
        var outer = DERReader(body)
        guard var list = outer.sequence() else { return [] }
        while var ext = list.sequence() {
            guard let oid = ext.next(), Array(oid.body) == [0x55, 0x1D, 0x11] else { continue }
            var value = ext.next()
            if value?.tag == 0x01 { value = ext.next() } // indicateur « critical »
            guard let octets = value, octets.tag == 0x04 else { return [] }
            var inner = DERReader(octets.body)
            guard var names = inner.sequence() else { return [] }
            var out: [String] = []
            while let n = names.next() {
                if n.tag == 0x82 { out.append(String(decoding: n.body, as: UTF8.self)) }
                if n.tag == 0x87, n.body.count == 4 { out.append(n.body.map(String.init).joined(separator: ".")) }
            }
            return out
        }
        return []
    }

    private static func time(_ node: DERReader.Node) -> Date? {
        var s = String(decoding: node.body, as: UTF8.self)
        if node.tag == 0x17 { // UTCTime : pivot 1950 (RFC 5280)
            guard let yy = Int(s.prefix(2)) else { return nil }
            s = (yy >= 50 ? "19" : "20") + s
        }
        guard s.count == 15, s.hasSuffix("Z") else { return nil }
        let digits = Array(s.dropLast()).map(String.init)
        func n(_ r: Range<Int>) -> Int? { Int(digits[r].joined()) }
        var c = DateComponents()
        c.year = n(0..<4); c.month = n(4..<6); c.day = n(6..<8); c.hour = n(8..<10); c.minute = n(10..<12); c.second = n(12..<14)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: c)
    }
}

/// Lecteur DER minimal ; toute longueur incohérente met fin à la lecture.
struct DERReader {
    struct Node { let tag: UInt8; let body: ArraySlice<UInt8> }
    private var rest: ArraySlice<UInt8>
    init(_ bytes: [UInt8]) { rest = bytes[...] }
    init(_ slice: ArraySlice<UInt8>) { rest = slice }
    var peekTag: UInt8? { rest.first }

    mutating func next() -> Node? {
        var r = rest
        guard let tag = r.popFirst(), let first = r.popFirst() else { return nil }
        var length = Int(first)
        if first & 0x80 != 0 {
            let n = Int(first & 0x7F)
            guard (1...4).contains(n), r.count >= n else { return nil }
            length = r.prefix(n).reduce(0) { $0 << 8 | Int($1) }
            r = r.dropFirst(n)
        }
        guard length <= r.count else { return nil }
        let body = r.prefix(length)
        rest = r.dropFirst(length)
        return Node(tag: tag, body: body)
    }
    mutating func sequence() -> DERReader? {
        guard let n = next(), n.tag == 0x30 || n.tag == 0x31 else { return nil }
        return DERReader(n.body)
    }
}

public struct TLSInspection: Codable, Sendable, Equatable {
    public var chain: [CertificateInfo]
    public var trusted: Bool
    public var trustError: String?
    public var protocolVersion: String?
    public init(chain: [CertificateInfo], trusted: Bool, trustError: String?, protocolVersion: String?) {
        self.chain = chain; self.trusted = trusted; self.trustError = trustError; self.protocolVersion = protocolVersion
    }
}

public protocol TLSInspecting: Sendable {
    func inspect(host: String) async throws -> TLSInspection
}
