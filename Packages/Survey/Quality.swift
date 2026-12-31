import Foundation

/// Contrôle d'un scan : où il est sûr, et où il faut repasser. Réglé contre un scanner laser, sans rien promettre sur la dérive d'ensemble.
public struct Quality: Sendable {
    public enum Grade: Int, CaseIterable, Sendable, Identifiable {
        case sure, fair, weak
        public var id: Int { rawValue }
        public var title: String { switch self { case .sure: "Sûr"; case .fair: "Moyen"; case .weak: "À revoir" } }
    }
    /// Un niveau par point de la surface.
    public let grades: [Grade]
    /// Part de la surface à chaque niveau.
    public let shares: [Double]

    public init(_ s: Skin, voxel: Double) {
        let signs = Signs(s, voxel: voxel), g = s.positions.indices.map { Self.grade(border: signs.border[$0], rough: signs.rough[$0], seen: Float(s.colours[$0].w) / 255) }
        var area = [Double](repeating: 0, count: 3)
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let t = (Int(s.triangles[i]), Int(s.triangles[i + 1]), Int(s.triangles[i + 2])), a = s.positions[t.0], l = Double(length(crossed(s.positions[t.1] - a, s.positions[t.2] - a)))
            for k in [t.0, t.1, t.2] { area[g[k].rawValue] += l }
        }
        let total = max(area.reduce(0, +), 1e-12)
        grades = g; shares = area.map { $0 / total }
    }
    /// Près d'un bord, sur une surface épaisse ou à peine vue, l'écart au laser grandit.
    static func grade(border: Float, rough: Float, seen: Float) -> Grade {
        let v = -0.10 * log(max(border, 0.01) / 0.1) + 0.24 * log(max(rough, 0.0005) / 0.002) - 0.19 * seen
        return v < -0.42 ? .sure : v < -0.05 ? .fair : .weak
    }
    /// Écart au laser constaté à ce niveau sur 30 pièces, en mètres et arrondi vers le haut : une fois sur deux, et neuf fois sur dix.
    public static func gap(_ g: Grade, _ shape: Capture.Shape) -> (usual: Double, most: Double) {
        switch (g, shape) {
        case (.sure, .scanned): (0.007, 0.021); case (.fair, .scanned): (0.009, 0.033); case (.weak, .scanned): (0.017, 0.043)
        case (.sure, .straight): (0.005, 0.014); case (.fair, .straight): (0.007, 0.024); case (.weak, .straight): (0.013, 0.038)
        }
    }
    /// Niveau de l'endroit touché.
    public func grade(at p: V3, on s: Skin) -> Grade? {
        let o = F3(Float(p.x), Float(p.y), Float(p.z))
        var best = Float(0.0025), found: Grade?
        for i in s.positions.indices where i < grades.count { let e = s.positions[i] - o, d = dotted(e, e); if d < best { best = d; found = grades[i] } }
        return found
    }
}

/// Ce que la surface elle-même dit de sa justesse, endroit par endroit, sans rien d'autre à côté.
struct Signs: Sendable {
    /// Distance au bord ou au trou le plus proche, le long de la surface, en mètres.
    var border: [Float]
    /// Épaisseur de la surface sur quelques centimètres : grain, arête, ou deux passages qui ne tombent pas au même endroit.
    var rough: [Float]
    static let farthest: Float = 0.6, thickest: Float = 0.04

    init(_ s: Skin, voxel: Double) { border = Self.borders(s); rough = Self.roughness(s, Float(voxel)) }

    private static func borders(_ s: Skin) -> [Float] {
        // Autour d'un point entouré de triangles, chaque voisin est une fois devant et une fois derrière : la somme s'annule. Au bord, non.
        func mark(_ i: UInt32) -> UInt64 { var h = (UInt64(i) &+ 1) &* 0x9E37_79B9_7F4A_7C15; h ^= h >> 29; return h &* 0xBF58_476D_1CE4_E5B9 }
        let t = s.triangles
        var sum = [UInt64](repeating: 0, count: s.positions.count)
        for i in stride(from: 0, to: t.count, by: 3) { for k in 0..<3 { sum[Int(t[i + k])] &+= mark(t[i + (k + 1) % 3]) &- mark(t[i + (k + 2) % 3]) } }
        var far = sum.map { $0 == 0 ? farthest : 0 }
        // La distance avance d'un triangle à l'autre, dans un sens puis dans l'autre, jusqu'à ne plus changer.
        s.positions.withUnsafeBufferPointer { p in t.withUnsafeBufferPointer { t in far.withUnsafeMutableBufferPointer { far in
            let n = t.count / 3
            for round in 0..<80 {
                var isMoving = false
                for j in 0..<n {
                    let i = (round % 2 == 0 ? j : n - 1 - j) * 3
                    for k in 0..<3 {
                        let a = Int(t[i + k]), b = Int(t[i + (k + 1) % 3]), e = far[a] - far[b]
                        guard abs(e) > 0.002 else { continue }
                        let l = length(p[a] - p[b])
                        if e > l + 0.0005 { far[a] = far[b] + l; isMoving = true } else if -e > l + 0.0005 { far[b] = far[a] + l; isMoving = true }
                    }
                }
                if !isMoving { break }
            }
        } } }
        return far
    }

