import Foundation

/// Nuage de points au format E57 (ASTM E2807), l'échange habituel entre scanners laser. Mètres, z vers le haut.
struct E57 {
    /// Chaque page de 1024 octets finit par 4 octets de contrôle : une adresse dans le fichier compte ces octets, une longueur non.
    private static let page = 1020
    private static func physical(_ logical: Int) -> Int { logical + logical / page * 4 }
    /// Somme de contrôle CRC-32C.
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0x82F6_3B78 ^ (c >> 1) : c >> 1 } }
    static func checksum(_ b: UnsafeRawBufferPointer) -> UInt32 { ~b.reduce(~UInt32(0)) { table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ ($0 >> 8) } }

    static func data(_ points: [F3], _ colours: [SIMD4<UInt8>], id: UUID = UUID(), name: String = "Scan 3D") -> Data {
        // Un paquet : 6 octets d'en-tête, 6 longueurs, puis chaque colonne d'affilée, le tout sous 64 Ko.
        let most = 4000, n = points.count, packets = (n + most - 1) / most
        var body = Data(), at = 48
        body.append(contentsOf: [1, 0, 0, 0, 0, 0, 0, 0])
        func size(_ k: Int) -> Int { (18 + k * 15 + 3) / 4 * 4 }
        let sizes = (0..<packets).map { size(min(most, n - $0 * most)) }, total = 32 + sizes.reduce(0, +) + 32
        body.reserveCapacity(total)
        for v in [total, physical(48 + 32), physical(48 + total - 32)] { body.append(UInt64(v)) }
        for p in 0..<packets {
            let r = (p * most)..<min(n, (p + 1) * most), start = body.count
            body.append(contentsOf: [1, 0]); body.append(UInt16(sizes[p] - 1)); body.append(UInt16(6))
            for k in 0..<6 { body.append(UInt16(r.count * (k < 3 ? 4 : 1))) }
            for k in 0..<3 { for i in r { body.append(points[i][k].bitPattern) } }
            for k in 0..<3 { for i in r { body.append(colours[i][k]) } }
            body.append(Data(repeating: 0, count: sizes[p] - (body.count - start)))
        }
        // Un index d'une seule ligne : le premier paquet.
        body.append(contentsOf: [0, 0]); body.append(UInt16(31)); body.append(UInt16(1)); body.append(Data(repeating: 0, count: 10))
        body.append(UInt64(0)); body.append(UInt64(physical(48 + 32)))
        at += body.count

        let low = points.reduce(points.first ?? .zero, pointwiseMin), high = points.reduce(points.first ?? .zero, pointwiseMax)
        func text(_ tag: String, _ s: String) -> String { "<\(tag) type=\"String\"><![CDATA[\(s.replacingOccurrences(of: "]]>", with: "]] >"))]]></\(tag)>" }
        func number(_ tag: String, _ v: Double) -> String { "<\(tag) type=\"Float\">\(v)</\(tag)>" }
        func whole(_ tag: String, _ v: Int) -> String { "<\(tag) type=\"Integer\">\(v)</\(tag)>" }
        var bounds = "", limits = "", fields = ""
        for (k, a) in ["X", "Y", "Z"].enumerated() {
            bounds += number(a.lowercased() + "Minimum", Double(low[k])) + number(a.lowercased() + "Maximum", Double(high[k]))
            fields += "<cartesian\(a) type=\"Float\" precision=\"single\"/>"
        }
        for c in ["Red", "Green", "Blue"] {
            limits += whole("color\(c)Minimum", 0) + whole("color\(c)Maximum", 255)
            fields += "<color\(c) type=\"Integer\" minimum=\"0\" maximum=\"255\"/>"
        }
        let xml = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <e57Root type="Structure" xmlns="http://www.astm.org/COMMIT/E57/2010-e57-v1.0">
        \(text("formatName", "ASTM E57 3D Imaging Data File"))\(text("guid", "{\(UUID())}"))\(whole("versionMajor", 1))\(whole("versionMinor", 0))\(text("e57LibraryVersion", "CYBER WATCH"))
        <data3D type="Vector" allowHeterogeneousChildren="1"><vectorChild type="Structure">
        \(text("guid", "{\(id)}"))\(text("name", name))
        <cartesianBounds type="Structure">\(bounds)</cartesianBounds><colorLimits type="Structure">\(limits)</colorLimits>
        <points type="CompressedVector" fileOffset="\(physical(48))" recordCount="\(n)"><prototype type="Structure">\(fields)</prototype><codecs type="Vector" allowHeterogeneousChildren="1"></codecs></points>
        </vectorChild></data3D>
        <images2D type="Vector" allowHeterogeneousChildren="1"></images2D>
        </e57Root>

        """.utf8)
        let length = at + xml.count, pages = (length + page - 1) / page
        var logical = Data("ASTM-E57".utf8)
        logical.append(UInt32(1)); logical.append(UInt32(0))
        for v in [pages * 1024, physical(at), xml.count, 1024] { logical.append(UInt64(v)) }
        logical.append(body); logical.append(xml); logical.append(Data(repeating: 0, count: pages * page - length))
        var out = Data(capacity: pages * 1024)
        logical.withUnsafeBytes { b in for p in 0..<pages {
            let part = UnsafeRawBufferPointer(rebasing: b[(p * page)..<((p + 1) * page)])
            out.append(contentsOf: part)
            // Le contrôle est rangé dans l'autre sens que le reste.
            out.append(checksum(part).byteSwapped)
        } }
        return out
    }
}
