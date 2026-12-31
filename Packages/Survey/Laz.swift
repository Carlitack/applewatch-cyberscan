import Foundation

/// Nuage de points LAZ : le LAS des géomètres, compressé sans perte.
///
/// Méthode de LASzip (Martin Isenburg, licence Apache 2.0), réécrite pour le seul cas utile ici :
/// LAS 1.2, points en couleur (format 2), un seul retour, par paquets de 50 000 points.
enum Laz {
    static let chunk = 50_000

    /// `points` au millimètre, z vers le haut. `head` est l'en-tête LAS de 227 octets, sans bloc supplémentaire.
    static func data(_ points: [SIMD3<Int32>], _ colours: [SIMD4<UInt8>], head: Data) -> Data {
        var d = head
        let body = 34 + 6 * 2, start = head.count + 54 + body
        // Le format de point porte son bit de compression ; un bloc décrit la méthode.
        d.replaceSubrange(96..<100, with: bytes(UInt32(start))); d.replaceSubrange(100..<104, with: bytes(UInt32(1))); d[104] |= 0x80
        d.append(UInt16(0)); d.append(padded("laszip encoded", 16)); d.append(UInt16(22204)); d.append(UInt16(body)); d.append(padded("laszip", 32))
        d.append(UInt16(2)); d.append(UInt16(0)); d.append(contentsOf: [2, 2]); d.append(UInt16(0)); d.append(UInt32(0)); d.append(UInt32(chunk)); d.append(Int64(-1)); d.append(Int64(-1))
        d.append(UInt16(2))
        for (kind, size) in [(6, 20), (8, 6)] { d.append(UInt16(kind)); d.append(UInt16(size)); d.append(UInt16(2)) }

        let table = d.count
        d.append(Int64(0))
        var sizes: [Int32] = [], first = 0
        while first < points.count {
            let end = min(first + chunk, points.count), piece = compress(points[first..<end], colours[first..<end])
            d.append(piece); sizes.append(Int32(piece.count)); first = end
        }
        d.replaceSubrange(table..<table + 8, with: bytes(Int64(d.count)))
        d.append(UInt32(0)); d.append(UInt32(sizes.count))
        if !sizes.isEmpty {
            var coder = Coder(), whole = Whole(contexts: 2), last: Int32 = 0
            for s in sizes { whole.write(last, s, 1, &coder); last = s }
            d.append(contentsOf: coder.finish())
        }
        return d
    }

    /// Un point LAS, format 2. Intensité ; un seul retour ; non classé ; angle, note, source ; couleur sur 16 bits.
    static func plain(_ p: SIMD3<Int32>, _ c: SIMD4<UInt8>, into d: inout Data) {
        for k in 0..<3 { d.append(p[k]) }
        d.append(UInt16(0)); d.append(contentsOf: [0b1001, 1, 0, 0]); d.append(UInt16(0))
        for k in 0..<3 { d.append(UInt16(c[k]) * 257) }
    }

    private static func bytes<T: FixedWidthInteger>(_ v: T) -> Data { var d = Data(); d.append(v); return d }
    private static func padded(_ s: String, _ n: Int) -> Data { var d = Data(s.utf8); d.append(Data(repeating: 0, count: n - d.count)); return d }

    // MARK: Un paquet de points

