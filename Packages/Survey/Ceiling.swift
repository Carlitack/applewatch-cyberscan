import Foundation

/// Hauteur sous plafond, carreau par carreau : plafond plat, en pente, sous escalier.
public struct Ceiling: Codable, Sendable, Equatable {
    /// Côté d'un carreau, en mètres, et hauteur sous laquelle un sol ne compte plus (article 4-1 du décret du 17 mars 1967).
    public static let cell = 0.1, limit = 1.8
    public var columns: Int, rows: Int
    /// Coin du premier carreau, dans le plan.
    public var origin: V2
    /// Millimètres au-dessus du sol, au centre du carreau. `unseen` : plafond pas vu.
    public var values: [Int16]
    public static let unseen = Int16.min

    var isValid: Bool { columns > 0 && rows > 0 && columns < 10_000 && rows < 10_000 && values.count == columns * rows }
    public subscript(column: Int, row: Int) -> Double? {
        let v = values[row * columns + column]
        return v == Self.unseen ? nil : Double(v) / 1000
    }

    // MARK: Mesure

    /// Un point vu par en dessous : place dans le plan, hauteur au-dessus du sol, pente de la surface en ce point.
    /// `image`, et d'où elle a été prise : dans le plan, et au-dessus du sol.
    struct Point { var at: V2, height: Double, slope: V2, image: Int32 = 0, eye = V2.zero, eyeHeight = Double.infinity }

    /// Collé à un plafond blanc, l'iPhone ne voit plus rien pour se repérer : il peut se croire 40 cm trop haut pendant deux secondes.
    /// Il « voit » alors à travers le plafond que les autres images ont relevé. Ces images-là sont écartées, avec leurs voisines.
    /// Au-dessus d'une étagère, rien de tel : le regard passe à côté d'elle.
    static func astray(_ points: [Point], _ low: V2, _ columns: Int, _ rows: Int) -> Set<Int32> {
        struct Tile { var image: Int32, cell: Int, sum: Double, n: Double, eye: V2, eyeHeight: Double; var height: Double { sum / n } }
        func cell(_ p: V2) -> Int? {
            let c = Int(((p.x - low.x) / Self.cell).rounded(.down)), r = Int(((p.y - low.y) / Self.cell).rounded(.down))
            return c >= 0 && r >= 0 && c < columns && r < rows ? r * columns + c : nil
        }
        func middle(_ k: Int) -> V2 { low + V2(Double(k % columns) + 0.5, Double(k / columns) + 0.5) * Self.cell }
        var tiles: [Tile] = [], last = [Int32](repeating: -1, count: columns * rows), place = last
        // Les points arrivent image par image.
        for p in points {
            guard p.height > 0.4, let k = cell(p.at) else { continue }
            let h = p.height + dotted(p.slope, middle(k) - p.at)
            if last[k] == p.image { tiles[Int(place[k])].sum += h; tiles[Int(place[k])].n += 1; continue }
            last[k] = p.image; place[k] = Int32(tiles.count)
            tiles.append(Tile(image: p.image, cell: k, sum: h, n: 1, eye: p.eye, eyeHeight: p.eyeHeight))
        }
        // La hauteur que le plus d'images donnent à chaque carreau, à 6 cm près.
        var all = [[Double]](repeating: [], count: columns * rows)
        for t in tiles { all[t.cell].append(t.height) }
        for k in all.indices { all[k].sort() }
        func votes(_ h: Double, _ k: Int) -> Int { all[k].count { abs($0 - h) < 0.06 } }
        let usual = all.indices.map { k -> (height: Double, votes: Int) in
            var best = (height: 0.0, votes: 0), i = 0
            for j in all[k].indices {
                while all[k][j] - all[k][i] > 0.12 { i += 1 }
                if j - i + 1 > best.votes { best = (all[k][(i + j) / 2], j - i + 1) }
            }
            return best
        }
        var seen: [Int32: (through: Int, all: Int)] = [:]
        for t in tiles {
            seen[t.image, default: (0, 0)].all += 1
            let u = usual[t.cell], h = t.height
            guard u.votes >= 3, h - u.height > 0.15, t.eyeHeight < u.height - 0.1, votes(h, t.cell) < u.votes else { continue }
            // Là où le regard traverse cette hauteur, y a-t-il la même surface ?
            let to = middle(t.cell), at = to + (t.eye - to) * ((h - u.height) / (h - t.eyeHeight))
            guard let q = cell(at), usual[q].votes >= 3, abs(usual[q].height - u.height) < 0.1 + norm(at - to) else { continue }
            seen[t.image]!.through += 1
        }
        let wrong = seen.filter { $0.value.through >= 8 && $0.value.through * 2 > $0.value.all }.keys
        return Set(wrong.flatMap { [$0 - 2, $0 - 1, $0, $0 + 1, $0 + 2] })
    }

