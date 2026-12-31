import Foundation

/// Archive ZIP sans compression : elle s'ouvre sur tous les ordinateurs, et les gros fichiers passent sans tenir en mémoire.
public enum Zip {
    public enum Problem: LocalizedError, Equatable {
        case tooBig(String), unreadable, damaged(String)
        public var errorDescription: String? {
            switch self {
            case .tooBig(let n): "\(n) dépasse 4 Go : exportez-le à part."
            case .unreadable: "Ce fichier n'est pas une archive de CYBER WATCH."
            case .damaged(let n): "L'archive est abîmée : \(n)."
            }
        }
    }

    // MARK: Écrire

    /// `align` : le contenu de chaque fichier commence sur un multiple de cette taille, comme l'exige USDZ.
    public static func write(_ files: [(name: String, data: () throws -> Data)], to url: URL, align: Int = 1) throws { try write(files, to: url, align: align, most: Int(UInt32.max)) }
    /// `most` : au-delà, les positions s'écrivent sur huit octets. Les essais le baissent pour ne pas écrire 4 Go.
    static func write(_ files: [(name: String, data: () throws -> Data)], to url: URL, align: Int = 1, most: Int) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        var index = Data(), offset = 0
        for f in files {
            let body = try f.data(), name = Data(f.name.utf8), crc = checksum(body)
            guard body.count < most else { throw Problem.tooBig(f.name) }
            // Version 4.5, noms en UTF-8, aucune compression, date fixe : la même bibliothèque donne le même fichier.
            var common = Data()
            common.append(UInt16(45)); common.append(UInt16(0x800)); common.append(UInt16(0)); common.append(UInt16(0)); common.append(UInt16(0x21))
            common.append(crc); common.append(UInt32(body.count)); common.append(UInt32(body.count)); common.append(UInt16(name.count))
            // Champ vide ajouté pour caler le contenu.
            let start = offset + 30 + name.count, gap = (align - start % align) % align, pad = gap == 0 ? 0 : gap < 4 ? gap + align : gap
            var head = Data()
            head.append(UInt32(0x04034b50)); head += common; head.append(UInt16(pad)); head += name
            if pad > 0 { head.append(UInt16(0x1986)); head.append(UInt16(pad - 4)); head += Data(count: pad - 4) }
            try out.write(contentsOf: head); try out.write(contentsOf: body)
            // Au-delà de 4 Go, la position s'écrit à part, sur huit octets.
            let isFar = offset >= most
            index.append(UInt32(0x02014b50)); index.append(UInt16(45)); index += common; index.append(UInt16(isFar ? 12 : 0))
            index.append(UInt16(0)); index.append(UInt16(0)); index.append(UInt16(0)); index.append(UInt32(0)); index.append(isFar ? UInt32.max : UInt32(offset)); index += name
            if isFar { index.append(UInt16(1)); index.append(UInt16(8)); index.append(UInt64(offset)) }
            offset += head.count + body.count
        }
        var end = Data()
        let isLong = offset >= most || files.count >= 65_535
        if isLong {
            end.append(UInt32(0x06064b50)); end.append(UInt64(44)); end.append(UInt16(45)); end.append(UInt16(45)); end.append(UInt32(0)); end.append(UInt32(0))
            end.append(UInt64(files.count)); end.append(UInt64(files.count)); end.append(UInt64(index.count)); end.append(UInt64(offset))
            end.append(UInt32(0x07064b50)); end.append(UInt32(0)); end.append(UInt64(offset + index.count)); end.append(UInt32(1))
        }
        let count = UInt16(min(files.count, 65_535))
        end.append(UInt32(0x06054b50)); end.append(UInt16(0)); end.append(UInt16(0)); end.append(count); end.append(count)
        end.append(UInt32(index.count)); end.append(isLong ? UInt32.max : UInt32(offset)); end.append(UInt16(0))
        try out.write(contentsOf: index); try out.write(contentsOf: end)
    }

    // MARK: Lire

    public struct Entry: Sendable, Equatable { public var name: String, range: Range<Int>, crc: UInt32 }
    /// Sommaire d'une archive sans compression. Rien n'est extrait.
    public static func entries(_ d: Data) throws -> [Entry] {
        let d = d.startIndex == 0 ? d : Data(d)
        guard d.count >= 22, let end = stride(from: d.count - 22, through: max(0, d.count - 65_557), by: -1).first(where: { d.get(UInt32.self, $0) == 0x06054b50 }) else { throw Problem.unreadable }
        var at = Int(d.get(UInt32.self, end + 16)), count = Int(d.get(UInt16.self, end + 10)), out: [Entry] = []
        if end >= 76, d.get(UInt32.self, end - 20) == 0x07064b50 {
            let far = d.get(UInt64.self, end - 12)
            guard far <= UInt64(d.count - 56), d.get(UInt32.self, Int(far)) == 0x06064b50, let a = Int(exactly: d.get(UInt64.self, Int(far) + 48)), let n = Int(exactly: d.get(UInt64.self, Int(far) + 32)) else { throw Problem.damaged("sommaire illisible") }
            at = a; count = n
        }
        for _ in 0..<count {
            guard at >= 0, at + 46 <= d.count, d.get(UInt32.self, at) == 0x02014b50 else { throw Problem.damaged("sommaire illisible") }
            let size = Int(d.get(UInt32.self, at + 20)), length = Int(d.get(UInt16.self, at + 28)), extra = Int(d.get(UInt16.self, at + 30)), next = at + 46 + length + extra + Int(d.get(UInt16.self, at + 32))
            var head = Int(d.get(UInt32.self, at + 42))
            guard next <= d.count, let name = String(data: d[(at + 46)..<(at + 46 + length)], encoding: .utf8) else { throw Problem.damaged("nom illisible") }
            if head == Int(UInt32.max) { guard extra >= 12, d.get(UInt16.self, at + 46 + length) == 1, let h = Int(exactly: d.get(UInt64.self, at + 50 + length)) else { throw Problem.damaged(name) }; head = h }
            guard d.get(UInt16.self, at + 10) == 0 else { throw Problem.damaged("elle a été recompressée. Reprenez le fichier d'origine") }
            guard head <= d.count - 30, d.get(UInt32.self, head) == 0x04034b50 else { throw Problem.damaged(name) }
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
    func get<T: FixedWidthInteger>(_: T.Type, _ at: Int) -> T { withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: T.self)) } }
}
