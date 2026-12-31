import Foundation

/// Défauts d'une grande surface : écart de chaque carreau à un plan parfait, et pente de ce plan.
///
/// Une image de profondeur se trompe surtout en bloc : décalée ou un peu tournée. Ces erreurs-là sont retirées image par image ;
/// ce qui reste, vu de plusieurs endroits, est le relief de la surface.
public struct Relief: Codable, Sendable, Equatable {
    /// Côté d'un carreau, en mètres.
    public static let cell = 0.1
    public var columns: Int, rows: Int
    /// Coin du premier carreau. Mur : distance depuis son bord gauche, vu de la pièce, et hauteur depuis son pied. Sol : position dans le plan.
    public var origin: V2
    /// Dixièmes de millimètre, ligne par ligne. Positif : vers la pièce. `unseen` : pas assez vu.
    public var values: [Int16]
    public static let unseen = Int16.min
    /// Pentes du plan moyen, en mètres par mètre : le long de la ligne, puis de bas en haut.
    public var slope: V2
    /// Écart type de la pente verticale. `nil` : pente inconnue.
    public var slopeSigma: Double?
    /// Écart type d'un carreau, en mètres.
    public var sigma: Double

    var isValid: Bool { columns > 0 && rows > 0 && columns < 10_000 && rows < 10_000 && values.count == columns * rows }
    public subscript(column: Int, row: Int) -> Double? {
        let v = values[row * columns + column]
        return v == Self.unseen ? nil : Double(v) / 10_000
    }
    /// Part de la surface réellement mesurée.
    public var coverage: Double { values.isEmpty ? 0 : Double(values.count { $0 != Self.unseen }) / Double(values.count) }

    /// Le LiDAR penche tous les murs d'une pièce du même angle : cette part commune est retirée. Il reste ce qui distingue un mur des autres.
    /// Avec moins de trois murs, l'aplomb est inconnu. Essais ARKitScenes : 2,6 mm par mètre d'écart médian avec le laser, contre 6,6 sans cela.
    static func level(_ walls: inout [UUID: Relief]) {
        let leans = walls.values.map(\.slope.y).sorted()
        guard leans.count >= 3 else { for k in walls.keys { walls[k]!.slopeSigma = nil }; return }
        let common = leans.count % 2 == 1 ? leans[leans.count / 2] : (leans[leans.count / 2 - 1] + leans[leans.count / 2]) / 2
        for k in walls.keys { walls[k]!.slope.y -= common; walls[k]!.slopeSigma = walls[k]!.slopeSigma.map { ($0 * $0 + 0.004 * 0.004).squareRoot() } }
    }

    /// Médiane de chaque carreau et de ses voisins : un relevé isolé ne fait pas un défaut.
    public var smoothed: Relief {
        var out = self
        for r in 0..<rows { for c in 0..<columns where self[c, r] != nil {
            var v: [Int16] = []
            for y in max(0, r - 1)...min(rows - 1, r + 1) { for x in max(0, c - 1)...min(columns - 1, c + 1) where values[y * columns + x] != Self.unseen { v.append(values[y * columns + x]) } }
            out.values[r * columns + c] = v.count >= 5 ? v.sorted()[v.count / 2] : Self.unseen
        } }
        return out
    }

