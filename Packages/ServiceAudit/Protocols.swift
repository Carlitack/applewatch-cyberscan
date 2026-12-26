import Foundation
import OSINT

/// Lecture bornée d'octets venant du réseau.
struct ByteReader {
    let bytes: [UInt8]
    var at = 0
    init(_ d: Data) { bytes = Array(d) }
    init(_ b: [UInt8]) { bytes = b }
    var remaining: Int { bytes.count - at }
    mutating func u8() -> Int? { take(1).map { Int($0[0]) } }
    mutating func u16() -> Int? { take(2).map { Int($0[0]) << 8 | Int($0[1]) } }
    mutating func u24() -> Int? { take(3).map { Int($0[0]) << 16 | Int($0[1]) << 8 | Int($0[2]) } }
    mutating func u32() -> Int? { take(4).map { $0.reduce(0) { $0 << 8 | Int($1) } } }
    mutating func take(_ n: Int) -> [UInt8]? {
        guard n >= 0, remaining >= n else { return nil }
        defer { at += n }
        return Array(bytes[at..<(at + n)])
    }
}
private func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
private func be24(_ v: Int) -> [UInt8] { [UInt8(v >> 16 & 0xFF)] + be16(v) }
private func block16(_ b: [UInt8]) -> [UInt8] { be16(b.count) + b }

/// ClientHello écrit à la main : seul moyen de demander une version obsolète que les bibliothèques refusent désormais de proposer.
enum TLSProbe {
    static let versions: [(code: Int, name: String)] = [(0x0300, "SSL 3.0"), (0x0301, "TLS 1.0"), (0x0302, "TLS 1.1"), (0x0303, "TLS 1.2")]
    static let common = [0xC02F, 0xC030, 0xC02B, 0xC02C, 0xCCA8, 0xCCA9, 0xC013, 0xC014, 0xC009, 0xC00A, 0x009C, 0x009D, 0x002F, 0x0035, 0x0033, 0x0039, 0x000A, 0x0005]
    /// NULL, export, anonyme, RC4, DES, 3DES.
    static let weak = [0x0001, 0x0002, 0x003B, 0x0003, 0x0006, 0x0008, 0x0011, 0x0014, 0x0018, 0x001B, 0x0034, 0x003A, 0x0004, 0x0005, 0xC007, 0xC011, 0x0009, 0x0015, 0x000A, 0x0016, 0xC008, 0xC012]

    /// TLS 1.3 ne s'annonce que par extension (RFC 8446). Aucune clé n'est proposée : le serveur répond par une demande
    /// de nouvel essai qui prouve la version, et rien n'est négocié.
    static func hello13(host: String) -> Data {
        var ext: [UInt8] = []
        if !host.isEmpty, host.contains(where: \.isLetter), !host.contains(":") {
            ext += [0, 0] + block16(block16([0] + block16(Array(host.utf8))))
        }
        ext += [0, 10] + block16(block16([0, 0x1D, 0, 0x17, 0, 0x18]))
        ext += [0, 13] + block16(block16([4, 3, 5, 3, 6, 3, 8, 7, 8, 4, 8, 5, 8, 6, 4, 1, 5, 1, 6, 1]))
        ext += [0, 43, 0, 3, 2, 3, 4] + [0, 51, 0, 2, 0, 0]
        var body = be16(0x0303) + (0..<32).map { _ in UInt8.random(in: 0...255) } + [32] + (0..<32).map { _ in UInt8.random(in: 0...255) }
        body += block16([0x1301, 0x1302, 0x1303].flatMap(be16)) + [1, 0] + block16(ext)
        return Data([22] + be16(0x0301) + block16([1] + be24(body.count) + body))
    }

    static func hello(version: Int, ciphers: [Int], host: String) -> Data {
        var ext: [UInt8] = [0xFF, 0x01, 0, 1, 0]
        if !host.isEmpty, host.contains(where: \.isLetter), !host.contains(":") {
            ext += [0, 0] + block16(block16([0] + block16(Array(host.utf8))))
        }
        ext += [0, 10] + block16(block16([0, 0x1D, 0, 0x17, 0, 0x18])) + [0, 11, 0, 2, 1, 0]
        if version >= 0x0303 { ext += [0, 13] + block16(block16([4, 3, 5, 3, 6, 3, 8, 4, 8, 5, 8, 6, 4, 1, 5, 1, 6, 1, 2, 1, 2, 3])) }
        var body = be16(version) + (0..<32).map { _ in UInt8.random(in: 0...255) } + [0]
        body += block16(ciphers.flatMap(be16)) + [1, 0]
        if version > 0x0300 { body += block16(ext) }
        let message = [1] + be24(body.count) + body
        return Data([22] + be16(min(version, 0x0301)) + block16(message))
    }

