import Foundation

/// Un scan n'est qu'une peau, percée là où l'iPhone n'a rien vu. Une imprimante 3D veut un volume fermé : cet outil le fabrique.
public struct Solid: Sendable {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case full, shell
        public var id: String { rawValue }
        public var title: String { switch self { case .full: "Objet plein"; case .shell: "Maquette" } }
        public var detail: String { switch self { case .full: "Pour un objet vu de tous les côtés. Les trous se referment, le dessous devient plat."; case .shell: "Pour une pièce ou une façade. La surface prend de l'épaisseur, vers l'arrière." } }
    }
    public enum Problem: LocalizedError, Equatable {
        case empty, open
        public var errorDescription: String? {
            switch self {
            case .empty: "Il ne reste rien à imprimer. Remontez la coupe du bas."
            case .open: "Cet objet a de trop grands trous, ou il est trop mince pour être plein. Refaites un scan en tournant tout autour, ou choisissez « Maquette »."
            }
        }
    }
    /// Surface fermée, à la taille réelle, en mètres.
    public let skin: Skin
    /// Volume de matière, à la taille réelle.
    public let volume: Double
    /// Chaque arête a une face de chaque côté : aucun trou.
    public let isClosed: Bool
    /// Plus grand trou refermé, en mètres.
    public let bridged: Double

    /// `base` : hauteur de coupe du bas, en mètres dans le scan. `thickness` : épaisseur d'une maquette, à la taille réelle.
    public init(_ s: Skin, _ kind: Kind, thickness: Double = 0.1, base: Double? = nil) throws {
        let floor = Float(base ?? -.infinity), body = base == nil ? s : s.kept { s.positions[$0].y >= floor - 0.02 }
        guard body.triangles.count >= 12 else { throw Problem.empty }
        let made: (Grid3, Float)
        switch kind {
        case .full: made = try Self.full(body, floor)
        case .shell: made = (Self.shell(body, Float(thickness)), 0)
        }
        let raw = made.0.surface()
        guard !raw.isEmpty else { throw Problem.empty }
        // Les grands plats n'ont pas besoin de milliers de triangles. Si l'allègement ouvre une arête, on garde l'original.
        let light = raw.lightened(tolerance: Double(made.0.side) * 0.15, edge: Double(made.0.side) * 40), best = light.isClosed ? light : raw
        skin = best; isClosed = best.isClosed; volume = abs(best.enclosed); bridged = Double(made.1)
    }

    /// La surface prend de l'épaisseur vers l'arrière : la face scannée reste à sa place.
    private static func shell(_ s: Skin, _ want: Float) -> Grid3 {
        let size = s.bounds.max - s.bounds.min
        var side = min(size.max() / 200, want / 2.5)
        while Double(size.x / side + 8) * Double(size.y / side + 8) * Double(size.z / side + 8) > 24_000_000 { side *= 1.1 }
        let half = max(want, side * 2.5) / 2
        var back = s
        for i in back.positions.indices { back.positions[i] -= s.normals[i] * half }
        var g = Grid3(around: back.bounds, side: side, margin: Int(half / side) + 3)
        let near = g.distances(to: back, reach: half + side * 2)
        g.values = near.map { $0.0 - half }
        return g
    }

    /// Tout ce qu'une bille venue du dehors ne peut pas atteindre est plein. Plus la bille est grosse, plus elle referme de grands trous.
    private static func full(_ s: Skin, _ floor: Float) throws -> (Grid3, Float) {
        let size = s.bounds.max - s.bounds.min, side = max(0.002, size.max() / 160), most = 16
        var g = Grid3(around: s.bounds, side: side, margin: most + 3)
        let near = g.distances(to: s, reach: side * 2), touch = near.map { $0.0 < side * 0.87 }, far = g.spread(from: touch), w = g.count.x, wh = g.count.x * g.count.y
        let height = (0..<g.count.y).map { g.low.y + Float($0) * side }
        // Un scan presque fermé dit déjà son volume, compté depuis le dessous : le résultat ne doit pas en être loin.
        let foot = floor.isFinite ? floor : s.bounds.min.y, expected = abs(s.moved(down: foot).enclosed)
        for ball in [2, 4, 8, most] {
            let limit = Float(ball)
            var isOut = [Bool](repeating: false, count: g.total), queue = [(g.count.y - 1) * w]
            isOut[queue[0]] = true
            while let i = queue.popLast() {
                let x = i % w, y = i / w % g.count.y, z = i / wh
                func go(_ j: Int, _ row: Int) { if !isOut[j], far[j] > limit, height[row] >= floor { isOut[j] = true; queue.append(j) } }
                if x > 0 { go(i - 1, y) }
                if x < w - 1 { go(i + 1, y) }
                if y > 0 { go(i - w, y - 1) }
                if y < g.count.y - 1 { go(i + w, y + 1) }
                if z > 0 { go(i - wh, y) }
                if z < g.count.z - 1 { go(i + wh, y) }
            }
            // Rien au cœur : la bille est entrée partout.
            guard isOut.indices.contains(where: { !isOut[$0] && far[$0] > limit && height[$0 / w % g.count.y] >= floor }) else { continue }
            let reach = g.spread(from: isOut)
            var filled = 0
            for i in reach.indices where reach[i] > limit && height[i / w % g.count.y] >= floor { filled += 1 }
            guard Double(filled) * pow(Double(side), 3) > 0.7 * expected else { continue }
            g.values = reach.indices.map { i in
                var f = (limit - reach[i]) * side
                // Là où la surface existe, sa vraie place vaut mieux que celle de la bille.
                if near[i].0 < side * 1.5 { let gap = near[i].1 - f, k = max(0, min(1, 2 - abs(gap) / (side * 0.75))); f += gap * k }
                return floor.isFinite ? max(f, floor - height[i / w % g.count.y]) : f
            }
            return (g, ball == 2 ? 0 : limit * side * 2)
        }
        throw Problem.open
    }

    // MARK: Fichiers

    /// Taille imprimée d'après l'échelle : 0,02 pour 1/50.
    public func printed(_ ratio: Double) -> V3 { let b = skin.bounds, d = V3(b.max - b.min) * ratio * 1000; return V3(d.x, d.z, d.y) }
    public func stl(_ ratio: Double) -> Data { placed.scaled(ratio).data(.stl) }
    /// Le format des imprimantes d'aujourd'hui : l'unité est écrite dedans, rien à deviner.
    public func write3MF(_ ratio: Double, name: String, to url: URL) throws {
        let s = placed, k = Float(ratio * 1000)
        func plain(_ t: String) -> String { t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
        try Zip.write([
            ("[Content_Types].xml", { Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"model\" ContentType=\"application/vnd.ms-package.3dmanufacturing-3dmodel+xml\"/></Types>".utf8) }),
            ("_rels/.rels", { Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Target=\"/3D/3dmodel.model\" Id=\"rel0\" Type=\"http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel\"/></Relationships>".utf8) }),
            ("3D/3dmodel.model", {
                var t = TextBytes(capacity: s.positions.count * 60 + s.triangles.count * 16)
                t.add(text: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<model unit=\"millimeter\" xml:lang=\"fr-FR\" xmlns=\"http://schemas.microsoft.com/3dmanufacturing/core/2015/02\"><metadata name=\"Title\">\(plain(name))</metadata><metadata name=\"Application\">CYBER WATCH</metadata><resources><object id=\"1\" type=\"model\"><mesh><vertices>\n")
                for p in s.positions { t.add("<vertex x=\""); t.add(Double(p.x * k), 4); t.add("\" y=\""); t.add(Double(-p.z * k), 4); t.add("\" z=\""); t.add(Double(p.y * k), 4); t.add("\"/>") }
                t.add("\n</vertices><triangles>\n")
                for i in stride(from: 0, to: s.triangles.count, by: 3) { t.add("<triangle v1=\""); t.add(Int(s.triangles[i])); t.add("\" v2=\""); t.add(Int(s.triangles[i + 1])); t.add("\" v3=\""); t.add(Int(s.triangles[i + 2])); t.add("\"/>") }
                t.add("\n</triangles></mesh></object></resources><build><item objectid=\"1\"/></build></model>\n")
                return t.data
            }),
        ], to: url)
    }
    /// Posé dans le coin du plateau : les coordonnées partent de zéro.
    private var placed: Skin {
        var out = skin
        let b = skin.bounds, o = F3(b.min.x, b.min.y, b.max.z)
        for i in out.positions.indices { out.positions[i] -= o }
        return out
    }
}

