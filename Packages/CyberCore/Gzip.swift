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
        var table: [UInt32] = []
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { let half = c >> 1; c = c & 1 == 1 ? half ^ 0xEDB8_8320 : half }
            table.append(c)
        }
        var sum = UInt32.max
        d.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for b in bytes { let k = Int((sum ^ UInt32(b)) & 255); sum = table[k] ^ (sum >> 8) }
        }
        return ~sum
    }
}