    /// Creux ou bosse d'au moins `depth`, sur quatre carreaux qui se touchent ou plus.
    public struct Defect: Sendable, Equatable {
        /// Au pire endroit. Positif : bosse, vers la pièce ou vers le haut.
        public var depth: Double
        /// Cet endroit, repéré comme `origin`, et l'étendue du défaut.
        public var at: V2, size: V2
    }
    /// Du plus marqué au moins marqué. Sur 30 pièces comparées au laser, un défaut de 1 cm annoncé est réel dans 86 % des cas.
    public func defects(_ depth: Double = 0.01) -> [Defect] {
        let s = smoothed
        var left = Set(s.values.indices.filter { s.values[$0] != Self.unseen && abs(Double(s.values[$0]) / 10_000) >= depth }), out: [Defect] = []
        while let first = left.min() {
            var group = [first], next = 0
            left.remove(first)
            while next < group.count {
                let k = group[next], c = k % columns
                next += 1
                for (n, ok) in [(k - 1, c > 0), (k + 1, c < columns - 1), (k - columns, true), (k + columns, true)] where ok && left.contains(n) && (s.values[n] > 0) == (s.values[first] > 0) { left.remove(n); group.append(n) }
            }
            guard group.count >= 4, let worst = group.max(by: { abs(Int(s.values[$0])) < abs(Int(s.values[$1])) }) else { continue }
            let x = group.map { $0 % columns }, y = group.map { $0 / columns }
            out.append(Defect(depth: Double(s.values[worst]) / 10_000, at: origin + V2(Double(worst % columns) + 0.5, Double(worst / columns) + 0.5) * Self.cell,
                              size: V2(Double(x.max()! - x.min()! + 1), Double(y.max()! - y.min()! + 1)) * Self.cell))
        }
        return out.sorted { abs($0.depth) > abs($1.depth) }
    }

    /// Point d'une image sur la surface : position dans la surface, et écart au plan.
    struct Point { var image: Int32, at: V2, gap: Double }

    /// `size` : dimensions de la surface à partir de `origin`. Rend `nil` si une part trop petite est vue par assez d'images (`share`).
    static func measure(_ points: [Point], origin: V2, size: V2, minimum: Int = 6, share: Double = 0.5) -> Relief? {
        let columns = Int((size.x / cell).rounded(.down)), rows = Int((size.y / cell).rounded(.down))
        guard columns >= 4, rows >= 4, !points.isEmpty else { return nil }
        // Moyenne de chaque image dans chaque carreau.
        struct Tile { var cell: Int32, n: Float, gap: Float }
        var images: [[Tile]] = [], start = 0
        let sorted = points.sorted { $0.image < $1.image }
        var sum = [Double](repeating: 0, count: columns * rows), n = [Float](repeating: 0, count: columns * rows)
        while start < sorted.count {
            var end = start, touched: [Int] = []
            while end < sorted.count, sorted[end].image == sorted[start].image {
                let p = sorted[end], c = Int(((p.at.x - origin.x) / cell).rounded(.down)), r = Int(((p.at.y - origin.y) / cell).rounded(.down))
                end += 1
                guard c >= 0, r >= 0, c < columns, r < rows else { continue }
                let k = r * columns + c
                if n[k] == 0 { touched.append(k) }
                sum[k] += p.gap; n[k] += 1
            }
            var tiles: [Tile] = []
            for k in touched { if n[k] >= 2 { tiles.append(Tile(cell: Int32(k), n: n[k], gap: Float(sum[k] / Double(n[k])))) }; sum[k] = 0; n[k] = 0 }
            if tiles.count >= 12 { images.append(tiles) }
            start = end
        }
        guard images.count >= minimum else { return nil }
        func place(_ k: Int) -> V2 { V2((Double(k % columns) + 0.5) * cell, (Double(k / columns) + 0.5) * cell) - V2(Double(columns), Double(rows)) * (cell / 2) }

        var relief = [Double](repeating: 0, count: columns * rows), seen = [Bool](repeating: false, count: columns * rows), spread = relief
        var planes = [V3](repeating: .zero, count: images.count)
        for turn in 0..<6 {
            // Chaque image : un plan au plus près du relief déjà connu.
            for i in images.indices {
                planes[i] = plane(images[i].filter { turn == 0 || seen[Int($0.cell)] }.map { t in (place(Int(t.cell)), Double(t.gap) - relief[Int(t.cell)], Double(min(t.n, 6))) }) ?? .zero
            }
            var values = [[Float]](repeating: [], count: columns * rows)
            for i in images.indices { for t in images[i] { let p = place(Int(t.cell)), f = planes[i]; values[Int(t.cell)].append(t.gap - Float(f.x + f.y * p.x + f.z * p.y)) } }
            for k in values.indices {
                seen[k] = values[k].count >= minimum
                guard seen[k] else { relief[k] = 0; continue }
                let s = values[k].sorted(), m = Double(s[s.count / 2])
                relief[k] = m
                spread[k] = Double(s[s.count * 3 / 4] - s[s.count / 4]) / 1.35
            }
            // Le relief lui-même est sans pente ni décalage : tout cela appartient aux images.
            guard let mean = plane(relief.indices.filter { seen[$0] }.map { (place($0), relief[$0], 1) }) else { return nil }
            for k in relief.indices where seen[k] { let p = place(k); relief[k] -= mean.x + mean.y * p.x + mean.z * p.y }
        }
        let good = seen.count { $0 }
        guard Double(good) >= share * Double(columns * rows) else { return nil }
        // Des images voisines se trompent pareil : une par seconde environ compte vraiment.
        func middle(_ v: [Double]) -> (value: Double, sigma: Double) {
            let s = v.sorted(), n = Double(max(1, s.count / 5))
            return (s[s.count / 2], (s[s.count * 3 / 4] - s[s.count / 4]) / 1.35 * 1.25 / n.squareRoot())
        }
        let along = middle(planes.map(\.y)), up = middle(planes.map(\.z))
        let noise = relief.indices.filter { seen[$0] }.map { spread[$0] }.sorted()[good / 2]
        return Relief(columns: columns, rows: rows, origin: origin,
                      values: relief.indices.map { seen[$0] ? Int16(max(-30_000, min(30_000, (relief[$0] * 10_000).rounded()))) : unseen },
                      slope: V2(along.value, up.value), slopeSigma: up.sigma, sigma: noise)
    }