extension Skin {
    /// Vrai si chaque arête est parcourue autant de fois dans un sens que dans l'autre : la surface n'a pas de bord.
    public var isClosed: Bool {
        guard !isEmpty else { return false }
        func mark(_ a: UInt32, _ b: UInt32) -> UInt64 { var h = (UInt64(a) << 32 | UInt64(b)) &+ 0x9E37_79B9_7F4A_7C15; h = (h ^ h >> 30) &* 0xBF58_476D_1CE4_E5B9; h = (h ^ h >> 27) &* 0x94D0_49BB_1331_11EB; return h ^ h >> 31 }
        var sum: UInt64 = 0
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let t = (triangles[i], triangles[i + 1], triangles[i + 2])
            for (a, b) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] { if a < b { sum &+= mark(a, b) } else { sum &-= mark(b, a) } }
        }
        return sum == 0
    }
    /// Volume à l'intérieur, positif si les faces regardent dehors. N'a de sens que pour une surface fermée, ou presque.
    var enclosed: Double {
        let m = V3(bounds.min + bounds.max) / 2, o = V3(m.x, 0, m.z)
        return stride(from: 0, to: triangles.count, by: 3).reduce(0.0) { sum, i in
            let a = V3(positions[Int(triangles[i])]) - o, b = V3(positions[Int(triangles[i + 1])]) - o, c = V3(positions[Int(triangles[i + 2])]) - o
            return sum + dot(a, cross(b, c)) / 6
        }
    }
    fileprivate func moved(down h: Float) -> Skin { var o = self; for i in o.positions.indices { o.positions[i].y -= h }; return o }
}

