import Foundation

/// Lecture d'octets, petit-boutiste, bornée : un fichier analysé est une donnée non fiable.
struct Reader {
    let b: [UInt8]
    var at: Int
    init(_ d: [UInt8], at: Int = 0) { b = d; self.at = at }
    var remaining: Int { b.count - at }
    mutating func u32(_ big: Bool = false) -> UInt32? {
        guard let v = take(4) else { return nil }
        let n = v.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return big ? n : n.byteSwapped
    }
    mutating func u64(_ big: Bool = false) -> UInt64? {
        guard let v = take(8) else { return nil }
        let n = v.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return big ? n : n.byteSwapped
    }
    mutating func skip(_ n: Int) { at = min(b.count, at + max(0, n)) }
    mutating func take(_ n: Int) -> ArraySlice<UInt8>? {
        guard n >= 0, remaining >= n else { return nil }
        defer { at += n }
        return b[at..<(at + n)]
    }
}

/// Un exécutable Mach-O et ses protections de compilation. Analyse statique, sans exécution.
public struct MachOImage: Sendable, Equatable {
    public var architecture: String
    public var isEncrypted: Bool
    public var isPIE: Bool
    public var hasStackProtection: Bool
    public var usesARC: Bool
    public var allowsStackExecution: Bool
    public var isCodeSigned: Bool
    public var hasGetenvOrSystem: Bool
    public var linkedDylibs: [String]
    public var rpaths: [String]
    /// Noms d'exécutables d'instrumentation connus, repérés dans les dépendances (FridaGadget, cycript).
    public var instrumentation: [String]
    /// Droits réellement signés dans le binaire (plist XML), distincts de ceux que le profil autorise.
    public var entitlements: Data?
}

public enum MachO {
    // Grandeurs du format Mach-O (mach-o/loader.h).
    private static let fat: Set<UInt32> = [0xCAFE_BABE, 0xCAFE_BABF]
    private static let thin: Set<UInt32> = [0xFEED_FACE, 0xFEED_FACF]
    private static let MH_PIE: UInt32 = 0x20_0000
    private static let MH_ALLOW_STACK_EXECUTION: UInt32 = 0x2_0000
    private static let LC_SYMTAB: UInt32 = 0x2
    private static let LC_LOAD_DYLIB: UInt32 = 0xC
    private static let LC_LOAD_WEAK_DYLIB: UInt32 = 0x8000_0018
    private static let LC_CODE_SIGNATURE: UInt32 = 0x1D
    private static let LC_ENCRYPTION_INFO: UInt32 = 0x21
    private static let LC_ENCRYPTION_INFO_64: UInt32 = 0x2C
    private static let LC_RPATH: UInt32 = 0x8000_001C
    private static let LC_LOAD_DYLINKER: UInt32 = 0xE

    public static func arch(_ cpuType: UInt32) -> String {
        switch cpuType {
        case 0x0100_000C: "arm64"
        case 0x0C: "armv7"
        case 0x0100_0007: "x86_64"
        case 0x07: "i386"
        default: String(format: "cpu 0x%X", cpuType)
        }
    }

    /// Analyse chaque tranche d'un binaire (universel ou non). Vide si ce n'est pas du Mach-O.
    public static func images(_ data: [UInt8]) -> [MachOImage] {
        var head = Reader(data)
        guard let magic = head.u32(true) else { return [] }
        if fat.contains(magic) {
            let is64 = magic == 0xCAFE_BABF
            guard let count = head.u32(true), count < 64 else { return [] }
            var out: [MachOImage] = []
            for _ in 0..<count {
                head.skip(8) // cputype, cpusubtype
                guard let offset = is64 ? head.u64(true) : head.u32(true).map(UInt64.init),
                      let size = is64 ? head.u64(true) : head.u32(true).map(UInt64.init) else { break }
                head.skip(is64 ? 8 : 4) // align (+ reserved en 64)
                // Décalage et taille viennent du fichier : comparés avant toute conversion, ils ne peuvent pas déborder.
                let total = UInt64(data.count)
                if size > 0, offset <= total, size <= total - offset, let img = slice(Array(data[Int(offset)..<Int(offset + size)])) { out.append(img) }
            }
            return out
        }
        return slice(data).map { [$0] } ?? []
    }

