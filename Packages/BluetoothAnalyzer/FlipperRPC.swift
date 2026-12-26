import Foundation

/// Protocole RPC du Flipper Zero (protobuf proto3, cadrage « delimited »).
/// Numéros de champs tirés de flipperdevices/flipperzero-protobuf (flipper.proto, system.proto, storage.proto).
/// Seules des requêtes de lecture sont construites ici : infos, énergie, espace de stockage, ping. Rien d'écrit sur l'appareil.
public enum FlipperRPC {
    // Champs du oneof `content` de PB.Main.
    enum Content: Int {
        case empty = 4, pingRequest = 5, pingResponse = 6, storageListRequest = 7, storageListResponse = 8
        case storageReadRequest = 9, storageReadResponse = 10
        case stopSession = 19, storageInfoRequest = 28, storageInfoResponse = 29
        case deviceInfoRequest = 32, deviceInfoResponse = 33
        case powerInfoRequest = 44, powerInfoResponse = 45
    }

    // MARK: Encodage protobuf

    static func varint(_ v: UInt64) -> [UInt8] {
        var v = v, out: [UInt8] = []
        repeat { var b = UInt8(v & 0x7F); v >>= 7; if v != 0 { b |= 0x80 }; out.append(b) } while v != 0
        return out
    }
    static func tag(_ field: Int, _ wire: UInt8) -> [UInt8] { varint(UInt64(field) << 3 | UInt64(wire)) }
    static func lengthDelimited(_ field: Int, _ bytes: [UInt8]) -> [UInt8] { tag(field, 2) + varint(UInt64(bytes.count)) + bytes }
    static func string(_ field: Int, _ s: String) -> [UInt8] { lengthDelimited(field, Array(s.utf8)) }

    /// Une requête PB.Main complète, préfixée de sa longueur (cadrage attendu sur le canal série).
    static func request(_ content: Content, commandID: UInt32, inner: [UInt8] = []) -> [UInt8] {
        var main: [UInt8] = []
        if commandID != 0 { main += tag(1, 0) + varint(UInt64(commandID)) }      // command_id
        main += lengthDelimited(content.rawValue, inner)                          // content
        return varint(UInt64(main.count)) + main
    }
    public static func deviceInfo(_ id: UInt32) -> [UInt8] { request(.deviceInfoRequest, commandID: id) }
    public static func powerInfo(_ id: UInt32) -> [UInt8] { request(.powerInfoRequest, commandID: id) }
    public static func ping(_ id: UInt32) -> [UInt8] { request(.pingRequest, commandID: id) }
    public static func storageInfo(_ id: UInt32, path: String) -> [UInt8] { request(.storageInfoRequest, commandID: id, inner: string(1, path)) }
    public static func storageList(_ id: UInt32, path: String) -> [UInt8] { request(.storageListRequest, commandID: id, inner: string(1, path)) }
    public static func storageRead(_ id: UInt32, path: String) -> [UInt8] { request(.storageReadRequest, commandID: id, inner: string(1, path)) }

