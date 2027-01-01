import Foundation

/// Le scan en cours, réduit à ce qu'une montre peut dessiner : vu du dessus, en mètres, x vers la droite et z vers le bas.
public struct WristPlan: Sendable {
    public private(set) var walls: [(V2, V2)] = [], openings: [(V2, V2)] = [], missing: [(V2, V2)] = []
    public private(set) var items: [[V2]] = []
    /// Milieux des carreaux de sol, vus et manquants, et leur côté.
    public private(set) var floor: [V2] = [], gaps: [V2] = []
    public static let tile = LiveRoom.tile
    /// Au-delà, le dessin n'y gagne rien et le message s'alourdit.
    static let most = 300

    /// Vide tant que rien n'est connu. `holes` et `map` n'existent que pour le scan libre.
    public init?(_ scans: [RoomScan], holes: [[V3]] = [], map: CoverageMap? = nil) {
        func flat(_ p: V3) -> V2 { V2(p.x, p.z) }
        for s in scans.map(\.tidied) {
            for f in s.surfaces where abs(f.pose.x.y) < 0.5 {
                let e = f.pose.x * (f.width / 2), line = (flat(f.pose.center - e), flat(f.pose.center + e))
                switch f.kind {
                case .wall: if f.width > 0.1 { walls.append(line) }
                case .opening: openings.append(line)
                case .floor: break
                }
            }
            for o in s.objects {
                let a = flat(o.pose.x) * (o.size.x / 2), b = flat(o.pose.z) * (o.size.z / 2), c = flat(o.pose.center)
                items.append([c - a - b, c + a - b, c + a + b, c - a + b])
            }
        }
        /// Un seul carreau par endroit : les trous d'un mur se superposent, vus du dessus.
        var known: Set<SIMD2<Int32>> = []
        func isNew(_ p: V2) -> Bool { known.insert(SIMD2(Int32((p.x / 0.12).rounded()), Int32((p.y / 0.12).rounded()))).inserted }
        for h in holes where h.count == 4 {
            let low = h.map(\.y).min() ?? 0, high = h.map(\.y).max() ?? 0, middle = flat((h[0] + h[1] + h[2] + h[3]) / 4)
            if high - low < 0.05 { if gaps.count < Self.most, isNew(middle) { gaps.append(middle) } }
            else if missing.count < Self.most, isNew(middle) {
                let ends = h.map(flat), a = ends[0], b = ends.max { norm($0 - a) < norm($1 - a) } ?? a
                missing.append((a, b))
            }
        }
        if let map {
            // Carreaux de 10 cm réunis en carreaux du dessin.
            var tiles: Set<SIMD2<Int32>> = []
            for r in 0..<map.rows { for c in 0..<map.columns where map.tiles[r * map.columns + c] == .floor {
                let p = map.origin + V2(Double(c) + 0.5, Double(r) + 0.5) * 0.1
                tiles.insert(SIMD2(Int32((p.x / Self.tile).rounded(.down)), Int32((p.y / Self.tile).rounded(.down))))
            } }
            if tiles.count <= Self.most * 4 { floor = tiles.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map { V2(Double($0.x) + 0.5, Double($0.y) + 0.5) * Self.tile } }
        }
        guard !walls.isEmpty || !floor.isEmpty else { return nil }
    }
}
