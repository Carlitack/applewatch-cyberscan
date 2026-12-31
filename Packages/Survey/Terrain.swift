import Foundation

/// Un tas, un trou, un bout de jardin : la surface vue du dessus, carreau par carreau. Volume, pente et courbes de niveau en viennent.
public struct Terrain: Sendable {
    /// À quoi le volume est comparé.
    public enum Base: String, CaseIterable, Sendable, Identifiable {
        case edge, level
        public var id: String { rawValue }
        public var title: String { switch self { case .edge: "Suit le bord"; case .level: "Sol plat" } }
        public var detail: String { switch self { case .edge: "Un plan posé sur le tour de la zone, même en pente"; case .level: "Un sol à l'horizontale, à la hauteur moyenne du tour" } }
    }
    public struct Heap: Sendable, Equatable {
        /// Au-dessus de la base, en dessous, et marge, en mètres cubes.
        public var above: Double, below: Double, margin: Double
        /// Surface au sol, plus grande hauteur et plus grande profondeur.
        public var area: Double, highest: Double, deepest: Double
        /// Ce qui dépasse le plus, du tas ou du trou.
        public var isHole: Bool { below > above }
        public var main: Double { max(above, below) }
        /// En dessous de la marge, le volume ne veut rien dire.
        public var isSure: Bool { main > margin }
        public var text: String { main < 0.1 ? Units.number(main * 1000, 0) + " L" : Units.number(main, 2) + " m³" }
        public var marginText: String { "± " + (main < 0.1 ? Units.number((margin * 1000).rounded(.up), 0) + " L" : Units.number((margin * 100).rounded(.up) / 100, 2) + " m³") }
    }
    public struct Slope: Sendable, Equatable {
        /// Mètres de descente pour cent mètres à plat, et angle en degrés.
        public var percent: Double, degrees: Double
        /// Vers où l'eau coule, dans le plan du scan.
        public var way: V2
    }
    public struct Contour: Sendable, Equatable {
        /// Au-dessus du point le plus bas.
        public var height: Double, isClosed: Bool, line: [V2]
    }

    /// Coin de la grille, taille d'un carreau, et leur nombre. Vue du dessus : x vers la droite, z vers le bas.
    public let low: V2, side: Double, columns: Int, rows: Int
    /// Hauteur au milieu de chaque carreau, en mètres dans le scan. Sans valeur hors de la zone.
    public let heights: [Float]
    /// Part de la zone que le scan n'avait pas vue, comblée d'après ses bords.
    public let filled: Double
    /// Tour de la zone.
    public let outline: [V2]
    /// Point le plus bas : la hauteur zéro des courbes.
    public let lowest: Double, highest: Double
    private let guessed: [Bool], edge: [Int]

    /// `outline` : coins touchés sur le scan, dans l'ordre. Vide : tout le scan. Rien si la zone est trop petite ou sans sol visible.
    public init?(_ s: Skin, outline corners: [V3] = [], side want: Double? = nil) {
        let ring = corners.map { V2($0.x, $0.z) }, b = s.bounds
        guard !s.isEmpty, ring.isEmpty || (ring.count > 2 && abs(Polygon.signedArea(ring)) > 0.01) else { return nil }
        let from = ring.isEmpty ? V2(Double(b.min.x), Double(b.min.z)) : ring.reduce(ring[0], pointwiseMin), to = ring.isEmpty ? V2(Double(b.max.x), Double(b.max.z)) : ring.reduce(ring[0], pointwiseMax), size = to - from
        let side = want ?? min(0.5, max(0.02, size.max() / 300)), w = Int(size.x / side) + 1, h = Int(size.y / side) + 1
        guard w > 3, h > 3, w * h < 4_000_000 else { return nil }
        func middle(_ i: Int) -> V2 { from + V2(Double(i % w) + 0.5, Double(i / w) + 0.5) * side }

        // La surface la plus haute tournée vers le ciel. Un plafond, vu d'en dessous, ne compte pas.
        var top = [Float](repeating: -.infinity, count: w * h)
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let p = s.positions[Int(s.triangles[i])], q = s.positions[Int(s.triangles[i + 1])], r = s.positions[Int(s.triangles[i + 2])], n = crossed(q - p, r - p)
            guard n.y > 0.17 * length(n), n.y > 0 else { continue }
            func grid(_ v: F3) -> SIMD2<Double> { (V2(Double(v.x), Double(v.z)) - from) / side - 0.5 }
            let a = grid(p), b = grid(q), c = grid(r), x0 = max(0, Int(min(a.x, b.x, c.x).rounded(.up))), x1 = min(w - 1, Int(max(a.x, b.x, c.x).rounded(.down))), y0 = max(0, Int(min(a.y, b.y, c.y).rounded(.up))), y1 = min(h - 1, Int(max(a.y, b.y, c.y).rounded(.down)))
            let whole = cross(b - a, c - a)
            guard x0 <= x1, y0 <= y1, abs(whole) > 1e-12 else { continue }
            for y in y0...y1 { for x in x0...x1 {
                let o = V2(Double(x), Double(y)) - a, u = cross(o, c - a) / whole, v = cross(b - a, o) / whole
                guard u >= -1e-9, v >= -1e-9, u + v <= 1 + 1e-9 else { continue }
                let t = p.y + (q.y - p.y) * Float(u) + (r.y - p.y) * Float(v)
                if t > top[y * w + x] { top[y * w + x] = t }
            } }
        }

