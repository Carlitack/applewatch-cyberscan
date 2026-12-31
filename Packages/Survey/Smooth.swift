import Foundation

extension Skin {
    /// La surface telle qu'on la garde : sans miettes, sans le grain du LiDAR, et sans mur en double.
    public func finished(voxel: Float) -> Skin { cleaned(faint: 24).smoothed(most: voxel * 0.6).single(voxel: voxel).cleaned(faint: 24) }

    /// Efface le grain sans déplacer les murs ni arrondir les angles.
    ///
    /// Chaque point glisse le long de sa direction, vers les plans de ses voisins tournés du même côté. Ce que l'un gagne, l'autre le perd :
    /// la position moyenne d'un mur ne change pas, et une surface ronde garde son rayon. Aucun point ne bouge de plus de `most` mètres.
    public func smoothed(most: Float, passes: Int = 8) -> Skin {
        let n = calmed(), count = positions.count
        guard most > 0, n.count == count, !triangles.isEmpty else { return self }
        var out = self, slide = [Float](repeating: 0, count: count), push = slide, weight = slide
        for _ in 0..<passes {
            triangles.withUnsafeBufferPointer { t in n.withUnsafeBufferPointer { n in out.positions.withUnsafeBufferPointer { p in
                push.withUnsafeMutableBufferPointer { push in weight.withUnsafeMutableBufferPointer { weight in
                    for i in 0..<count { push[i] = 0; weight[i] = 0 }
                    func share(_ a: Int, _ b: Int) {
                        let w = (dotted(n[a], n[b]) - 0.75) * 4
                        guard w > 0 else { return }
                        let h = w * dotted(n[a] + n[b], p[b] - p[a]) / 2
                        push[a] += h; push[b] -= h; weight[a] += w; weight[b] += w
                    }
                    for i in stride(from: 0, to: t.count - 2, by: 3) {
                        let a = Int(t[i]), b = Int(t[i + 1]), c = Int(t[i + 2])
                        share(a, b); share(b, c); share(c, a)
                    }
                } }
            } } }
            for i in 0..<count where weight[i] > 0 {
                slide[i] = max(-most, min(most, slide[i] + 0.7 * push[i] / weight[i]))
                out.positions[i] = positions[i] + n[i] * slide[i]
            }
        }
        out.normals = n
        return out
    }
}