    /// Un endroit tous les 4 cm et par côté regardé : écart des points voisins au plan de la surface, dans un petit cylindre.
    private static func roughness(_ s: Skin, _ voxel: Float) -> [Float] {
        struct Cell: Hashable { var x: Int32, y: Int32, z: Int32 }
        struct Side: Hashable { var cell: Cell, way: Int8 }
        let size: Float = 0.04, reach = max(0.02, 2 * voxel), high: Float = 0.08
        @Sendable func cell(_ p: F3) -> Cell { let q = (p / size).rounded(.down); return Cell(x: Int32(q.x), y: Int32(q.y), z: Int32(q.z)) }
        var cells: [Cell: [Int32]] = [:], sides: [Side: Int32] = [:], heads: [Int32] = []
        var owner = [Int32](repeating: 0, count: s.positions.count)
        cells.reserveCapacity(s.positions.count / 12)
        for i in s.positions.indices {
            let c = cell(s.positions[i]), n = s.normals[i], a = F3(abs(n.x), abs(n.y), abs(n.z)), k = a.x > a.y && a.x > a.z ? 0 : a.y > a.z ? 1 : 2
            let side = Side(cell: c, way: Int8(k * 2 + (n[k] < 0 ? 1 : 0)))
            cells[c, default: []].append(Int32(i))
            if let h = sides[side] { owner[i] = h } else { sides[side] = Int32(heads.count); owner[i] = Int32(heads.count); heads.append(Int32(i)) }
        }
        // Le point le plus au milieu parle pour son morceau.
        var sum = [F3](repeating: .zero, count: heads.count), count = [Float](repeating: 0, count: heads.count), near = [Float](repeating: .infinity, count: heads.count)
        for i in s.positions.indices { let h = Int(owner[i]); sum[h] += s.positions[i]; count[h] += 1 }
        for i in s.positions.indices { let h = Int(owner[i]), e = s.positions[i] - sum[h] / count[h], d = dotted(e, e); if d < near[h] { near[h] = d; heads[h] = Int32(i) } }
        var out = [Float](repeating: thickest, count: heads.count)
        let list = heads, table = cells, lot = 512, wide = Int32((max(reach, high) / size).rounded(.up))
        out.withUnsafeMutableBufferPointer { raw in
            nonisolated(unsafe) let out = raw
            DispatchQueue.concurrentPerform(iterations: (list.count + lot - 1) / lot) { part in
                for h in part * lot..<min(list.count, (part + 1) * lot) {
                    let p = s.positions[Int(list[h])], n = s.normals[Int(list[h])], c = cell(p)
                    var a: Float = 0, b: Float = 0, m: Float = 0
                    for z in -wide...wide { for y in -wide...wide { for x in -wide...wide {
                        // Une case loin de l'axe du cylindre ne peut rien donner.
                        let middle = (F3(Float(c.x + x), Float(c.y + y), Float(c.z + z)) + F3(repeating: 0.5)) * size - p, up = dotted(middle, n)
                        guard dotted(middle, middle) - up * up < (reach + 0.0347) * (reach + 0.0347), let q = table[Cell(x: c.x + x, y: c.y + y, z: c.z + z)] else { continue }
                        for i in q {
                            let v = s.positions[Int(i)] - p, e = dotted(v, n)
                            guard abs(e) < high, dotted(v, v) - e * e < reach * reach else { continue }
                            a += e; b += e * e; m += 1
                        }
                    } } }
                    if m >= 4 { out[h] = min(thickest, max(0, b / m - a / m * (a / m)).squareRoot()) }
                }
            }
        }
        return owner.map { out[Int($0)] }
    }
}
