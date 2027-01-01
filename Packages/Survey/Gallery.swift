import Foundation

/// Ce que les photos d'un scan montrent déjà. Pour un rendu réaliste, chaque endroit doit se voir sur plusieurs photos, prises de places différentes.
public struct Gallery: Sendable, Equatable {
    /// En dessous, un endroit sera flou ou déformé.
    public static let enough = 3
    /// Part de la surface relevée qui a assez de photos, de 0 à 1.
    public private(set) var share = 0.0
    /// Endroits d'un demi-mètre qui en manquent.
    public private(set) var spots: [CoverageMap.Gap] = []

    /// Vide tant qu'il n'y a ni photo ni surface.
    public init?(_ views: [Viewpoint], _ coverage: Coverage) { self.init(views, cells: coverage.cells) }
    init?(_ views: [Viewpoint], cells: Set<SIMD3<Int32>>) {
        guard !views.isEmpty, !cells.isEmpty else { return nil }
        let pitch = Double(Coverage.pitch)
        let places = cells.map { c in V3(Double(c.x) + 0.5, Double(c.y) + 0.5, Double(c.z) + 0.5) * pitch }
        let counts = Self.counts(views, places)
        struct Column { var all = 0, weak = 0, sum = V2.zero }
        var columns: [SIMD2<Int32>: Column] = [:], good = 0
        for (i, p) in places.enumerated() {
            let key = SIMD2<Int32>(Int32((p.x * 2).rounded(.down)), Int32((p.z * 2).rounded(.down)))
            var c = columns[key] ?? Column()
            c.all += 1
            if counts[i] >= Self.enough { good += 1 } else { c.weak += 1; c.sum += V2(p.x, p.z) }
            columns[key] = c
        }
        share = Double(good) / Double(places.count)
        // Quelques cubes isolés ne valent pas un détour.
        for c in columns.values where c.weak >= 15 && c.weak * 2 >= c.all {
            spots.append(CoverageMap.Gap(at: c.sum / Double(c.weak), length: 0.5))
        }
    }

    /// Nombre de photos où chaque endroit se voit, sans rien devant.
    private static func counts(_ views: [Viewpoint], _ places: [V3]) -> [Int] {
        let columns = 48
        var out = [Int](repeating: 0, count: places.count)
        var seen: [(place: Int, bin: Int, far: Double)] = []
        for v in views where v.width > 0 && v.height > 0 {
            let c = v.camera, p = c.pose, side = Double(v.width) / Double(columns), rows = Int((Double(v.height) / side).rounded(.up))
            var near = [Double](repeating: .infinity, count: columns * rows)
            seen.removeAll(keepingCapacity: true)
            for (i, q) in places.enumerated() {
                let e = q - p.center, far = -dot(e, p.z)
                guard far > 0.15, far < 5 else { continue }
                let x = (c.cx + c.fx * dot(e, p.x) / far) / side, y = (c.cy - c.fy * dot(e, p.y) / far) / side
                guard x >= 0, y >= 0, x < Double(columns), y < Double(rows) else { continue }
                let u = Int(x), w = Int(y)
                seen.append((i, w * columns + u, far))
                // De près, un cube de 10 cm couvre plusieurs cases : il cache bien ce qui est derrière.
                let r = min(6, Int(0.05 * c.fx / far / side))
                for b in max(0, w - r)...min(rows - 1, w + r) {
                    for a in max(0, u - r)...min(columns - 1, u + r) where far < near[b * columns + a] { near[b * columns + a] = far }
                }
            }
            for s in seen where s.far <= near[s.bin] * 1.12 + 0.12 { out[s.place] += 1 }
        }
        return out
    }
    /// L'endroit le plus proche où reprendre des photos.
    public func way(from eye: V2, aim: Double) -> Way? { Way.nearest(spots, from: eye, aim: aim) }
}
