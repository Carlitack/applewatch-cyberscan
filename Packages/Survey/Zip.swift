import Foundation

/// Archive ZIP sans compression : elle s'ouvre sur tous les ordinateurs, et les gros fichiers passent sans tenir en mémoire.
public enum Zip {
    public enum Problem: LocalizedError, Equatable {
        case tooBig, unreadable, damaged(String)
        public var errorDescription: String? {
            switch self {
            case .tooBig: "L'archive dépasserait 4 Go. Supprimez ou exportez à part les scans les plus lourds."
            case .unreadable: "Ce fichier n'est pas une archive de CYBER WATCH."
            case .damaged(let n): "L'archive est abîmée : \(n)."
            }
        }
    }

    // MARK: Écrire

    public static func write(_ files: [(name: String, data: () throws -> Data)], to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        var index = Data(), offset = 0
        for f in files {
            let body = try f.data(), name = Data(f.name.utf8), crc = checksum(body)
            guard offset + body.count + index.count + 1000 < Int(UInt32.max), files.count < 65_535 else { throw Problem.tooBig }
            // Version 2.0, noms en UTF-8, aucune compression, date fixe : la même bibliothèque donne le même fichier.
            var common = Data()
            common.put(UInt16(20)); common.put(UInt16(0x800)); common.put(UInt16(0)); common.put(UInt16(0)); common.put(UInt16(0x21))
            common.put(crc); common.put(UInt32(body.count)); common.put(UInt32(body.count)); common.put(UInt16(name.count)); common.put(UInt16(0))
            var head = Data()
            head.put(UInt32(0x04034b50)); head += common; head += name
            try out.write(contentsOf: head); try out.write(contentsOf: body)
            index.put(UInt32(0x02014b50)); index.put(UInt16(20)); index += common
            index.put(UInt16(0)); index.put(UInt16(0)); index.put(UInt16(0)); index.put(UInt32(0)); index.put(UInt32(offset)); index += name
            offset += head.count + body.count
        }
        var end = Data()
        end.put(UInt32(0x06054b50)); end.put(UInt16(0)); end.put(UInt16(0)); end.put(UInt16(files.count)); end.put(UInt16(files.count))
        end.put(UInt32(index.count)); end.put(UInt32(offset)); end.put(UInt16(0))
        try out.write(contentsOf: index); try out.write(contentsOf: end)
    }

    // MARK: Lire

    public struct Entry: Sendable, Equatable { public var name: String, range: Range<Int>, crc: UInt32 }
    /// Sommaire d'une archive sans compression. Rien n'est extrait.
    public static func entries(_ d: Data) throws -> [Entry] {
        let d = d.startIndex == 0 ? d : Data(d)
        guard d.count >= 22, let end = stride(from: d.count - 22, through: max(0, d.count - 65_557), by: -1).first(where: { d.get(UInt32.self, $0) == 0x06054b50 }) else { throw Problem.unreadable }
        var at = Int(d.get(UInt32.self, end + 16)), out: [Entry] = []
        for _ in 0..<Int(d.get(UInt16.self, end + 10)) {
            guard at + 46 <= d.count, d.get(UInt32.self, at) == 0x02014b50 else { throw Problem.damaged("sommaire illisible") }
            let size = Int(d.get(UInt32.self, at + 20)), length = Int(d.get(UInt16.self, at + 28)), next = at + 46 + length + Int(d.get(UInt16.self, at + 30)) + Int(d.get(UInt16.self, at + 32)), head = Int(d.get(UInt32.self, at + 42))
            guard next <= d.count, let name = String(data: d[(at + 46)..<(at + 46 + length)], encoding: .utf8) else { throw Problem.damaged("nom illisible") }
            guard d.get(UInt16.self, at + 10) == 0 else { throw Problem.damaged("elle a été recompressée. Reprenez le fichier d'origine") }
            guard head + 30 <= d.count, d.get(UInt32.self, head) == 0x04034b50 else { throw Problem.damaged(name) }
            let start = head + 30 + Int(d.get(UInt16.self, head + 26)) + Int(d.get(UInt16.self, head + 28))
            guard start + size <= d.count else { throw Problem.damaged(name) }
            out.append(Entry(name: name, range: start..<(start + size), crc: d.get(UInt32.self, at + 16)))
            at = next
        }
        return out
    }
    /// Contenu vérifié d'un fichier de l'archive.
    public static func content(_ e: Entry, in d: Data) throws -> Data {
        let body = d[(d.startIndex + e.range.lowerBound)..<(d.startIndex + e.range.upperBound)]
        guard checksum(body) == e.crc else { throw Problem.damaged(e.name) }
        return Data(body)
    }

    // MARK: Contrôle

    /// CRC-32, quatre octets à la fois.
    static func checksum(_ d: Data) -> UInt32 {
        var c = UInt32.max
        d.withUnsafeBytes { p in
            tables.withUnsafeBufferPointer { t in
                var i = 0
                while i + 4 <= p.count {
                    c ^= UInt32(littleEndian: p.loadUnaligned(fromByteOffset: i, as: UInt32.self))
                    c = t[768 + Int(c & 255)] ^ t[512 + Int(c >> 8 & 255)] ^ t[256 + Int(c >> 16 & 255)] ^ t[Int(c >> 24)]
                    i += 4
                }
                while i < p.count { c = t[Int((c ^ UInt32(p[i])) & 255)] ^ (c >> 8); i += 1 }
            }
        }
        return ~c
    }
    private static let tables: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 1024)
        for i in 0..<256 { t[i] = (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 } }
        for i in 256..<1024 { t[i] = t[Int(t[i - 256] & 255)] ^ (t[i - 256] >> 8) }
        return t
    }()
}

private extension Data {
    mutating func put<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    func get<T: FixedWidthInteger>(_: T.Type, _ at: Int) -> T { withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: T.self)) } }
}