/// Valeurs aux nœuds d'une grille régulière. Négatif dans la matière, positif dehors.
struct Grid3: Sendable {
    let low: F3, side: Float, count: SIMD3<Int>
    var values: [Float] = []
    var total: Int { count.x * count.y * count.z }
    init(around b: (min: F3, max: F3), side: Float, margin: Int) {
        self.side = side
        low = b.min - side * Float(margin)
        let n = (b.max - b.min) / side
        count = SIMD3(Int(n.x) + 2 * margin + 2, Int(n.y) + 2 * margin + 2, Int(n.z) + 2 * margin + 2)
    }

    /// Distance de chaque nœud à la surface, jusqu'à `reach`, et la même avec un signe : négative derrière.
    func distances(to s: Skin, reach: Float) -> [(Float, Float)] {
        let n = count, w = n.x, wh = n.x * n.y, thick = 8, slabs = (n.z + thick - 1) / thick
        var lists = [[Int32]](repeating: [], count: slabs)
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let z = (0..<3).map { s.positions[Int(s.triangles[i + $0])].z }, a = max(0, Int(((z.min()! - reach - low.z) / side).rounded(.up))), b = min(n.z - 1, Int(((z.max()! + reach - low.z) / side).rounded(.down)))
            guard a <= b else { continue }
            for k in a / thick...b / thick { lists[k].append(Int32(i)) }
        }
        let parts = lists, blocks: [[(Float, Float)]] = Painter.gathered(slabs) { slab in
            let first = slab * thick, last = min(n.z, first + thick) - 1
            var out = [(Float, Float)](repeating: (reach, reach), count: (last - first + 1) * wh)
            out.withUnsafeMutableBufferPointer { out in
                for t in parts[slab] {
                    let i = Int(t), ia = Int(s.triangles[i]), ib = Int(s.triangles[i + 1]), ic = Int(s.triangles[i + 2]), a = s.positions[ia], b = s.positions[ib], c = s.positions[ic]
                    let from = (pointwiseMin(a, pointwiseMin(b, c)) - reach - low) / side, to = (pointwiseMax(a, pointwiseMax(b, c)) + reach - low) / side
                    let x0 = max(0, Int(from.x.rounded(.up))), x1 = min(n.x - 1, Int(to.x.rounded(.down))), y0 = max(0, Int(from.y.rounded(.up))), y1 = min(n.y - 1, Int(to.y.rounded(.down))), z0 = max(first, Int(from.z.rounded(.up))), z1 = min(last, Int(to.z.rounded(.down)))
                    guard x0 <= x1, y0 <= y1, z0 <= z1 else { continue }
                    for z in z0...z1 { for y in y0...y1 { for x in x0...x1 {
                        let p = low + F3(Float(x), Float(y), Float(z)) * side, h = Self.closest(p, a, b, c), q = a * h.x + b * h.y + c * h.z, d = length(p - q), o = (z - first) * wh + y * w + x
                        guard d < out[o].0 else { continue }
                        // Sur une arête, la direction moyenne des sommets donne le bon côté.
                        let look = s.normals[ia] * h.x + s.normals[ib] * h.y + s.normals[ic] * h.z
                        out[o] = (d, dotted(p - q, look) < 0 ? -d : d)
                    } } }
                }
            }
            return out
        }
        return blocks.flatMap { $0 }
    }
    /// Point du triangle le plus proche de `p`, en parts de chaque sommet.
    @inline(__always) private static func closest(_ p: F3, _ a: F3, _ b: F3, _ c: F3) -> F3 {
        let ab = b - a, ac = c - a, ap = p - a, d1 = dotted(ab, ap), d2 = dotted(ac, ap)
        if d1 <= 0, d2 <= 0 { return F3(1, 0, 0) }
        let bp = p - b, d3 = dotted(ab, bp), d4 = dotted(ac, bp)
        if d3 >= 0, d4 <= d3 { return F3(0, 1, 0) }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0, d1 >= 0, d3 <= 0 { let v = d1 - d3 > 0 ? d1 / (d1 - d3) : 0; return F3(1 - v, v, 0) }
        let cp = p - c, d5 = dotted(ab, cp), d6 = dotted(ac, cp)
        if d6 >= 0, d5 <= d6 { return F3(0, 0, 1) }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0, d2 >= 0, d6 <= 0 { let w = d2 - d6 > 0 ? d2 / (d2 - d6) : 0; return F3(1 - w, 0, w) }
        let va = d3 * d6 - d5 * d4
        if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 { let u = d4 - d3, v = d5 - d6, w = u + v > 0 ? u / (u + v) : 0; return F3(0, 1 - w, w) }
        let k = va + vb + vc
        guard k > 0 else { return F3(1, 0, 0) }
        return F3(va / k, vb / k, vc / k)
    }

    /// Distance de chaque nœud au plus proche marqué, en nombre de pas (Felzenszwalb et Huttenlocher, 2012).
    func spread(from marks: [Bool]) -> [Float] {
        let n = count, far: Float = 1e12
        var d = marks.map { $0 ? Float(0) : far }
        for (length, step, others) in [(n.x, 1, (n.x, n.x * n.y, n.y, n.z)), (n.y, n.x, (1, n.x * n.y, n.x, n.z)), (n.z, n.x * n.y, (1, n.x, n.x, n.y))] {
            d.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let d = buffer
                DispatchQueue.concurrentPerform(iterations: others.3) { j in
                    var f = [Float](repeating: 0, count: length), v = [Int](repeating: 0, count: length), z = [Float](repeating: 0, count: length + 1)
                    for i in 0..<others.2 {
                        let start = i * others.0 + j * others.1
                        for q in 0..<length { f[q] = d[start + q * step] }
                        // Plus bas des paraboles posées sur chaque nœud marqué.
                        var k = -1
                        for q in 0..<length where f[q] < far {
                            var s = -Float.infinity
                            while k >= 0 {
                                let p = v[k]
                                s = ((f[q] + Float(q * q)) - (f[p] + Float(p * p))) / Float(2 * (q - p))
                                if s > z[k] { break }
                                k -= 1
                            }
                            if k < 0 { s = -.infinity }
                            k += 1
                            v[k] = q; z[k] = s; z[k + 1] = .infinity
                        }
                        guard k >= 0 else { continue }
                        var c = 0
                        for q in 0..<length {
                            while z[c + 1] < Float(q) { c += 1 }
                            let e = Float(q - v[c])
                            d[start + q * step] = e * e + f[v[c]]
                        }
                    }
                }
            }
        }
        return d.map { $0.squareRoot() }
    }

    /// Surface où la valeur passe par zéro (« surface nets », Gibson, 1998). Fermée tant que le bord de la grille est dehors.
    func surface() -> Skin {
        let n = count, w = n.x, wh = n.x * n.y, f = values
        var out = Skin(), place = [Int32](repeating: -1, count: f.count)
        for z in 0..<n.z - 1 { for y in 0..<n.y - 1 { for x in 0..<w - 1 {
            let o = z * wh + y * w + x, inside = f[o] < 0
            var isMixed = false
            for j in [o + 1, o + w, o + w + 1, o + wh, o + wh + 1, o + wh + w, o + wh + w + 1] where (f[j] < 0) != inside { isMixed = true; break }
            guard isMixed else { continue }
            var sum = F3.zero, k: Float = 0
            func edge(_ a: SIMD3<Int>, _ axis: Int) {
                var b = a
                b[axis] += 1
                let u = f[o + a.z * wh + a.y * w + a.x], v = f[o + b.z * wh + b.y * w + b.x]
                guard (u < 0) != (v < 0) else { return }
                var p = F3(Float(a.x), Float(a.y), Float(a.z))
                p[axis] += u / (u - v)
                sum += p; k += 1
            }
            for i in 0..<2 { for j in 0..<2 { edge(SIMD3(0, i, j), 0); edge(SIMD3(i, 0, j), 1); edge(SIMD3(i, j, 0), 2) } }
            place[o] = Int32(out.positions.count)
            out.positions.append(low + (F3(Float(x), Float(y), Float(z)) + sum / k) * side)
        } } }
        let steps = [1, w, wh]
        for z in 1..<n.z - 1 { for y in 1..<n.y - 1 { for x in 1..<w - 1 {
            let o = z * wh + y * w + x
            for axis in 0..<3 {
                let isIn = f[o] < 0
                guard isIn != (f[o + steps[axis]] < 0) else { continue }
                // Les quatre cubes autour de l'arête, dans l'ordre, vus du dehors.
                let b = steps[(axis + 1) % 3], c = steps[(axis + 2) % 3], q = [place[o - b - c], place[o - c], place[o], place[o - b]].map { UInt32(bitPattern: $0) }
                out.triangles += isIn ? [q[0], q[1], q[2], q[0], q[2], q[3]] : [q[0], q[2], q[1], q[0], q[3], q[2]]
            }
        } } }
        var looks = [F3](repeating: .zero, count: out.positions.count)
        for i in stride(from: 0, to: out.triangles.count, by: 3) {
            let t = (Int(out.triangles[i]), Int(out.triangles[i + 1]), Int(out.triangles[i + 2])), m = crossed(out.positions[t.1] - out.positions[t.0], out.positions[t.2] - out.positions[t.0])
            looks[t.0] += m; looks[t.1] += m; looks[t.2] += m
        }
        out.normals = looks.map { let l = length($0); return l > 0 ? $0 / l : F3(0, 1, 0) }
        out.colours = [SIMD4<UInt8>](repeating: [200, 200, 200, 255], count: out.positions.count)
        return out
    }
}
