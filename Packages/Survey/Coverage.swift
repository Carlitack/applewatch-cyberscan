import Foundation

/// Ce qu'un scan en cours a déjà vu, compté par petits cubes de 10 cm : assez pour dessiner un plan et dire où il manque un mur.
public struct Coverage: Sendable {
    static let pitch: Float = 0.1
    private struct Patch: Sendable { var cell: SIMD3<Int32>, wall: Float, floor: Float, any: Float }
    private var regions: [SIMD3<Int32>: [Patch]] = [:]
    public init() {}

    /// Remplace un morceau de surface par sa nouvelle version.
    public mutating func set(_ region: SIMD3<Int32>, _ s: Skin) {
        var found: [SIMD3<Int32>: (wall: Float, floor: Float, any: Float)] = [:]
        for t in stride(from: 0, to: s.triangles.count - 2, by: 3) {
            let a = s.positions[Int(s.triangles[t])], b = s.positions[Int(s.triangles[t + 1])], c = s.positions[Int(s.triangles[t + 2])]
            let n = crossed(b - a, c - a), size = length(n)
            guard size > 1e-9 else { continue }
            let tilt = n.y / size, p = (a + b + c) / (3 * Self.pitch), k = SIMD3<Int32>(Int32(p.x.rounded(.down)), Int32(p.y.rounded(.down)), Int32(p.z.rounded(.down)))
            var f = found[k] ?? (0, 0, 0)
            f.any += size / 2
            if abs(tilt) < 0.35 { f.wall += size / 2 } else if tilt > 0.9 { f.floor += size / 2 }
            found[k] = f
        }
        regions[region] = found.map { Patch(cell: $0.key, wall: $0.value.wall, floor: $0.value.floor, any: $0.value.any) }
    }
    /// Cubes où une surface a été vue, quelle que soit sa direction.
    var cells: Set<SIMD3<Int32>> {
        var out = Set<SIMD3<Int32>>()
        for r in regions.values { for p in r where p.any > 0.002 { out.insert(p.cell) } }
        return out
    }
    static func cell(_ p: V3) -> SIMD3<Int32> { let q = p / Double(pitch); return SIMD3(Int32(q.x.rounded(.down)), Int32(q.y.rounded(.down)), Int32(q.z.rounded(.down))) }

    /// Vue du dessus de l'étage où se trouve l'iPhone. Vide tant que le sol n'a pas été vu.
    public func map(eye: V3) -> CoverageMap? {
        let top = Int32((Float(eye.y) / Self.pitch).rounded(.down))
        // Le sol : la hauteur, entre 50 cm et 2,3 m sous l'iPhone, où il y a le plus de surface plate.
        var heights = [Float](repeating: 0, count: 24)
        for r in regions.values { for p in r where p.floor > 0 { let d = Int(top - p.cell.y); if (5..<24).contains(d) { heights[d] += p.floor } } }
        let sums = (5..<23).map { ($0, heights[$0] + heights[$0 + 1]) }
        // Une grande table ne passe pas pour le sol : à surface comparable, le plus bas gagne.
        guard let most = sums.map(\.1).max(), most > 0.5, let level = sums.last(where: { $0.1 > most * 0.4 })?.0 else { return nil }
        let ground = top - Int32(level)

        var low = SIMD2<Int32>(repeating: .max), high = SIMD2<Int32>(repeating: .min)
        for r in regions.values { for p in r where p.floor > 0.002 && abs(p.cell.y - ground) <= 2 {
            let c = SIMD2(p.cell.x, p.cell.z)
            low = pointwiseMin(low, c); high = pointwiseMax(high, c)
        } }
        guard low.x <= high.x else { return nil }
        // Une marge de 3 m autour du sol : les murs derrière les meubles y tiennent.
        low &-= 30; high &+= 30
        let w = Int(high.x - low.x) + 1, h = Int(high.y - low.y) + 1
        guard w <= 600, h <= 600 else { return nil }
        var floor = [Bool](repeating: false, count: w * h), bins = [UInt32](repeating: 0, count: w * h)
        for r in regions.values { for p in r {
            let x = Int(p.cell.x - low.x), y = Int(p.cell.z - low.y)
            guard x >= 0, x < w, y >= 0, y < h else { continue }
            if p.floor > 0.002, abs(p.cell.y - ground) <= 2 { floor[y * w + x] = true }
            let up = Int(p.cell.y - ground)
            if p.wall > 0.002, (3..<23).contains(up) { bins[y * w + x] |= 1 << UInt32(up) }
        } }
        var out = CoverageMap(origin: V2(Double(low.x), Double(low.y)) * Double(Self.pitch), columns: w, rows: h, floor: floor, bins: bins)
        out.level = Double(Float(ground) * Self.pitch)
        return out
    }
}

