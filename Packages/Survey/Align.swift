import Foundation

/// Met deux scans du même endroit l'un sur l'autre sans rien demander, quand les murs suffisent à le dire.
extension Joiner {
    /// Vide si l'endroit n'a pas de murs, ou si deux façons de le tourner se valent : il faut alors montrer deux points.
    public func guessed() -> Match? {
        let a = Double(base.wallAngle), b = Double(other.wallAngle), first = Profile(base, turned: -a)
        guard first.isUsable else { return nil }
        var tries: [(quarter: Int, motion: Motion, share: Double)] = []
        for quarter in 0..<4 {
            let spin = Double(quarter) * .pi / 2, second = Profile(other, turned: spin - b)
            guard second.isUsable, let up = first.shifts(1, to: second, most: 1).first else { return nil }
            var best: (Motion, Double)?
            for x in first.shifts(0, to: second, most: 4) { for z in first.shifts(2, to: second, most: 4) {
                // Dans le repère des murs, l'autre scan ne fait que glisser. On revient ensuite à celui du premier scan.
                let m = Motion(yaw: a - b + spin, shift: Motion(yaw: a).turned(V3(x, up, z))), share = covered(m)
                if share > (best?.1 ?? 0.1) { best = (m, share) }
            } }
            if let best { tries.append((quarter, best.0, best.1)) }
        }
        tries.sort { $0.share > $1.share }
        let found = tries.prefix(3).compactMap { t in try? refined(t.motion) }.sorted { $0.common / ($0.gap + 0.005) > $1.common / ($1.gap + 0.005) }
        guard let best = found.first, !best.isLoose, best.common > 0.25 * min(base.area, other.area) else { return nil }
        // Une pièce vide et rectangulaire se superpose aussi à elle-même après un demi-tour.
        if found.count > 1, found[1].common > 0.93 * best.common, found[1].gap < 1.25 * best.gap + 0.003 { return nil }
        return best
    }
    /// Part de l'autre scan posée sur le premier.
    private func covered(_ m: Motion) -> Double {
        let n = other.positions.count, k = max(1, n / 4000)
        var hits = 0, all = 0
        for i in stride(from: 0, to: n, by: k) {
            let p = m.applied(to: V3(other.positions[i])), q = m.turned(V3(other.normals[i]))
            all += 1
            if coarse.nearest(F3(p), F3(q), within: 0.12) != nil { hits += 1 }
        }
        return Double(hits) / Double(max(1, all))
    }

    /// Surface tournée vers chacun des six côtés, tranche par tranche.
    private struct Profile {
        static let bin = 0.02
        var low = V3.zero, bars: [[Double]] = []
        /// Des murs dans deux directions, et un sol ou un plafond.
        var isUsable: Bool { bars.count == 6 && [0, 1, 2].allSatisfy { (bars[$0 * 2] + bars[$0 * 2 + 1]).reduce(0, +) > 0.5 } }

        init(_ s: Skin, turned angle: Double) {
            let t = s.turned(Float(angle)), b = t.bounds, size = V3(b.max - b.min)
            guard !t.isEmpty, size.max() < 200 else { return }
            low = V3(b.min)
            bars = (0..<6).map { [Double](repeating: 0, count: Int(size[$0 / 2] / Self.bin) + 1) }
            for i in stride(from: 0, to: t.triangles.count, by: 3) {
                let p = t.positions[Int(t.triangles[i])], q = t.positions[Int(t.triangles[i + 1])], r = t.positions[Int(t.triangles[i + 2])], c = crossed(q - p, r - p), l = length(c)
                guard l > 0 else { continue }
                for k in 0..<3 where abs(c[k]) > 0.85 * l {
                    let at = Int(((Double(p[k]) + Double(q[k]) + Double(r[k])) / 3 - low[k]) / Self.bin), side = k * 2 + (c[k] > 0 ? 0 : 1)
                    if bars[side].indices.contains(at) { bars[side][at] += Double(l) / 2 }
                }
            }
            // Un mur bruité s'étale : quelques centimètres de part et d'autre comptent encore. La racine empêche un seul grand mur de décider de tout.
            bars = bars.map { v in v.indices.map { i in
                var sum = 0.0
                for k in -3...3 where v.indices.contains(i + k) { sum += v[i + k] * Double(4 - abs(k)) / 16 }
                return sum.squareRoot()
            } }
        }
        /// Déplacements de l'autre scan le long de cet axe qui superposent le mieux les surfaces, du meilleur au moins bon.
        func shifts(_ axis: Int, to o: Profile, most: Int) -> [Double] {
            let n = bars[axis * 2].count, m = o.bars[axis * 2].count
            var score = [Double](repeating: 0, count: n + m - 1)
            for side in [axis * 2, axis * 2 + 1] {
                let a = bars[side], b = o.bars[side]
                for i in 0..<m where b[i] > 0 { for j in 0..<n where a[j] > 0 { score[j - i + m - 1] += a[j] * b[i] } }
            }
            var out: [Int] = []
            for _ in 0..<most {
                // Deux essais à moins de 10 cm l'un de l'autre s'ajusteraient au même endroit.
                guard let k = score.indices.filter({ i in out.allSatisfy { abs($0 - i) > 5 } }).max(by: { score[$0] < score[$1] }), score[k] > 0 else { break }
                out.append(k)
            }
            return out.map { Double($0 - m + 1) * Self.bin + low[axis] - o.low[axis] }
        }
    }
}

extension Skin {
    /// Posé dans le repère d'un autre scan.
    public func moved(by m: Joiner.Motion) -> Skin {
        var out = turned(Float(m.yaw))
        let s = F3(m.shift)
        for i in out.positions.indices { out.positions[i] += s }
        return out
    }
}