    /// Plan décalage + pentes, résistant aux objets posés contre la surface.
    private static func plane(_ p: [(V2, Double, Double)]) -> V3? {
        guard p.count >= 8 else { return nil }
        var f = V3.zero
        for turn in 0..<5 {
            var a = [Double](repeating: 0, count: 9), b = V3.zero
            for (at, gap, weight) in p {
                let v = V3(1, at.x, at.y), e = gap - dot(f, v), w = turn == 0 ? weight : weight / (1 + e * e / 0.000016)
                for i in 0..<3 { for j in 0..<3 { a[i * 3 + j] += w * v[i] * v[j] }; b[i] += w * v[i] * gap }
            }
            a[0] += 1e-9; a[4] += 1e-3; a[8] += 1e-3
            guard let i = Dense.inverse(a, 3) else { return nil }
            f = V3(i[0] * b.x + i[1] * b.y + i[2] * b.z, i[3] * b.x + i[4] * b.y + i[5] * b.z, i[6] * b.x + i[7] * b.y + i[8] * b.z)
        }
        return f
    }
}

extension Refiner {
    /// `scans` : pièces déjà corrigées. `rise` : correction d'altitude de chaque image.
    func reliefs(_ scans: [RoomScan], _ walls: [Wall], _ s: Samples, _ path: Path, _ rise: [Double], _ levels: [UUID: Level]) -> (reliefs: [UUID: Relief], ceilings: [UUID: Ceiling]) {
        let surfaces = Dictionary(uniqueKeysWithValues: scans.flatMap(\.surfaces).filter(\.isWall).map { ($0.id, $0) }), normals = walls.map { V2(cos($0.angle), sin($0.angle)) }
        let grids = walls.map { w -> (width: Double, foot: Double, height: Double) in let s = surfaces[w.id]!; return (s.width, s.pose.center.y - s.height / 2, s.height) }
        let turn = FloorPlan.turn(scans), ct = cos(turn), st = sin(turn)
        func flat(_ p: V2) -> V2 { V2(p.x * ct - p.y * st, p.x * st + p.y * ct) }
        struct Ground { var room: UUID, height: Double, outline: [V2], low: V2, high: V2 }
        let grounds = scans.compactMap { r -> Ground? in
            guard let h = levels[r.id]?.floor, !rise.isEmpty else { return nil }
            let own = r.surfaces.filter(\.isWall).map { w -> FloorPlan.Wall in
                let c = V2(w.pose.center.x, w.pose.center.z), half = V2(w.pose.x.x, w.pose.x.z) * (w.width / 2)
                return FloorPlan.Wall(id: w.id, room: r.id, start: flat(c - half), end: flat(c + half), base: 0, height: 0, storey: 0, isSure: true, isCurved: false)
            }
            // Contour incomplet : le rectangle qui contient les murs.
            let o = FloorPlan.outline(own), corners = o.isClosed ? o.points : own.flatMap { [$0.start, $0.end] }
            guard let f = corners.first else { return nil }
            let low = corners.reduce(f, pointwiseMin), high = corners.reduce(f, pointwiseMax)
            return Ground(room: r.id, height: h, outline: o.isClosed ? o.points : [low, V2(high.x, low.y), high, V2(low.x, high.y)], low: low, high: high)
        }
        var upright = [[Relief.Point]](repeating: [], count: walls.count), level = [[Relief.Point]](repeating: [], count: grounds.count), above = [[Ceiling.Point]](repeating: [], count: grounds.count)
        for i in s.node.indices {
            let k = Int(s.node[i]), c = V2(cos(path.correction[k * 3]), sin(path.correction[k * 3])), b = s.camera[i] - path.pivot + s.ray[i], n = s.normal[i]
            let p = V2(c.x * b.x - c.y * b.y, c.y * b.x + c.x * b.y) + path.pivot + V2(path.correction[k * 3 + 1], path.correction[k * 3 + 2]), y = s.cameraHeight[i] + s.rise[i] + (rise.isEmpty ? 0 : rise[k])
            if abs(s.up[i]) < 0.2 {
                let m = V2(c.x * n.x - c.y * n.y, c.y * n.x + c.x * n.y)
                for j in walls.indices where walls[j].views >= Self.minimum && dotted(m, normals[j]) > 0.96 {
                    let u = normals[j], d = p - walls[j].middle, gap = dotted(d, u) - walls[j].offset, along = d.y * u.x - d.x * u.y
                    guard abs(gap) < 0.05, walls[j].sees(along, y) else { continue }
                    upright[j].append(Relief.Point(image: s.node[i], at: V2(grids[j].width / 2 - along, y - grids[j].foot), gap: gap))
                }
            } else if s.up[i] > 0.97 {
                let q = flat(p)
                for j in grounds.indices where abs(y - grounds[j].height) < 0.05 && q.x > grounds[j].low.x && q.y > grounds[j].low.y && q.x < grounds[j].high.x && q.y < grounds[j].high.y {
                    level[j].append(Relief.Point(image: s.node[i], at: q, gap: y - grounds[j].height))
                }
            }
            if s.up[i] < -0.25 {
                let q = flat(p), m = flat(V2(c.x * n.x - c.y * n.y, c.y * n.x + c.x * n.y)) / -s.up[i], v = s.ray[i], eye = q - flat(V2(c.x * v.x - c.y * v.y, c.y * v.x + c.x * v.y))
                for j in grounds.indices where q.x > grounds[j].low.x && q.y > grounds[j].low.y && q.x < grounds[j].high.x && q.y < grounds[j].high.y && y - grounds[j].height < 8 {
                    above[j].append(Ceiling.Point(at: q, height: y - grounds[j].height, slope: m, image: s.node[i], eye: eye, eyeHeight: y - s.rise[i] - grounds[j].height))
                }
            }
        }
        var out: [UUID: Relief] = [:]
        for j in walls.indices { out[walls[j].id] = Relief.measure(upright[j], origin: .zero, size: V2(grids[j].width, grids[j].height), share: 0.4) }
        Relief.level(&out)
        for j in grounds.indices { out[grounds[j].room] = Relief.measure(level[j], origin: grounds[j].low, size: grounds[j].high - grounds[j].low, share: 0.25)?.kept { Polygon.contains(grounds[j].outline, $0) } }
        let ceilings = zip(grounds, above).compactMap { g, p in Ceiling.measure(p, outline: g.outline).map { (g.room, $0) } }
        return (out, Dictionary(uniqueKeysWithValues: ceilings))
    }
}
extension Relief {
    /// Oublie les carreaux dont le centre est hors de la surface.
    func kept(_ inside: (V2) -> Bool) -> Relief {
        var out = self
        for k in values.indices where !inside(origin + V2(Double(k % columns) + 0.5, Double(k / columns) + 0.5) * Self.cell) { out.values[k] = Self.unseen }
        return out
    }
}