        let isSeen = top.map { $0 > -.infinity }
        var isIn = ring.isEmpty ? isSeen : (0..<w * h).map { Polygon.contains(ring, middle($0)) }
        if ring.isEmpty {
            // Un petit trou au milieu fait partie de la zone ; ce qui touche le dehors, non.
            var outside = [Bool](repeating: false, count: w * h), queue = (0..<w * h).filter { !isIn[$0] && ($0 % w == 0 || $0 % w == w - 1 || $0 / w == 0 || $0 / w == h - 1) }
            for i in queue { outside[i] = true }
            while let i = queue.popLast() { for j in Self.near(i, w, h) where !isIn[j] && !outside[j] { outside[j] = true; queue.append(j) } }
            isIn = outside.map { !$0 }
        }
        let zone = (0..<w * h).filter { isIn[$0] }, bare = zone.filter { !isSeen[$0] }
        guard zone.count > 9, zone.count - bare.count > zone.count / 3 else { return nil }
        Self.fill(&top, bare, isSeen, isIn, w, h)
        let known = zone.filter { top[$0] > -.infinity }
        for i in 0..<w * h where !isIn[i] { top[i] = .nan }
        low = from; self.side = side; columns = w; rows = h; heights = top
        filled = Double(bare.count) / Double(zone.count)
        var gaps = [Bool](repeating: false, count: w * h)
        for i in bare { gaps[i] = true }
        guessed = gaps
        edge = known.filter { i in isSeen[i] && (i % w == 0 || i % w == w - 1 || i / w == 0 || i / w == h - 1 || Self.near(i, w, h).contains { !isIn[$0] }) }
        lowest = known.map { Double(top[$0]) }.min() ?? 0
        highest = known.map { Double(top[$0]) }.max() ?? 0
        outline = ring.isEmpty ? [from, V2(to.x, from.y), to, V2(from.x, to.y)] : ring
    }
    private static func near(_ i: Int, _ w: Int, _ h: Int) -> [Int] {
        var out: [Int] = []
        if i % w > 0 { out.append(i - 1) }
        if i % w < w - 1 { out.append(i + 1) }
        if i / w > 0 { out.append(i - w) }
        if i / w < h - 1 { out.append(i + w) }
        return out
    }
    /// Comble les trous comme une toile tendue entre leurs bords.
    private static func fill(_ top: inout [Float], _ bare: [Int], _ isSeen: [Bool], _ isIn: [Bool], _ w: Int, _ h: Int) {
        guard !bare.isEmpty else { return }
        // Du bord vers le milieu, puis des passes qui lissent.
        var isKnown = isSeen, ring = bare, order: [Int] = []
        while !ring.isEmpty {
            let now = ring.filter { near($0, w, h).contains { isKnown[$0] && isIn[$0] } }
            guard !now.isEmpty else { break }
            for i in now { let v = near(i, w, h).filter { isKnown[$0] && isIn[$0] }.map { top[$0] }; top[i] = v.reduce(0, +) / Float(v.count) }
            for i in now { isKnown[i] = true }
            order += now
            ring = ring.filter { !isKnown[$0] }
        }
        for _ in 0..<min(400, order.count) { for i in order { let v = near(i, w, h).filter { isKnown[$0] && isIn[$0] }; top[i] = v.reduce(Float(0)) { $0 + top[$1] } / Float(v.count) } }
    }

    /// Milieu d'un carreau.
    public func point(_ i: Int) -> V3 { V3(low.x + (Double(i % columns) + 0.5) * side, Double(heights[i]), low.y + (Double(i / columns) + 0.5) * side) }
    private var zone: [Int] { heights.indices.filter { heights[$0].isFinite } }
    public var area: Double { Double(zone.count) * side * side }

    /// Plan y = a·x + b·z + c. `isFirm` : un point loin des autres ne tire pas.
    private func plane(_ list: [Int], isFirm: Bool) -> (a: Double, b: Double, c: Double, spread: Double)? {
        guard list.count > 2 else { return nil }
        let p = list.map(point), m = p.reduce(V3.zero, +) / Double(p.count)
        var a = 0.0, b = 0.0, c = m.y, spread = 0.0
        for round in 0..<(isFirm ? 12 : 1) {
            let gaps = p.map { $0.y - (a * ($0.x - m.x) + b * ($0.z - m.z) + c) }
            spread = gaps.map(abs).sorted()[gaps.count / 2]
            let width = max(0.01, spread * 4)
            var n = [Double](repeating: 0, count: 9), r = [0.0, 0, 0]
            for (q, g) in zip(p, gaps) {
                let t = g / width, k = round == 0 ? 1 : abs(t) < 1 ? pow(1 - t * t, 2) : 0, j = [q.x - m.x, q.z - m.z, 1]
                for x in 0..<3 { r[x] += k * j[x] * q.y; for y in 0..<3 { n[x * 3 + y] += k * j[x] * j[y] } }
            }
            // Un tour tout en longueur ne dit rien de la pente en travers : presque à plat, faute de mieux.
            n[0] += 1e-4; n[4] += 1e-4
            guard let v = Painter.solve(n, r) else { break }
            (a, b, c) = (v[0], v[1], v[2])
        }
        return (a, b, c - a * m.x - b * m.z, spread)
    }

    public func heap(_ base: Base) -> Heap {
        let list = zone
        var a = 0.0, b = 0.0, c = 0.0, spread = 0.0
        switch base {
        case .edge: if let p = plane(edge, isFirm: true) { (a, b, c, spread) = p }
        case .level:
            let y = edge.map { Double(heights[$0]) }.sorted()
            guard !y.isEmpty else { break }
            c = y.reduce(0, +) / Double(y.count); spread = y.map { abs($0 - c) }.sorted()[y.count / 2]
        }
        var above = 0.0, below = 0.0, most = 0.0, least = 0.0, invented = 0.0
        for i in list {
            let p = point(i), d = p.y - (a * p.x + b * p.z + c)
            if d > 0 { above += d } else { below -= d }
            if guessed[i] { invented += abs(d) }
            most = max(most, d); least = min(least, d)
        }
        // Deux centimètres sur toute la zone, le défaut du tour, et un tiers de ce qui a été comblé.
        let cell = side * side, whole = Double(list.count) * cell, flat = whole * (0.02 * 0.02 + spread * spread).squareRoot(), holes = invented * cell / 3
        return Heap(above: above * cell, below: below * cell, margin: (flat * flat + holes * holes).squareRoot(), area: whole, highest: most, deepest: -least)
    }

    /// Pente d'ensemble de la zone.
    public var slope: Slope? {
        guard let p = plane(zone, isFirm: false) else { return nil }
        let t = (p.a * p.a + p.b * p.b).squareRoot()
        return Slope(percent: t * 100, degrees: atan(t) * 180 / .pi, way: t > 1e-9 ? V2(-p.a, -p.b) / t : .zero)
    }

    // MARK: Courbes de niveau

    /// Écart entre deux courbes qui en donne entre cinq et douze.
    public var interval: Double {
        let range = highest - lowest
        return [0.01, 0.02, 0.05, 0.1, 0.2, 0.25, 0.5, 1, 2, 5, 10].first { range / $0 <= 12 } ?? 20
    }
    public func contours(every step: Double) -> [Contour] {
        guard step > 0, (highest - lowest) / step < 500 else { return [] }
        let h = smoothed, w = columns
        var out: [Contour] = []
        var level = step
        while level < highest - lowest {
            // Une hauteur exactement sur la courbe ne serait d'aucun côté.
            let t = Float(lowest + level) + 1e-6
            // Chaque arête coupée relie deux carrés : on suit la courbe de l'un à l'autre. Arête horizontale 2i, verticale 2i+1.
            var links: [Int: [Int]] = [:]
            func spot(_ e: Int) -> V2 {
                let i = e / 2, j = e % 2 == 0 ? i + 1 : i + w, k = Double((t - h[i]) / (h[j] - h[i])), x = Double(i % w) + 0.5, y = Double(i / w) + 0.5
                return low + (e % 2 == 0 ? V2(x + k, y) : V2(x, y + k)) * side
            }
            for y in 0..<rows - 1 { for x in 0..<w - 1 {
                let i = y * w + x, a = h[i], b = h[i + 1], c = h[i + w + 1], d = h[i + w]
                guard a.isFinite, b.isFinite, c.isFinite, d.isFinite else { continue }
                var cut: [Int] = []
                if (a > t) != (b > t) { cut.append(2 * i) }
                if (b > t) != (c > t) { cut.append(2 * (i + 1) + 1) }
                if (c > t) != (d > t) { cut.append(2 * (i + w)) }
                if (d > t) != (a > t) { cut.append(2 * i + 1) }
                func tie(_ p: Int, _ q: Int) { links[p, default: []].append(q); links[q, default: []].append(p) }
                if cut.count == 2 { tie(cut[0], cut[1]) }
                // Un col : le milieu dit quels côtés vont ensemble.
                else if cut.count == 4 { if ((a + b + c + d) / 4 > t) == (a > t) { tie(cut[0], cut[1]); tie(cut[2], cut[3]) } else { tie(cut[0], cut[3]); tie(cut[1], cut[2]) } }
            } }
            var used: Set<Int> = []
            // Les courbes ouvertes d'abord, par un bout ; ensuite celles qui se referment.
            for start in links.keys.filter({ links[$0]?.count == 1 }).sorted() + links.keys.sorted() where !used.contains(start) {
                var chain = [start], at = start
                used.insert(start)
                while let next = links[at]?.first(where: { !used.contains($0) }) { chain.append(next); used.insert(next); at = next }
                let isClosed = chain.count > 2 && links[at]?.contains(start) == true, line = chain.map(spot)
                // Quelques carreaux de tour : du grain, pas du relief.
                guard zip(line, line.dropFirst()).reduce(0.0, { $0 + norm($1.1 - $1.0) }) > side * 6 else { continue }
                out.append(Contour(height: level, isClosed: isClosed, line: line))
            }
            level += step
        }
        return out
    }
    /// Adouci sur trois carreaux : sinon, les courbes suivent le grain du scan.
    private var smoothed: [Float] {
        var h = heights
        let w = columns
        for _ in 0..<2 {
            let old = h
            for i in old.indices where old[i].isFinite {
                var sum = old[i] * 4, k: Float = 4
                for j in Self.near(i, w, rows) where old[j].isFinite { sum += old[j] * 2; k += 2 }
                h[i] = sum / k
            }
        }
        return h
    }

    // MARK: Image et fichiers

    /// Vue du dessus, rouge, vert, bleu et transparence : plus c'est clair, plus c'est haut, avec l'ombre du relief.
    public var picture: [UInt8] {
        let h = smoothed, w = columns, range = Float(max(highest - lowest, 0.01))
        var out = [UInt8](repeating: 0, count: w * rows * 4)
        for i in h.indices where h[i].isFinite {
            let k = max(0, min(1, (h[i] - Float(lowest)) / range))
            func at(_ x: Int, _ y: Int) -> Float { let c = i % w + x, r = i / w + y; guard c >= 0, r >= 0, c < w, r < rows, h[r * w + c].isFinite else { return h[i] }; return h[r * w + c] }
            // Lumière venue du haut à gauche, comme sur une carte.
            let dx = (at(1, 0) - at(-1, 0)) / Float(2 * side), dy = (at(0, 1) - at(0, -1)) / Float(2 * side), n = F3(-dx, 1, -dy), light = max(0, dotted(n, F3(-0.5, 0.7071, -0.5)) / length(n)), shade = 0.62 + 0.38 * min(1, light / 0.7071)
            let c = F3(70, 132, 142) + (F3(242, 249, 240) - F3(70, 132, 142)) * k
            for j in 0..<3 { out[i * 4 + j] = UInt8(max(0, min(255, c[j] * shade))) }
            out[i * 4 + 3] = 255
        }
        return out
    }

    /// Courbes et tour de la zone, au format DXF R12, à leur vraie hauteur. L'unité est le mètre.
    public func dxf(every step: Double) -> String {
        var out = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n0\nENDSEC\n0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n70\n3\n"
        for (name, color) in [("COURBES", 7), ("COTES", 2), ("ZONE", 1)] { out += "0\nLAYER\n2\n\(name)\n70\n0\n62\n\(color)\n6\nCONTINUOUS\n" }
        out += "0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        func n(_ v: Double) -> String { String(format: "%.4f", v) }
        func line(_ layer: String, _ p: [V2], _ z: Double, _ isClosed: Bool) {
            out += "0\nPOLYLINE\n8\n\(layer)\n66\n1\n10\n0.0\n20\n0.0\n30\n\(n(z))\n70\n\(isClosed ? 1 : 0)\n"
            for q in p { out += "0\nVERTEX\n8\n\(layer)\n10\n\(n(q.x))\n20\n\(n(-q.y))\n30\n\(n(z))\n" }
            out += "0\nSEQEND\n8\n\(layer)\n"
        }
        line("ZONE", outline, 0, true)
        for c in contours(every: step) {
            line("COURBES", c.line, c.height, c.isClosed)
            let p = c.line[c.line.count / 2]
            out += "0\nTEXT\n8\nCOTES\n10\n\(n(p.x))\n20\n\(n(-p.y))\n30\n\(n(c.height))\n40\n\(n(max(0.03, side * 4)))\n1\n\(Units.number(c.height, 2))\n"
        }
        return out + "0\nENDSEC\n0\nEOF\n"
    }
    /// Grille de hauteurs au format texte d'Esri, que lisent QGIS, Surfer et CloudCompare.
    public var asc: String {
        var out = "ncols \(columns)\nnrows \(rows)\nxllcorner \(String(format: "%.4f", low.x))\nyllcorner \(String(format: "%.4f", -(low.y + Double(rows) * side)))\ncellsize \(String(format: "%.4f", side))\nNODATA_value -9999\n"
        for y in 0..<rows { out += (0..<columns).map { let h = heights[y * columns + $0]; return h.isFinite ? String(format: "%.3f", Double(h) - lowest) : "-9999" }.joined(separator: " ") + "\n" }
        return out
    }
    /// Courbes sur la Terre (RFC 7946), si l'endroit du scan est connu.
    public func geojson(every step: Double, at g: Georeference) -> Data? {
        struct Shape: Encodable { var type = "LineString", coordinates: [[Double]] }
        struct Properties: Encodable { var height: Double }
        struct Feature: Encodable { var type = "Feature", geometry: Shape, properties: Properties }
        struct Collection: Encodable { var type = "FeatureCollection", features: [Feature] }
        let list = contours(every: step).map { c -> Feature in
            let p = (c.isClosed ? c.line + [c.line[0]] : c.line).map { q -> [Double] in let s = g.position(of: V3(q.x, lowest + c.height, q.y)); return [(s.longitude * 1e8).rounded() / 1e8, (s.latitude * 1e8).rounded() / 1e8] }
            return Feature(geometry: Shape(coordinates: p), properties: Properties(height: (c.height * 1000).rounded() / 1000))
        }
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? e.encode(Collection(features: list))
    }
}