    private static func slice(_ data: [UInt8]) -> MachOImage? {
        var r = Reader(data)
        guard let magic = r.u32(true), thin.contains(magic == 0xFEED_FACE || magic == 0xFEED_FACF ? magic : magic.byteSwapped) else { return nil }
        // En-tête présenté petit-boutiste sur les appareils Apple actuels.
        let is64 = magic == 0xCFFA_EDFE || magic == 0xFEED_FACF
        let be = magic == 0xFEED_FACE || magic == 0xFEED_FACF
        guard let cpuType = r.u32(be) else { return nil }
        r.skip(4) // cpusubtype
        guard r.u32(be) != nil, let ncmds = r.u32(be), r.u32(be) != nil, let flags = r.u32(be) else { return nil }
        if is64 { r.skip(4) }
        guard ncmds < 10_000 else { return nil }

        var img = MachOImage(architecture: arch(cpuType), isEncrypted: false, isPIE: flags & MH_PIE != 0,
                             hasStackProtection: false, usesARC: false, allowsStackExecution: flags & MH_ALLOW_STACK_EXECUTION != 0,
                             isCodeSigned: false, hasGetenvOrSystem: false, linkedDylibs: [], rpaths: [], instrumentation: [])
        for _ in 0..<ncmds {
            let start = r.at
            guard let cmd = r.u32(be), let size = r.u32(be), size >= 8, r.remaining >= Int(size) - 8 else { break }
            var body = Reader(data, at: start)
            switch cmd {
            case LC_ENCRYPTION_INFO, LC_ENCRYPTION_INFO_64:
                body.skip(16) // cmd, cmdsize, cryptoff, cryptsize
                if let id = body.u32(be), id != 0 { img.isEncrypted = true }
            case LC_CODE_SIGNATURE:
                img.isCodeSigned = true
                body.skip(8)
                if let o = body.u32(be), let n = body.u32(be) { img.entitlements = entitlements(data, UInt64(o), UInt64(n)) }
            case LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB: if let s = string(&body, start, Int(size), be) { img.linkedDylibs.append(s) }
            case LC_RPATH: if let s = string(&body, start, Int(size), be) { img.rpaths.append(s) }
            case LC_SYMTAB:
                body.skip(8)
                if let so = body.u32(be), let n = body.u32(be), let stro = body.u32(be), let strs = body.u32(be) {
                    scanStrings(data, strOffset: Int(stro), strSize: Int(strs), &img)
                    _ = (so, n)
                }
            default: break
            }
            r = Reader(data, at: start + Int(size))
        }
        let names = (img.linkedDylibs + img.rpaths).map { $0.lowercased() }
        img.instrumentation = ["frida", "cynject", "cycript", "substrate", "substitute"].filter { tool in names.contains { $0.contains(tool) } }
        return img
    }

    /// Signature : « SuperBlob » gros-boutiste contenant, entre autres, les droits en XML (cs_blobs.h).
    private static func entitlements(_ data: [UInt8], _ offset: UInt64, _ size: UInt64) -> Data? {
        guard size >= 12, offset <= UInt64(data.count), size <= UInt64(data.count) - offset else { return nil }
        let blob = Array(data[Int(offset)..<Int(offset + size)])
        var r = Reader(blob)
        guard r.u32(true) == 0xFADE_0CC0, r.u32(true) != nil, let count = r.u32(true), count < 64 else { return nil }
        for _ in 0..<count {
            guard r.u32(true) != nil, let at = r.u32(true).map(Int.init), at < blob.count else { return nil }
            var b = Reader(blob, at: at)
            if b.u32(true) == 0xFADE_7171, let n = b.u32(true), n >= 8, let xml = b.take(Int(n) - 8) { return Data(xml) }
        }
        return nil
    }

    /// Chaîne d'une commande de chargement : décalage sur 32 bits depuis le début de la commande.
    private static func string(_ r: inout Reader, _ start: Int, _ size: Int, _ be: Bool) -> String? {
        r.skip(8)
        guard let off = r.u32(be), off >= 8, off < UInt32(size) else { return nil }
        let from = start + Int(off), to = min(start + size, r.b.count)
        guard from < to else { return nil }
        return String(decoding: r.b[from..<to].prefix { $0 != 0 }, as: UTF8.self)
    }

    /// La table des chaînes de l'éditeur de liens révèle les protections activées à la compilation.
    private static func scanStrings(_ data: [UInt8], strOffset: Int, strSize: Int, _ img: inout MachOImage) {
        guard strOffset >= 0, strSize > 0, strOffset + strSize <= data.count else { return }
        // Noms entiers : « _systemFont » n'est pas « _system ».
        for raw in data[strOffset..<(strOffset + strSize)].split(separator: 0) where raw.count < 64 && raw.first == 0x5F {
            let name = String(decoding: raw, as: UTF8.self)
            if name.hasPrefix("___stack_chk") { img.hasStackProtection = true }
            else if name.hasPrefix("_objc_release") || name.hasPrefix("_objc_retainAutoreleased") || name == "_swift_release" { img.usesARC = true }
            else if ["_system", "_getenv", "_popen"].contains(name) { img.hasGetenvOrSystem = true }
        }
    }
}