    /// Le plafond est la plus haute surface vue au-dessus de chaque carreau. Vide s'il est à peine vu.
    static func measure(_ points: [Point], outline: [V2]) -> Ceiling? {
        guard let f = outline.first else { return nil }
        let low = outline.reduce(f, pointwiseMin), size = outline.reduce(f, pointwiseMax) - low
        let columns = Int((size.x / cell).rounded(.up)), rows = Int((size.y / cell).rounded(.up))
        guard columns > 0, rows > 0, columns < 1000, rows < 1000 else { return nil }
        var heaps = [[Float]](repeating: [], count: columns * rows), most = [Float](repeating: 0, count: columns * rows)
        let astray = astray(points, low, columns, rows)
        for p in points where !astray.contains(p.image) {
            let g = (p.at - low) / cell, c = Int(g.x.rounded(.down)), r = Int(g.y.rounded(.down))
            guard g.x >= 0, g.y >= 0, c < columns, r < rows, p.height > 0.4 else { continue }
            // Ramené au centre du carreau par la pente du point : sous un rampant, 5 cm de côté font 5 cm de haut.
            let middle = low + V2(Double(c) + 0.5, Double(r) + 0.5) * cell
            heaps[r * columns + c].append(Float(p.height + dotted(p.slope, middle - p.at)))
            most[r * columns + c] = max(most[r * columns + c], Float(p.height))
        }
        var values = [Int16](repeating: unseen, count: columns * rows)
        for k in heaps.indices where heaps[k].count >= 6 {
            let h = heaps[k].sorted(by: >), need = max(5, h.count / 7)
            guard let top = h.indices.first(where: { $0 + need <= h.count && h[$0] - h[$0 + need - 1] < 0.06 }) else { continue }
            let layer = h.filter { abs($0 - h[top + need / 2]) < 0.05 }
            values[k] = Int16(max(400, min(32_000, (min(layer[layer.count / 2], most[k]) * 1000).rounded())))
        }
        var out = Ceiling(columns: columns, rows: rows, origin: low, values: values)
        out.forgetFurniture()
        return out.values.contains { $0 != unseen } ? out : nil
    }

    /// Le dessous d'une table ou d'une étagère n'est pas un plafond : sous 1,90 m, une surface ne compte que si elle rejoint sans marche le plafond du dessus.
    private mutating func forgetFurniture() {
        var group = [Int32](repeating: -1, count: values.count), high: [Bool] = []
        for start in values.indices where values[start] != Self.unseen && group[start] < 0 {
            let n = Int32(high.count)
            var stack = [start], top = false
            group[start] = n
            while let k = stack.popLast() {
                if values[k] > 1900 { top = true }
                let c = k % columns, r = k / columns
                for (x, y) in [(c - 1, r), (c + 1, r), (c, r - 1), (c, r + 1)] where x >= 0 && y >= 0 && x < columns && y < rows {
                    let j = y * columns + x
                    // Au plus 68° de pente d'un carreau au suivant.
                    if values[j] != Self.unseen, group[j] < 0, abs(Int(values[j]) - Int(values[k])) < 250 { group[j] = n; stack.append(j) }
                }
            }
            high.append(top)
        }
        for k in values.indices where group[k] >= 0 && !high[Int(group[k])] { values[k] = Self.unseen }
    }

    // MARK: Lecture