    /// Un fichier/dossier d'un ListResponse : type(enum,1) 0=fichier 1=dossier, name(string,2), size(uint32,3).
    public struct FileEntry: Sendable, Equatable { public var name: String; public var isDir: Bool; public var size: Int }
    static func files(_ listResponseInner: [UInt8]) -> [FileEntry] {
        // ListResponse { repeated File file = 1 } : chaque File est un sous-message en field 1.
        var r = Reader(listResponseInner), out: [FileEntry] = []
        while !r.atEnd {
            guard let k = r.varint() else { break }
            if Int(k >> 3) == 1, k & 7 == 2, let n = r.varint(), let sub = r.bytes(n) {
                if let f = file(sub) { out.append(f) }
            } else if !r.skip(UInt8(k & 7)) { break }
        }
        return out
    }
    static func file(_ sub: [UInt8]) -> FileEntry? {
        var r = Reader(sub), name = "", isDir = false, size = 0
        while !r.atEnd {
            guard let k = r.varint() else { return nil }
            let field = Int(k >> 3), wire = UInt8(k & 7)
            switch (field, wire) {
            case (1, 0): if let v = r.varint() { isDir = v == 1 }
            case (2, 2): if let n = r.varint(), let b = r.bytes(n) { name = String(decoding: b, as: UTF8.self) }
            case (3, 0): if let v = r.varint() { size = Int(clamping: v) }
            default: if !r.skip(wire) { return nil }
            }
        }
        return name.isEmpty ? nil : FileEntry(name: name, isDir: isDir, size: size)
    }
    /// Les octets d'un ReadResponse : File.data = field 4 (bytes). La lecture peut arriver en plusieurs messages (has_next).
    static func readChunk(_ readResponseInner: [UInt8]) -> [UInt8] {
        // ReadResponse { File file = 1 } ; dans File, data = 4.
        var r = Reader(readResponseInner)
        while !r.atEnd {
            guard let k = r.varint() else { break }
            if Int(k >> 3) == 1, k & 7 == 2, let n = r.varint(), let sub = r.bytes(n) { return fileData(sub) }
            else if !r.skip(UInt8(k & 7)) { break }
        }
        return []
    }
    static func fileData(_ sub: [UInt8]) -> [UInt8] {
        var r = Reader(sub)
        while !r.atEnd {
            guard let k = r.varint() else { break }
            let field = Int(k >> 3), wire = UInt8(k & 7)
            if field == 4, wire == 2, let n = r.varint(), let b = r.bytes(n) { return b }
            else if !r.skip(wire) { break }
        }
        return []
    }

    // MARK: Décodage

    struct Reader {
        let b: [UInt8]; var i = 0
        init(_ b: [UInt8]) { self.b = b }
        var atEnd: Bool { i >= b.count }
        mutating func varint() -> UInt64? {
            var shift = 0 as UInt64, out = 0 as UInt64
            while i < b.count {
                let c = b[i]; i += 1
                out |= UInt64(c & 0x7F) << shift
                if c & 0x80 == 0 { return out }
                shift += 7; if shift > 63 { return nil }
            }
            return nil
        }
        /// La longueur vient de l'appareil d'en face : comparée avant toute conversion, elle ne peut pas déborder.
        mutating func bytes(_ length: UInt64) -> [UInt8]? {
            guard length <= UInt64(b.count - i) else { return nil }
            let n = Int(length)
            defer { i += n }
            return Array(b[i..<i + n])
        }
        /// Saute un champ dont on ne veut pas la valeur, selon son type de fil.
        mutating func skip(_ wire: UInt8) -> Bool {
            switch wire {
            case 0: return varint() != nil
            case 2: guard let n = varint() else { return false }; return bytes(n) != nil
            case 5: return bytes(4) != nil
            case 1: return bytes(8) != nil
            default: return false
            }
        }
    }

    /// Un message PB.Main décodé : son statut, s'il reste une suite, et le contenu du oneof.
    public struct Message: Sendable, Equatable {
        public var commandID: UInt32 = 0
        public var status: Int = 0
        public var hasNext = false
        var contentField = 0
        var contentBytes: [UInt8] = []
        public var isOK: Bool { status == 0 }
    }

    static func parse(_ data: [UInt8]) -> Message? {
        var r = Reader(data), m = Message()
        while !r.atEnd {
            guard let key = r.varint() else { return nil }
            let field = Int(key >> 3), wire = UInt8(key & 7)
            switch (field, wire) {
            case (1, 0): guard let v = r.varint() else { return nil }; m.commandID = UInt32(truncatingIfNeeded: v)
            case (2, 0): guard let v = r.varint() else { return nil }; m.status = Int(clamping: v)
            case (3, 0): guard let v = r.varint() else { return nil }; m.hasNext = v != 0
            case (_, 2):
                guard let n = r.varint(), let payload = r.bytes(n) else { return nil }
                m.contentField = field; m.contentBytes = payload
            default: guard r.skip(wire) else { return nil }
            }
        }
        return m
    }