/// Plan vu du dessus, par carreaux de 10 cm.
public struct CoverageMap: Sendable, Equatable {
    public enum Tile: UInt8, Sendable { case unseen, floor, wall, partial, missing }
    /// Coin du premier carreau, en mètres : x, puis z.
    public let origin: V2, columns: Int, rows: Int
    public private(set) var tiles: [Tile]
    /// Hauteur du sol, à 10 cm près.
    public internal(set) var level = 0.0
    /// Mètres de bord du sol sans mur relevé : un mur oublié, ou un passage. Un ordre de grandeur, plutôt court : près d'un mur vu, un coin compte comme vu.
    public private(set) var missing = 0.0
    /// Part du tour déjà bordée de murs.
    public private(set) var closed = 0.0
    /// Un bord de sol sans mur, d'un seul tenant : l'endroit de son milieu, et sa longueur, en mètres.
    public struct Gap: Sendable, Equatable { public var at: V2, length: Double }
    public private(set) var gaps: [Gap] = []
    public static let pitch = Double(Coverage.pitch)

    init(origin: V2, columns w: Int, rows h: Int, floor: [Bool], bins: [UInt32]) {
        self.origin = origin; columns = w; rows = h
        tiles = [Tile](repeating: .unseen, count: w * h)
        // Un mur tombe souvent à cheval sur deux carreaux : les voisins comptent ensemble.
        var tall = [UInt8](repeating: 0, count: w * h)
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            var m: UInt32 = 0
            for v in (y - 1)...(y + 1) { for u in (x - 1)...(x + 1) { m |= bins[v * w + u] } }
            tall[y * w + x] = UInt8(m.nonzeroBitCount)
        } }
        // Les trous du sol, sous une chaise ou un tapis noir, sont comblés.
        let r = 3, grown = Self.spread(floor, w, h, r, reaching: true), solid = Self.spread(grown, w, h, r, reaching: false)
        let blur = Self.blurred(solid, w, h, 4)
        for i in tiles.indices {
            if bins[i].nonzeroBitCount >= 3, tall[i] >= 8 { tiles[i] = tall[i] >= 14 ? .wall : .partial } else if solid[i] || floor[i] { tiles[i] = .floor }
        }
        var edge = 0, open: [Int] = []
        for y in 5..<(h - 5) { for x in 5..<(w - 5) {
            let i = y * w + x
            guard solid[i], !solid[i - 1] || !solid[i + 1] || !solid[i - w] || !solid[i + w] else { continue }
            edge += 1
            let gx = Double(blur[i - 3] - blur[i + 3]), gy = Double(blur[i - 3 * w] - blur[i + 3 * w]), g = hypot(gx, gy)
            guard g > 1e-6 else { continue }
            // On sort du sol tout droit : un mur doit s'y trouver, ou de nouveau le sol, de l'autre côté d'un meuble.
            var isBounded = tall[i] >= 8, out = 0
            for k in 1...25 where !isBounded {
                let u = Int((Double(x) + gx / g * Double(k)).rounded()), v = Int((Double(y) + gy / g * Double(k)).rounded())
                guard u >= 0, u < w, v >= 0, v < h else { break }
                let j = v * w + u
                if tall[j] >= 8 { isBounded = true } else if solid[j] { if out > 3 { isBounded = true } } else { out += 1 }
            }
            if !isBounded { open.append(i) }
        } }
        // Moins de 40 cm d'un seul tenant : un défaut du bord, pas un mur oublié.
        var left = Set(open), kept = 0
        while let first = left.popFirst() {
            var group = [first], next = 0
            while next < group.count {
                let i = group[next]
                next += 1
                for v in -2...2 { for u in -2...2 { if let j = left.remove(i + v * w + u) { group.append(j) } } }
            }
            guard group.count >= 4 else { continue }
            kept += group.count
            for i in group { tiles[i] = .missing }
            // Le milieu d'un bord courbe tombe à côté : le carreau du groupe le plus proche fait foi.
            func spot(_ i: Int) -> V2 { V2(Double(i % w), Double(i / w)) }
            let middle = group.reduce(V2.zero) { $0 + spot($1) } / Double(group.count), nearest = group.min { norm(spot($0) - middle) < norm(spot($1) - middle) } ?? first
            gaps.append(Gap(at: origin + (spot(nearest) + V2(0.5, 0.5)) * Self.pitch, length: Double(group.count) * Self.pitch))
        }
        missing = Double(kept) * Self.pitch
        closed = edge == 0 ? 0 : 1 - Double(kept) / Double(edge)
    }

    /// Agrandit ou rétrécit une tache de `r` carreaux.
    private static func spread(_ a: [Bool], _ w: Int, _ h: Int, _ r: Int, reaching value: Bool) -> [Bool] {
        var b = a, c = a
        for y in 0..<h { for x in 0..<w where a[y * w + x] == value { for u in max(0, x - r)...min(w - 1, x + r) { b[y * w + u] = value } } }
        c = b
        for y in 0..<h { for x in 0..<w where b[y * w + x] == value { for v in max(0, y - r)...min(h - 1, y + r) { c[v * w + x] = value } } }
        return c
    }
    private static func blurred(_ a: [Bool], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var row = [Float](repeating: 0, count: w * h), out = row
        for y in 0..<h { for x in 0..<w { var s: Float = 0; for u in max(0, x - r)...min(w - 1, x + r) where a[y * w + u] { s += 1 }; row[y * w + x] = s } }
        for y in 0..<h { for x in 0..<w { var s: Float = 0; for v in max(0, y - r)...min(h - 1, y + r) { s += row[v * w + x] }; out[y * w + x] = s } }
        return out
    }
}
