import Foundation

/// Lecteur de captures réseau (pcap classique et pcapng) qui en extrait les trames, puis les dissèque en 802.11.
/// Analyse d'octets pure, aucune exécution. Sert à auditer VOS propres captures Wi-Fi.
enum Pcap {
    struct Frame { let linktype: UInt32; let bytes: [UInt8] }

    static func frames(_ d: [UInt8], limit: Int = 500_000) -> [Frame] {
        guard d.count >= 4 else { return [] }
        let m = Array(d[0..<4])
        if m == [0x0A, 0x0D, 0x0D, 0x0A] { return pcapng(d, limit: limit) }
        return classic(d, limit: limit)
    }

    // pcap classique
    private static func classic(_ d: [UInt8], limit: Int) -> [Frame] {
        guard d.count >= 24 else { return [] }
        let m = Array(d[0..<4])
        let le: Bool
        if m == [0xD4, 0xC3, 0xB2, 0xA1] || m == [0x4D, 0x3C, 0xB2, 0xA1] { le = true }
        else if m == [0xA1, 0xB2, 0xC3, 0xD4] || m == [0xA1, 0xB2, 0x3C, 0x4D] { le = false }
        else { return [] }
        func u32(_ o: Int) -> UInt32 { le ? (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << ($1 * 8) } : (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << ((3 - $1) * 8) } }
        let linktype = u32(20)
        var out: [Frame] = [], i = 24
        while i + 16 <= d.count, out.count < limit {
            let incl = Int(u32(i + 8))
            let start = i + 16
            guard incl >= 0, start + incl <= d.count else { break }
            out.append(Frame(linktype: linktype, bytes: Array(d[start..<start + incl])))
            i = start + incl
        }
        return out
    }

    // pcapng : on lit les Interface Description Blocks (type 1) pour le linktype et les Enhanced Packet Blocks (type 6).
    private static func pcapng(_ d: [UInt8], limit: Int) -> [Frame] {
        func u32le(_ o: Int) -> UInt32? { o + 4 <= d.count ? (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << ($1 * 8) } : nil }
        var out: [Frame] = [], i = 0, linktype: UInt32 = 127
        while i + 12 <= d.count, out.count < limit {
            guard let type = u32le(i), let len = u32le(i + 4).map(Int.init), len >= 12, i + len <= d.count else { break }
            switch type {
            case 1: if let lt = u32le(i + 8) { linktype = lt & 0xFFFF }                 // IDB
            case 6:                                                                      // EPB
                if let cap = u32le(i + 20), i + 28 + Int(cap) <= d.count {
                    out.append(Frame(linktype: linktype, bytes: Array(d[(i + 28)..<(i + 28 + Int(cap))])))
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
        case 127, 163:
            guard f.bytes.count >= 4 else { return nil }
            let len = Int(f.bytes[2]) | Int(f.bytes[3]) << 8     // it_len (LE)
            guard len >= 8, len <= f.bytes.count else { return nil }
            return f.bytes[len...]
        case 105: return f.bytes[...]
        default: return nil                                      // Ethernet, etc. : non 802.11
        }
    }
}