    private static func compress(_ points: ArraySlice<SIMD3<Int32>>, _ colours: ArraySlice<SIMD4<UInt8>>) -> Data {
        var out = Data()
        guard var p = points.first, var c = colours.first else { return out }
        plain(p, c, into: &out)
        var coder = Coder(), changed = Model(64), x = Whole(contexts: 2), y = Whole(contexts: 22), z = Whole(contexts: 20)
        var across = Median(), along = Median(), height: Int32 = 0
        var used = Model(128), shades = (0..<6).map { _ in Model(256) }
        for (q, e) in zip(points.dropFirst(), colours.dropFirst()) {
            // Rien d'autre que la place et la couleur ne change d'un point à l'autre.
            coder.write(0, &changed)
            let dx = q.x &- p.x, dy = q.y &- p.y
            x.write(across.middle, dx, 1, &coder); across.add(dx)
            y.write(along.middle, dy, 1 + (x.size < 20 ? x.size & ~1 : 20), &coder); along.add(dy)
            let k = (x.size + y.size) / 2
            z.write(height, q.z, 1 + (k < 18 ? k & ~1 : 18), &coder); height = q.z
            p = q
            shade(c, e, &used, &shades, &coder)
            c = e
        }
        out.append(contentsOf: coder.finish())
        return out
    }

    /// Les deux octets d'une couleur 16 bits sont égaux ici (valeur × 257) : le bas et le haut suivent le même calcul.
    private static func shade(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>, _ used: inout Model, _ shades: inout [Model], _ coder: inout Coder) {
        let r = a.x != b.x, g = a.y != b.y, l = a.z != b.z, tinted = b.x != b.y || b.x != b.z
        coder.write((r ? 3 : 0) | (g ? 12 : 0) | (l ? 48 : 0) | (tinted ? 64 : 0), &used)
        func byte(_ v: Int) -> Int { v & 255 }
        func held(_ v: Int) -> Int { min(max(v, 0), 255) }
        let red = Int(b.x) - Int(a.x)
        if r { coder.write(byte(red), &shades[0]); coder.write(byte(red), &shades[1]) }
        guard tinted else { return }
        let green = byte(Int(b.y) - held(red + Int(a.y))), blue = byte(Int(b.z) - held((red + Int(b.y) - Int(a.y)) / 2 + Int(a.z)))
        if g { coder.write(green, &shades[2]) }
        if l { coder.write(blue, &shades[4]) }
        if g { coder.write(green, &shades[3]) }
        if l { coder.write(blue, &shades[5]) }
    }

    // MARK: Codage arithmétique adaptatif

    /// Fréquences des symboles déjà vus.
    struct Model {
        fileprivate var starts: [UInt32], counts: [UInt32], total: UInt32 = 0, cycle: UInt32, left: UInt32 = 0
        init(_ n: Int) {
            starts = Array(repeating: 0, count: n); counts = Array(repeating: 1, count: n); cycle = UInt32(n)
            update()
            cycle = UInt32(n + 6) >> 1; left = cycle
        }
        fileprivate mutating func saw(_ s: Int) { counts[s] += 1; left -= 1; if left == 0 { update() } }
        private mutating func update() {
            total += cycle
            if total > 1 << 15 { total = 0; for i in counts.indices { counts[i] = (counts[i] + 1) >> 1; total += counts[i] } }
            let scale = 0x8000_0000 / total
            var sum: UInt32 = 0
            for i in counts.indices { starts[i] = (scale &* sum) >> 16; sum += counts[i] }
            cycle = min((5 * cycle) >> 2, UInt32(counts.count + 6) << 3); left = cycle
        }
    }
    fileprivate struct Bit {
        var zeros: UInt32 = 1, total: UInt32 = 2, share: UInt32 = 1 << 12, cycle: UInt32 = 4, left: UInt32 = 4
        mutating func saw(_ one: Bool) {
            if !one { zeros += 1 }
            left -= 1
            guard left == 0 else { return }
            total += cycle
            if total > 1 << 13 { total = (total + 1) >> 1; zeros = (zeros + 1) >> 1; if zeros == total { total += 1 } }
            share = (zeros &* (0x8000_0000 / total)) >> 18
            cycle = min((5 * cycle) >> 2, 64); left = cycle
        }
    }