    struct Reply {
        var version: Int?
        /// Version choisie par extension : seule preuve de TLS 1.3, dont l'en-tête annonce toujours 1.2.
        var selected: Int?
        var cipher: Int?
        var certificate: Data?
        var alert = false
        var finished = false
        /// Une réponse TLS, même un refus.
        var isTLS: Bool { alert || version != nil }
    }
    static func parse(_ data: Data) -> Reply {
        var records = ByteReader(data), handshake: [UInt8] = [], out = Reply()
        while let type = records.u8(), let v = records.u16(), let n = records.u16(), v >> 8 == 3 {
            if type == 21 { if n == 2, let level = records.u8(), [1, 2].contains(level) { out.alert = true }; break }
            guard type == 22, let b = records.take(min(n, records.remaining)) else { break }
            handshake += b
            if b.count < n { break }
        }
        var h = ByteReader(handshake)
        while let type = h.u8(), let n = h.u24(), let b = h.take(n) {
            var m = ByteReader(b)
            switch type {
            case 2:
                guard let v = m.u16(), m.take(32) != nil, let s = m.u8(), m.take(s) != nil, let c = m.u16() else { return out }
                out.version = v; out.cipher = c
                guard m.u8() != nil, let size = m.u16(), let list = m.take(size) else { break }
                var x = ByteReader(list)
                while let id = x.u16(), let length = x.u16(), let value = x.take(length) {
                    if id == 43, value.count == 2 { out.selected = Int(value[0]) << 8 | Int(value[1]) }
                }
            case 11:
                guard m.u24() != nil, let size = m.u24(), let der = m.take(size) else { return out }
                out.certificate = Data(der)
            case 14: out.finished = true
            default: break
            }
        }
        return out
    }
}

enum SSHProbe {
    static let ident = "SSH-2.0-CyberWatch_1.0\r\n"
    struct Algorithms: Equatable { var kex: [String], hostKeys: [String], ciphers: [String], macs: [String] }

    /// Lit le SSH_MSG_KEXINIT (RFC 4253) qui suit la bannière.
    static func algorithms(_ data: Data) -> Algorithms? {
        guard let end = data.firstRange(of: Data("\n".utf8)) else { return nil }
        var start = data.startIndex, stop = end.upperBound
        // Des lignes libres peuvent précéder l'identification.
        while !data[start..<stop].starts(with: Data("SSH-".utf8)) {
            guard let next = data[stop...].firstRange(of: Data("\n".utf8)) else { return nil }
            start = stop; stop = next.upperBound
        }
        var r = ByteReader(Data(data[stop...]))
        guard let length = r.u32(), length < 100_000, r.u8() != nil, r.u8() == 20, r.take(16) != nil else { return nil }
        var lists: [[String]] = []
        for _ in 0..<6 {
            guard let n = r.u32(), let b = r.take(n) else { return nil }
            lists.append(String(decoding: b, as: UTF8.self).split(separator: ",").map(String.init))
        }
        return Algorithms(kex: lists[0], hostKeys: lists[1], ciphers: Array(Set(lists[2] + lists[3])).sorted(), macs: Array(Set(lists[4] + lists[5])).sorted())
    }
    /// Terrapin (CVE-2023-48795) : chiffrements concernés proposés sans la contre-mesure « strict kex ».
    static func terrapin(_ a: Algorithms) -> Bool {
        guard !a.kex.contains("kex-strict-s-v00@openssh.com") else { return false }
        return a.ciphers.contains("chacha20-poly1305@openssh.com") || (a.ciphers.contains { $0.hasSuffix("-cbc") } && a.macs.contains { $0.contains("-etm@") })
    }
    static func weak(_ a: Algorithms) -> [String] {
        a.kex.filter { ["diffie-hellman-group1-sha1", "diffie-hellman-group14-sha1", "diffie-hellman-group-exchange-sha1"].contains($0) }
            + a.hostKeys.filter { ["ssh-dss", "ssh-rsa"].contains($0) }
            + a.ciphers.filter { $0.contains("-cbc") || $0.hasPrefix("arcfour") || $0 == "none" }
            + a.macs.filter { $0.contains("md5") || $0.contains("-96") || $0 == "none" }
    }
}

enum SMBProbe {
    private static func framed(_ b: [UInt8]) -> Data { Data([0] + be24(b.count) + b) }
    static let smb1 = framed([0xFF, 0x53, 0x4D, 0x42, 0x72, 0, 0, 0, 0, 0x18, 0x01, 0x28] + [UInt8](repeating: 0, count: 14) + [0xFF, 0xFE, 0, 0, 0, 0]
        + [0, 0x0C, 0, 2] + Array("NT LM 0.12".utf8) + [0])
    static let smb2 = framed([0xFE, 0x53, 0x4D, 0x42, 64, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0] + [UInt8](repeating: 0, count: 48)
        + [36, 0, 4, 0, 1, 0, 0, 0] + [UInt8](repeating: 0, count: 28) + [0x02, 0x02, 0x10, 0x02, 0x00, 0x03, 0x02, 0x03])
    static func isComplete(_ d: Data) -> Bool { var r = ByteReader(d); guard r.u8() == 0, let n = r.u24() else { return false }; return r.remaining >= n }

