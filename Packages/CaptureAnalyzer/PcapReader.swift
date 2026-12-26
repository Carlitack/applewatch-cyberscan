import Foundation

/// Lecteur de captures réseau (pcap classique et pcapng) qui en extrait les trames, puis les dissèque en 802.11.
/// Analyse d'octets pure, aucune exécution. Sert à auditer VOS propres captures Wi-Fi.
enum Pcap {
    struct Frame { let linktype: UInt32; let bytes: [UInt8]; var isTruncated = false }
    struct Capture { var frames: [Frame] = []; /* fichier coupé, ou limite atteinte */ var isPartial = false }

    static func name(_ linktype: UInt32) -> String {
        switch linktype { case 1: "Ethernet"; case 101, 228, 229: "IP"; case 113, 276: "Linux « any »"; case 251, 256: "Bluetooth"; case 195, 230: "802.15.4"; default: "liaison \(linktype)" }
    }

    static func read(_ d: [UInt8], limit: Int = 500_000) -> Capture {
        guard d.count >= 4 else { return Capture(isPartial: true) }
        let m = Array(d[0..<4])
        if m == [0x0A, 0x0D, 0x0D, 0x0A] { return pcapng(d, limit: limit) }
        return classic(d, limit: limit)
    }

    // pcap classique
    private static func classic(_ d: [UInt8], limit: Int) -> Capture {
        guard d.count >= 24 else { return Capture(isPartial: true) }
        let m = Array(d[0..<4])
        let le: Bool
        if m == [0xD4, 0xC3, 0xB2, 0xA1] || m == [0x4D, 0x3C, 0xB2, 0xA1] { le = true }
        else if m == [0xA1, 0xB2, 0xC3, 0xD4] || m == [0xA1, 0xB2, 0x3C, 0x4D] { le = false }
        else { return Capture() }
        func u32(_ o: Int) -> UInt32 { le ? (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << ($1 * 8) } : (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << ((3 - $1) * 8) } }
        let linktype = u32(20) & 0xFFFF           // les bits hauts décrivent la somme de contrôle
        var out = Capture(), i = 24
        while i < d.count {
            guard i + 16 <= d.count, out.frames.count < limit else { out.isPartial = true; break }
            let incl = Int(u32(i + 8))
            let start = i + 16
            guard start + incl <= d.count else { out.isPartial = true; break }
            out.frames.append(Frame(linktype: linktype, bytes: Array(d[start..<start + incl]), isTruncated: u32(i + 12) > u32(i + 8)))
            i = start + incl
        }
        return out
    }

    // pcapng : une section (type 0x0A0D0D0A) fixe l'ordre des octets, puis décrit ses interfaces (type 1) avant ses paquets (type 6).
    private static func pcapng(_ d: [UInt8], limit: Int) -> Capture {
        var le = true
        func u32(_ o: Int) -> UInt32? {
            guard o + 4 <= d.count else { return nil }
            return (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << ((le ? $1 : 3 - $1) * 8) }
        }
        var out = Capture(), i = 0, interfaces: [UInt32] = []
        while i < d.count {
            guard i + 12 <= d.count, out.frames.count < limit else { out.isPartial = true; break }
            if Array(d[i..<i + 4]) == [0x0A, 0x0D, 0x0D, 0x0A] {
                le = Array(d[i + 8..<i + 12]) == [0x4D, 0x3C, 0x2B, 0x1A]
                interfaces = []
            }
            guard let type = u32(i), let len = u32(i + 4).map(Int.init), len >= 12, i + len <= d.count else { out.isPartial = true; break }
            switch type {
            case 1: if len >= 16, let v = u32(i + 8) { interfaces.append(le ? v & 0xFFFF : v >> 16) }
            case 6:
                if len >= 32, let n = u32(i + 8).map(Int.init), interfaces.indices.contains(n), let size = u32(i + 20), let original = u32(i + 24), i + 28 + Int(size) <= i + len {
                    out.frames.append(Frame(linktype: interfaces[n], bytes: Array(d[(i + 28)..<(i + 28 + Int(size))]), isTruncated: original > size))
                }
            default: break
            }
            i += (len + 3) & ~3   // les blocs sont alignés sur 4 octets
        }
        return out
    }

    /// Retire l'en-tête radiotap si présent et renvoie le début de la trame 802.11.
    static func dot11(_ f: Frame) -> ArraySlice<UInt8>? {
        switch f.linktype {
        case 127:                                                // radiotap
            guard f.bytes.count >= 4 else { return nil }
            let len = Int(f.bytes[2]) | Int(f.bytes[3]) << 8     // it_len (LE)
            guard len >= 8, len <= f.bytes.count else { return nil }
            return f.bytes[len...]
        case 163:                                                // AVS : longueur gros-boutiste après 4 octets
            guard f.bytes.count >= 8 else { return nil }
            let len = f.bytes[4..<8].reduce(0) { $0 << 8 | Int($1) }
            guard len >= 8, len <= f.bytes.count else { return nil }
            return f.bytes[len...]
        case 119:                                                // Prism : 144 octets, 802.11 ensuite
            guard f.bytes.count > 144 else { return nil }
            return f.bytes[144...]
        case 105: return f.bytes[...]
        default: return nil                                      // Ethernet, etc. : non 802.11
        }
    }
}