    struct Coder {
        private var out: [UInt8] = [], base: UInt32 = 0, length: UInt32 = .max
        private mutating func move(_ by: UInt32) {
            let (sum, over) = base.addingReportingOverflow(by)
            base = sum
            guard over else { return }
            var i = out.count - 1
            while out[i] == 255 { out[i] = 0; i -= 1 }
            out[i] += 1
        }
        private mutating func settle() { while length < 1 << 24 { out.append(UInt8(base >> 24)); base <<= 8; length <<= 8 } }
        mutating func write(_ s: Int, _ m: inout Model) {
            if s == m.starts.count - 1 {
                let x = m.starts[s] &* (length >> 15)
                move(x); length -= x
            } else {
                length >>= 15
                let x = m.starts[s] &* length
                move(x); length = m.starts[s + 1] &* length - x
            }
            settle(); m.saw(s)
        }
        fileprivate mutating func write(_ one: Bool, _ m: inout Bit) {
            let x = m.share &* (length >> 13)
            if one { move(x); length -= x } else { length = x }
            settle(); m.saw(one)
        }
        /// Bits sans modèle, les seize du bas d'abord quand il y en a plus de dix-neuf.
        mutating func write(raw v: UInt32, bits: Int) {
            var v = v, bits = bits
            if bits > 19 { length >>= 16; move((v & 0xFFFF) &* length); settle(); v >>= 16; bits -= 16 }
            length >>= UInt32(bits); move(v &* length); settle()
        }
        mutating func finish() -> [UInt8] {
            let long = length > 2 << 24
            move(long ? 1 << 24 : 1 << 23); length = long ? 1 << 23 : 1 << 15
            settle()
            return out + (long ? [0, 0, 0] : [0, 0])
        }
    }

    /// Entier codé par son écart à une prédiction : sa taille, puis sa valeur.
    struct Whole {
        private var sizes: [Model], values: [Model?] = Array(repeating: nil, count: 33), one = Bit()
        private(set) var size = 0
        init(contexts: Int) { sizes = Array(repeating: Model(33), count: contexts) }
        mutating func write(_ guess: Int32, _ real: Int32, _ context: Int, _ coder: inout Coder) {
            let gap = real &- guess
            size = 32 - (gap <= 0 ? UInt32(bitPattern: 0 &- gap) : UInt32(bitPattern: gap - 1)).leadingZeroBitCount
            coder.write(size, &sizes[context])
            if size == 0 { coder.write(gap == 1, &one); return }
            guard size < 32 else { return }
            let v = UInt32(bitPattern: gap >= 0 ? gap - 1 : gap &+ Int32(bitPattern: (1 << UInt32(size)) - 1)), low = max(size - 8, 0)
            var m = values[size] ?? Model(1 << min(size, 8))
            values[size] = nil
            coder.write(Int(v >> UInt32(low)), &m)
            values[size] = m
            if low > 0 { coder.write(raw: v & ((1 << UInt32(low)) - 1), bits: low) }
        }
    }

    /// Médiane des derniers écarts, sur cinq valeurs triées.
    private struct Median {
        private var v: (Int32, Int32, Int32, Int32, Int32) = (0, 0, 0, 0, 0), high = true
        var middle: Int32 { v.2 }
        mutating func add(_ n: Int32) {
            if high {
                if n < v.2 {
                    v.4 = v.3; v.3 = v.2
                    if n < v.0 { v.2 = v.1; v.1 = v.0; v.0 = n } else if n < v.1 { v.2 = v.1; v.1 = n } else { v.2 = n }
                } else {
                    if n < v.3 { v.4 = v.3; v.3 = n } else { v.4 = n }
                    high = false
                }
            } else if v.2 < n {
                v.0 = v.1; v.1 = v.2
                if v.4 < n { v.2 = v.3; v.3 = v.4; v.4 = n } else if v.3 < n { v.2 = v.3; v.3 = n } else { v.2 = n }
            } else {
                if v.1 < n { v.0 = v.1; v.1 = n } else { v.0 = n }
                high = true
            }
        }
    }
}