    static func acceptsSMB1(_ d: Data) -> Bool {
        let b = Array(d)
        return b.count > 38 && Array(b[4..<9]) == [0xFF, 0x53, 0x4D, 0x42, 0x72] && b[36] > 0 && !(b[37] == 0xFF && b[38] == 0xFF)
    }
    static func smb2(_ d: Data) -> (dialect: Int, signingRequired: Bool)? {
        let b = Array(d)
        guard b.count >= 74, Array(b[4..<8]) == [0xFE, 0x53, 0x4D, 0x42], b[12..<16].allSatisfy({ $0 == 0 }) else { return nil }
        return (Int(b[72]) | Int(b[73]) << 8, b[70] & 2 != 0)
    }
}

enum RDPProbe {
    /// Propose TLS sans NLA : un serveur exigeant NLA refuse.
    static let request = Data([3, 0, 0, 19, 14, 0xE0, 0, 0, 0, 0, 0, 1, 0, 8, 0, 1, 0, 0, 0])
    enum Answer { case nlaRequired, tlsWithoutNLA, legacy }
    static func parse(_ d: Data) -> Answer? {
        let b = Array(d)
        guard b.count >= 11, b[0] == 3, b[5] == 0xD0 else { return nil }
        guard b.count >= 19 else { return .legacy }
        if b[11] == 3 { return b[15] == 5 ? .nlaRequired : .legacy }
        return b[11] == 2 && b[15] & 1 == 1 ? .tlsWithoutNLA : .legacy
    }
}

enum MQTTProbe {
    static let connect = Data([0x10, 22, 0, 4] + Array("MQTT".utf8) + [4, 2, 0, 60, 0, 10] + Array("cyberwatch".utf8))
    static let disconnect = Data([0xE0, 0])
    /// 0 : accepté sans identifiants.
    static func code(_ d: Data) -> Int? { let b = Array(d); return b.count >= 4 && b[0] == 0x20 && b[1] == 2 ? Int(b[3]) : nil }
}

enum DNSProbe {
    /// « version.bind », classe CHAOS, type TXT, sur TCP.
    static let versionQuery = Data([0, 30, 0x43, 0x57, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 7] + Array("version".utf8) + [4] + Array("bind".utf8) + [0, 0, 16, 0, 3])
    static func isComplete(_ d: Data) -> Bool { var r = ByteReader(d); guard let n = r.u16() else { return false }; return r.remaining >= n }
    /// nil : ce n'est pas du DNS. Chaîne vide : version non divulguée.
    static func version(_ d: Data) -> String? {
        var r = ByteReader(d)
        guard r.u16() != nil, r.u16() == 0x4357, let flags = r.u16(), flags & 0x8000 != 0, r.u16() != nil, let answers = r.u16(), r.take(4) != nil else { return nil }
        guard answers > 0, r.take(18) != nil, skipName(&r), r.u16() == 16, r.take(6) != nil, r.u16() != nil, let n = r.u8(), let text = r.take(n) else { return "" }
        return Fingerprint.printable(Data(text), limit: 80)
    }
    private static func skipName(_ r: inout ByteReader) -> Bool {
        while let n = r.u8() {
            if n == 0 { return true }
            if n >= 0xC0 { return r.u8() != nil }
            guard r.take(n) != nil else { return false }
        }
        return false
    }
}

struct HTTPReply {
    let status: Int
    let headers: [(name: String, value: String)]
    let body: String
    func values(_ n: String) -> [String] { headers.filter { $0.name == n }.map(\.value) }
    var title: String? { Fingerprint.first(#"<title[^>]*>([^<]{1,120})"#, in: body) }

    init?(_ d: Data) {
        guard d.starts(with: Data("HTTP/".utf8)) else { return nil }
        let split = d.firstRange(of: Data("\r\n\r\n".utf8))
        let head = String(decoding: d[d.startIndex..<(split?.lowerBound ?? d.endIndex)], as: UTF8.self).components(separatedBy: "\r\n")
        let first = head[0].split(separator: " ")
        guard first.count > 1, let s = Int(first[1]) else { return nil }
        status = s
        headers = head.dropFirst().compactMap { l in
            guard let i = l.firstIndex(of: ":") else { return nil }
            return (l[..<i].lowercased(), l[l.index(after: i)...].trimmingCharacters(in: .whitespaces))
        }
        body = split.map { String(decoding: d[$0.upperBound...], as: UTF8.self) } ?? ""
    }
    static func request(_ host: String, _ port: UInt16, path: String = "/") -> Step {
        Step("GET \(path) HTTP/1.1\r\nHost: \(host)\([80, 443].contains(port) ? "" : ":\(port)")\r\nUser-Agent: CyberWatch-Audit/1.0\r\nAccept: */*\r\nConnection: close\r\n\r\n") { d in
            guard d.count < 131_072 else { return true }
            guard let end = d.firstRange(of: Data("\r\n\r\n".utf8)) else { return d.count > 16 && !d.starts(with: Data("HTTP/".utf8)) }
            guard let r = HTTPReply(d), let n = r.values("content-length").first.flatMap(Int.init) else { return false }
            return d.distance(from: end.upperBound, to: d.endIndex) >= n
        }
    }
}