    /// (clé, valeur) d'un DeviceInfoResponse / PowerInfoResponse : string=1, string=2.
    static func keyValue(_ inner: [UInt8]) -> (String, String)? {
        var r = Reader(inner), key = "", value = ""
        while !r.atEnd {
            guard let k = r.varint() else { return nil }
            let field = Int(k >> 3), wire = UInt8(k & 7)
            if wire == 2, let n = r.varint(), let bytes = r.bytes(n) {
                let s = String(decoding: bytes, as: UTF8.self)
                if field == 1 { key = s } else if field == 2 { value = s }
            } else if !r.skip(wire) { return nil }
        }
        return key.isEmpty ? nil : (key, value)
    }

    /// (espace total, libre) d'un InfoResponse : uint64=1, uint64=2.
    static func storage(_ inner: [UInt8]) -> (UInt64, UInt64)? {
        var r = Reader(inner), total = 0 as UInt64, free = 0 as UInt64
        while !r.atEnd {
            guard let k = r.varint() else { return nil }
            let field = Int(k >> 3), wire = UInt8(k & 7)
            if wire == 0, let v = r.varint() { if field == 1 { total = v } else if field == 2 { free = v } }
            else if !r.skip(wire) { return nil }
        }
        return (total, free)
    }
}

/// Reconstitue les messages PB.Main depuis un flux d'octets (notifications TX), en lisant le préfixe de longueur.
public struct FlipperFrameDecoder {
    /// Un vrai Flipper découpe ses réponses en messages bien plus courts.
    static let maximumLength: UInt64 = 1 << 20
    private var buffer: [UInt8] = []
    /// Le flux n'est pas celui d'un Flipper : plus rien n'est décodé.
    public private(set) var isCorrupted = false
    public init() {}
    /// Ajoute des octets reçus et renvoie les messages désormais complets.
    public mutating func feed(_ data: [UInt8]) -> [FlipperRPC.Message] {
        guard !isCorrupted else { return [] }
        buffer += data
        var out: [FlipperRPC.Message] = []
        while true {
            var r = FlipperRPC.Reader(buffer)
            // Un varint tient sur 10 octets : au-delà, il n'est pas incomplet mais invalide.
            guard let length = r.varint() else { if buffer.count >= 10 { corrupt() }; break }
            guard length <= Self.maximumLength else { corrupt(); break }
            guard let body = r.bytes(length) else { break }       // message incomplet
            buffer.removeFirst(r.i)
            if let m = FlipperRPC.parse(body) { out.append(m) }
        }
        return out
    }
    private mutating func corrupt() { isCorrupted = true; buffer = [] }
}

/// Résultat lisible d'une interrogation du Flipper.
public struct FlipperReport: Sendable, Equatable {
    public var name: String?
    public var info: [(String, String)] = []     // clé/valeur du device info (firmware, matériel, radio…)
    public var power: [(String, String)] = []     // batterie, tension, charge…
    public var storageTotal: UInt64?
    public var storageFree: UInt64?
    public var reachedRPC = false                 // le RPC a répondu (au-delà du GATT standard)

    public static func == (a: FlipperReport, b: FlipperReport) -> Bool {
        a.name == b.name && a.info.map { "\($0)" } == b.info.map { "\($0)" }
            && a.power.map { "\($0)" } == b.power.map { "\($0)" }
            && a.storageTotal == b.storageTotal && a.storageFree == b.storageFree && a.reachedRPC == b.reachedRPC
    }

    public var firmware: String? { value("firmware_version") ?? value("firmware_commit") ?? value("firmware.version") }
    public var hardwareModel: String? { value("hardware_model") ?? value("hardware_ver") }
    /// Détecte un micrologiciel tiers (Momentum, Unleashed, RogueMaster…) d'après les clés et valeurs.
    public var customFirmware: String? {
        let hay = (info + power).map { "\($0.0) \($0.1)" }.joined(separator: " ").lowercased()
        for fw in ["momentum", "unleashed", "roguemaster", "xtreme"] where hay.contains(fw) { return fw.capitalized }
        return nil
    }
    func value(_ key: String) -> String? { info.first { $0.0 == key }?.1 }
}
