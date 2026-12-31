import Foundation

/// Fichier « .gz », lisible par tous les ordinateurs.
public enum Gzip {
    #if canImport(Darwin)
    public static func packed(_ d: Data) throws -> Data {
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
        // Chez Apple, « zlib » veut dire la compression seule, sans en-tête : ce qu'attend un fichier gz.
        out.append(try (d as NSData).compressed(using: .zlib) as Data)
        for v in [checksum(d), UInt32(truncatingIfNeeded: d.count)] { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        return out
    }
    #endif
    /// Somme de contrôle CRC-32.
    static func checksum(_ d: Data) -> UInt32 {
        let table = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
        return d.withUnsafeBytes { bytes in ~bytes.reduce(~UInt32(0)) { c, b in table[Int((c ^ UInt32(b)) & 255)] ^ (c >> 8) } }
    }
}
