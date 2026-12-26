import Foundation
#if canImport(Compression)
import Compression
#endif

/// Contenu extrait d'un .ipa, sans rien exécuter.
public struct ExtractedApp {
    public var bundleName: String
    public var infoPlist: [String: Any]
    public var executable: [UInt8]
    public var provisioning: Data?
    public var fileNames: [String]
    public var hasPluginsOrExtensions: Bool
}

public enum IPAError: Error, LocalizedError {
    case notAZip, noApp, noExecutable, tooLarge(String)
    public var errorDescription: String? {
        switch self {
        case .notAZip: "Ce fichier n'est pas une archive .ipa valide."
        case .noApp: "Aucune app trouvée dans Payload/."
        case .noExecutable: "Exécutable principal introuvable dans l'app."
        case .tooLarge(let s): "Élément trop volumineux : \(s)."
        }
    }
}

/// Lecteur ZIP minimal (répertoire central), juste assez pour un .ipa. N'extrait que les entrées demandées.
public struct ZipArchive {
    public struct Entry { public let name: String; let method: UInt16, compressedSize: Int, uncompressedSize: Int, localHeader: Int }
    public let entries: [Entry]
    private let data: [UInt8]

    public init(_ data: [UInt8]) throws {
        self.data = data
        guard let eocd = Self.find(data, [0x50, 0x4B, 0x05, 0x06]) else { throw IPAError.notAZip }
        func u16(_ o: Int) -> Int? { o >= 0 && o + 2 <= data.count ? Int(data[o]) | Int(data[o + 1]) << 8 : nil }
        func u32(_ o: Int) -> Int? { o >= 0 && o + 4 <= data.count ? (0..<4).reduce(0) { $0 | Int(data[o + $1]) << ($1 * 8) } : nil }
        guard let count = u16(eocd + 10), let start = u32(eocd + 16) else { throw IPAError.notAZip }
        var at = start, out: [Entry] = []
        for _ in 0..<min(count, 100_000) {
            guard u32(at) == 0x0201_4B50, let method = u16(at + 10), let comp = u32(at + 20), let unc = u32(at + 24),
                  let nLen = u16(at + 28), let xLen = u16(at + 30), let cLen = u16(at + 32), let local = u32(at + 42),
                  at + 46 + nLen <= data.count else { break }
            let name = String(decoding: data[(at + 46)..<(at + 46 + nLen)], as: UTF8.self)
            out.append(Entry(name: name, method: UInt16(method), compressedSize: comp, uncompressedSize: unc, localHeader: local))
            at += 46 + nLen + xLen + cLen
        }
        guard !out.isEmpty else { throw IPAError.notAZip }
        entries = out
    }

    public func read(_ entry: Entry, limit: Int = 80_000_000) throws -> [UInt8] {
        guard entry.uncompressedSize <= limit else { throw IPAError.tooLarge(entry.name) }
        func u16(_ o: Int) -> Int? { o >= 0 && o + 2 <= data.count ? Int(data[o]) | Int(data[o + 1]) << 8 : nil }
        func u32(_ o: Int) -> Int? { o >= 0 && o + 4 <= data.count ? (0..<4).reduce(0) { $0 | Int(data[o + $1]) << ($1 * 8) } : nil }
        let off = entry.localHeader
        guard u32(off) == 0x0403_4B50, let nLen = u16(off + 26), let xLen = u16(off + 28) else { throw IPAError.notAZip }
        let from = off + 30 + nLen + xLen
        guard from >= 0, from + entry.compressedSize <= data.count else { throw IPAError.notAZip }
        let raw = Array(data[from..<(from + entry.compressedSize)])
        if entry.method == 0 { return raw }
        guard entry.method == 8 else { throw IPAError.tooLarge("compression non prise en charge (\(entry.method))") }
        return try Self.inflate(raw, expected: entry.uncompressedSize)
    }

    static func inflate(_ raw: [UInt8], expected: Int) throws -> [UInt8] {
        #if canImport(Compression)
        guard expected > 0 else { return [] }
        var out = [UInt8](repeating: 0, count: expected)
        let n = out.withUnsafeMutableBufferPointer { dst in
            raw.withUnsafeBufferPointer { src in
                compression_decode_buffer(dst.baseAddress!, expected, src.baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == expected else { throw IPAError.tooLarge("décompression incomplète") }
        return out
        #else
        throw IPAError.tooLarge("décompression indisponible")
        #endif
    }

    static func find(_ d: [UInt8], _ sig: [UInt8]) -> Int? {
        guard d.count >= sig.count else { return nil }
        var i = d.count - sig.count
        // Le répertoire central est en fin de fichier.
        while i >= max(0, d.count - 70_000) {
            if Array(d[i..<(i + sig.count)]) == sig { return i }
            i -= 1
        }
        return nil
    }
}

public enum IPA {
    /// Ouvre un .ipa et en sort l'Info.plist, l'exécutable principal et le profil, sans exécuter le binaire.
    public static func extract(_ data: [UInt8]) throws -> ExtractedApp {
        let zip = try ZipArchive(data)
        let appDirs = Set(zip.entries.compactMap { e -> String? in
            guard e.name.hasPrefix("Payload/"), let r = e.name.range(of: ".app/") else { return nil }
            return String(e.name[..<r.upperBound])
        })
        guard let app = appDirs.min(by: { $0.count < $1.count }) else { throw IPAError.noApp }
        let bundleName = String(app.dropFirst("Payload/".count).dropLast(5))
        func entry(_ name: String) -> ZipArchive.Entry? { zip.entries.first { $0.name == app + name } }

        guard let plistEntry = entry("Info.plist") else { throw IPAError.noExecutable }
        let plistData = Data(try zip.read(plistEntry))
        let info = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any] ?? [:]
        let execName = info["CFBundleExecutable"] as? String ?? bundleName
        guard let exe = entry(execName) else { throw IPAError.noExecutable }

        let inApp = zip.entries.map(\.name).filter { $0.hasPrefix(app) }
        return ExtractedApp(
            bundleName: bundleName, infoPlist: info, executable: try zip.read(exe),
            provisioning: entry("embedded.mobileprovision").flatMap { try? Data(zip.read($0)) },
            fileNames: inApp.map { String($0.dropFirst(app.count)) },
            hasPluginsOrExtensions: inApp.contains { $0.contains("/PlugIns/") || $0.hasSuffix(".appex/") })
    }

    /// Le plist en clair enveloppé dans un profil de provisionnement (CMS). On ne vérifie pas la signature.
    public static func provisioningPlist(_ data: Data) -> [String: Any]? {
        let bytes = Array(data)
        guard let start = ZipArchive.find0(bytes, Array("<plist".utf8)), let end = ZipArchive.find0(bytes, Array("</plist>".utf8), from: start) else { return nil }
        let slice = Data(bytes[start..<(end + 8)])
        return (try? PropertyListSerialization.propertyList(from: slice, format: nil)) as? [String: Any]
    }
}

extension ZipArchive {
    /// Première occurrence à partir de `from` (recherche vers l'avant).
    static func find0(_ d: [UInt8], _ sig: [UInt8], from: Int = 0) -> Int? {
        guard from >= 0, d.count - from >= sig.count else { return nil }
        for i in from...(d.count - sig.count) where Array(d[i..<(i + sig.count)]) == sig { return i }
        return nil
    }
}