    /// Tout le rectangle, les trous prolongés depuis les carreaux voisins ; et ce qui a vraiment été vu.
    private func filled() -> [Double]? {
        var v = values.map { $0 == Self.unseen ? Double.nan : Double($0) / 1000 }, edge = v.indices.filter { !v[$0].isNaN }
        guard !edge.isEmpty else { return nil }
        while !edge.isEmpty {
            var next: [Int: (sum: Double, n: Double)] = [:]
            for k in edge {
                let c = k % columns, r = k / columns
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let x = c + dx, y = r + dy
                    guard x >= 0, y >= 0, x < columns, y < rows, v[y * columns + x].isNaN else { continue }
                    // La pente continue, sans passer sous 40 cm ni remonter.
                    let bx = c - dx * 3, by = r - dy * 3
                    var h = v[k]
                    if bx >= 0, by >= 0, bx < columns, by < rows, !v[by * columns + bx].isNaN { h += max(-0.15, min(0, (v[k] - v[by * columns + bx]) / 3)) }
                    next[y * columns + x, default: (0, 0)].sum += max(0.4, h); next[y * columns + x]!.n += 1
                }
            }
            for (k, s) in next { v[k] = s.sum / s.n }
            edge = Array(next.keys).sorted()
        }
        return v
    }

    /// Ce que le plafond change à la pièce.
    public struct Headroom: Sendable, Equatable {
        /// Sol sous 1,80 m, en mètres carrés, et sa marge : 3 cm de hauteur, et la moitié de ce que le plafond caché laisse deviner.
        public var low: Double, margin: Double
        /// Volume de la pièce et surface réelle du plafond, pentes comprises.
        public var volume: Double, surface: Double
        /// Du plus bas au plus haut, sans les 0,5 % extrêmes.
        public var lowest: Double, highest: Double
        /// Pente habituelle des parties inclinées, en degrés. Vide : plafond plat.
        public var slope: Double?
        /// Part du plafond vraiment vue.
        public var seen: Double
        /// Là où le plafond passe à 1,80 m, dans le plan : segments, deux points à la fois.
        public var line: [V2]
        /// Le plafond change vraiment les surfaces et le volume de la pièce.
        public var isSloped: Bool { slope != nil || low > 0.1 }
    }

    /// `outline` : contour de la pièce, `scale` : correction de hauteur venue d'une vraie mesure. Vide si moins de la moitié du plafond est vue.
    public func headroom(in outline: [V2], scale: Double = 1) -> Headroom? {
        guard isValid, let v = filled() else { return nil }
        func height(_ p: V2) -> Double { Self.read(v, columns, rows, (p - origin) / Self.cell) * scale }
        let parts = 4, step = Self.cell / Double(parts)
        var n = 0, seen = 0, low = [0, 0, 0], guessed = 0, sum = 0.0, surface = 0.0, heights: [Double] = [], slopes: [Double] = []
        /// Pente sur 40 cm. Elle doit être la même des deux côtés : une poutre ou un faux plafond fait une marche, pas une pente.
        func slant(_ k: Int, _ i: Int, _ count: Int, _ stride: Int) -> Double {
            let back = min(2, i), ahead = min(2, count - 1 - i)
            guard back + ahead > 0 else { return 0 }
            let all = (v[k + ahead * stride] - v[k - back * stride]) / (Double(back + ahead) * Self.cell)
            guard back > 0, ahead > 0 else { return all }
            let before = (v[k] - v[k - back * stride]) / (Double(back) * Self.cell), after = (v[k + ahead * stride] - v[k]) / (Double(ahead) * Self.cell)
            return abs(after - before) < 0.1 + 0.5 * abs(all) ? all : 0
        }
        for k in v.indices {
            let c = k % columns, r = k / columns, corner = origin + V2(Double(c), Double(r)) * Self.cell
            var inside = 0
            for i in 0..<(parts * parts) {
                let p = corner + V2(Double(i % parts) + 0.5, Double(i / parts) + 0.5) * step
                guard Polygon.contains(outline, p) else { continue }
                let h = height(p)
                inside += 1; sum += h
                if h < Self.limit { low[0] += 1; if values[k] == Self.unseen { guessed += 1 } }
                if h < Self.limit - Self.error { low[1] += 1 }
                if h < Self.limit + Self.error { low[2] += 1 }
            }
            guard inside > 0 else { continue }
            n += inside
            if values[k] != Self.unseen { seen += inside }
            if inside == parts * parts { heights.append(v[k] * scale) }
            let gx = slant(k, c, columns, 1), gy = slant(k, r, rows, columns)
            let g = (gx * gx + gy * gy).squareRoot(), isSlope = g > 0.12 && g < 3
            surface += Double(inside) * (isSlope ? (1 + g * g).squareRoot() : 1)
            if isSlope, values[k] != Self.unseen { slopes.append(g) }
        }
        guard !heights.isEmpty, Double(seen) / Double(n) >= 0.5 else { return nil }
        let tile = step * step, area = Double(n) * tile, whole = abs(Polygon.signedArea(outline)) / area
        slopes.sort(); heights.sort()
        let isSloped = Double(slopes.count) * Self.cell * Self.cell > max(0.3, 0.05 * area)
        return Headroom(low: Double(low[0]) * tile * whole, margin: Double(low[2] - low[1] + guessed) / 2 * tile * whole, volume: sum * tile * whole, surface: surface * tile * whole, lowest: heights[heights.count / 200], highest: heights[heights.count - 1 - heights.count / 200],
                        slope: isSloped ? atan(slopes[slopes.count / 2]) * 180 / .pi : nil, seen: Double(seen) / Double(n), line: Self.contour(v, columns, rows, Self.limit / scale).map { (origin + $0 * Self.cell, origin + $1 * Self.cell) }.filter { Polygon.contains(outline, ($0.0 + $0.1) / 2) }.flatMap { [$0.0, $0.1] })
    }
    /// Erreur de hauteur admise pour la marge.
    static let error = 0.03

    /// Hauteurs le long d'un mur, tous les 10 cm. `inward` : vers la pièce, où le plafond a été vu.
    func profile(from a: V2, to b: V2, inward: V2) -> [Double] {
        guard let v = filled() else { return [] }
        let n = max(1, Int((norm(b - a) / 0.1).rounded()))
        return (0..<n).map { i in
            let p = a + (b - a) * ((Double(i) + 0.5) / Double(n)) - origin
            let near = Self.read(v, columns, rows, (p + inward * 0.1) / Self.cell), far = Self.read(v, columns, rows, (p + inward * 0.3) / Self.cell)
            // Lu à 10 et 30 cm du mur, puis prolongé jusqu'à lui si le plafond y descend sans marche.
            return abs(far - near) < 0.5 ? near - (far - near) / 2 : near
        }
    }

    /// Le plafond en triangles, trois points à la fois : place dans le plan et hauteur au-dessus du sol. Vu d'en dessous.
    func sheet(in outline: [V2], scale: Double) -> [V3] {
        guard let v = filled() else { return [] }
        func point(_ c: Int, _ r: Int) -> V3 {
            let g = V2(Double(c), Double(r)), p = origin + g * Self.cell
            return V3(p.x, Self.read(v, columns, rows, g) * scale, p.y)
        }
        return v.indices.filter { Polygon.contains(outline, origin + V2(Double($0 % columns) + 0.5, Double($0 / columns) + 0.5) * Self.cell) }.flatMap { k -> [V3] in
            let c = k % columns, r = k / columns, a = point(c, r), b = point(c + 1, r), d = point(c, r + 1), e = point(c + 1, r + 1)
            return [a, b, e, a, e, d]
        }
    }

    /// Hauteur sous plafond en un point du plan.
    func reader(scale: Double) -> ((V2) -> Double)? {
        guard let v = filled() else { return nil }
        return { Self.read(v, columns, rows, ($0 - origin) / Self.cell) * scale }
    }

    /// Entre quatre centres de carreaux.
    private static func read(_ v: [Double], _ columns: Int, _ rows: Int, _ g: V2) -> Double {
        let x = min(max(g.x - 0.5, 0), Double(columns - 1)), y = min(max(g.y - 0.5, 0), Double(rows - 1)), c = min(Int(x), max(0, columns - 2)), r = min(Int(y), max(0, rows - 2))
        let c1 = min(c + 1, columns - 1), r1 = min(r + 1, rows - 1), s = x - Double(c), t = y - Double(r)
        let top = v[r * columns + c] * (1 - s) + v[r * columns + c1] * s, bottom = v[r1 * columns + c] * (1 - s) + v[r1 * columns + c1] * s
        return top * (1 - t) + bottom * t
    }
    /// Ligne de niveau, en carreaux.
    private static func contour(_ v: [Double], _ columns: Int, _ rows: Int, _ level: Double) -> [(V2, V2)] {
        guard columns > 1, rows > 1 else { return [] }
        var out: [(V2, V2)] = []
        for r in 0..<(rows - 1) { for c in 0..<(columns - 1) {
            let k = [r * columns + c, r * columns + c + 1, (r + 1) * columns + c + 1, (r + 1) * columns + c], at = [V2(Double(c), Double(r)), V2(Double(c + 1), Double(r)), V2(Double(c + 1), Double(r + 1)), V2(Double(c), Double(r + 1))]
            var hits: [V2] = []
            for i in 0..<4 {
                let a = v[k[i]] - level, b = v[k[(i + 1) % 4]] - level
                if (a < 0) != (b < 0) { hits.append(at[i] + (at[(i + 1) % 4] - at[i]) * (a / (a - b)) + V2(0.5, 0.5)) }
            }
            for i in stride(from: 0, to: hits.count - 1, by: 2) { out.append((hits[i], hits[i + 1])) }
        } }
        return out
    }
}
