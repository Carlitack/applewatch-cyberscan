import Foundation

/// Mouvements de caméra d'une vidéo, calculés d'avance : même vidéo à chaque fois, sans à-coup.
public struct Film: Sendable, Equatable {
    /// Une image : où est l'œil, et ce qu'il regarde.
    public struct Shot: Sendable, Equatable {
        public var eye: F3, target: F3
        public init(eye: F3, target: F3) { self.eye = eye; self.target = target }
    }
    public static let rate = 30
    /// Angle de vue vertical, en degrés.
    public static let field: Float = 50
    public var shots: [Shot]
    public var seconds: Double { Double(shots.count) / Double(Self.rate) }

    /// Départ et arrivée en douceur.
    static func eased(_ t: Float) -> Float { t * t * (3 - 2 * t) }

    /// Un tour complet autour de la boîte, d'assez loin pour que tout tienne. `ratio` : largeur sur hauteur de l'image.
    public static func around(_ low: F3, _ high: F3, ratio: Float, seconds: Double = 12) -> Film {
        let m = (low + high) / 2, r = max(0.05, length(high - low) / 2), half = tan(field / 2 * .pi / 180), narrow = atan(half * min(1, ratio))
        let far = r / sin(narrow) * 1.02, n = max(2, Int(seconds * Double(rate)))
        return Film(shots: (0..<n).map { i in
            let t = Float(i) / Float(n), a = 2 * Float.pi * t + 0.6, up = (38 + 10 * cos(2 * .pi * t)) * .pi / 180
            return Shot(eye: m + F3(cos(up) * sin(a), sin(up), cos(up) * cos(a)) * far, target: m)
        })
    }

    /// Chaque pièce l'une après l'autre, à hauteur d'œil, depuis le coin qui en montre le plus.
    public static func rooms(_ plan: FloorPlan, storey: Int? = nil, each: Double = 4.5) -> Film {
        var out: [Shot] = []
        for r in plan.rooms where (storey == nil || r.storey == storey) && r.area > 0.8 {
            let c = r.outline, eye = min(1.55, r.height * 0.62), tall = plan.items.filter { $0.room == r.id && $0.height > 0.9 }
            var best = (from: r.center, to: r.center, far: -1.0)
            for p in c { for q in c {
                let d = norm(q - p)
                guard d > best.far else { continue }
                // On recule jusque près du coin, sans entrer dans un mur ni dans une armoire.
                for k in [0.16, 0.24, 0.32, 0.42] {
                    let s = p + (q - p) * k
                    guard r.contains(s), !tall.contains(where: { Self.isInside(s, $0) }) else { continue }
                    best = (s, q, d)
                    break
                }
            } }
            let way = best.far > 0 ? atan2(best.to.y - best.from.y, best.to.x - best.from.x) : 0, n = Int(each * Double(rate)), y = Float(r.base + eye)
            for i in 0..<n {
                let a = way + Double(eased(Float(i) / Float(n - 1)) - 0.5) * 1.15
                let e = F3(Float(best.from.x), y, Float(best.from.y))
                out.append(Shot(eye: e, target: e + F3(Float(cos(a)), -0.13, Float(sin(a)))))
            }
        }
        return Film(shots: out)
    }
    private static func isInside(_ p: V2, _ i: FloorPlan.Item) -> Bool {
        let d = p - i.center, u = V2(cos(i.angle), sin(i.angle))
        return abs(dotted(d, u)) < i.size.x / 2 + 0.25 && abs(dotted(d, V2(-u.y, u.x))) < i.size.y / 2 + 0.25
    }

    /// Le chemin pris pendant le scan, d'après la position de chaque photo. Les tremblements de la main sont lissés.
    public static func path(_ views: [Viewpoint]) -> Film {
        guard views.count > 3 else { return Film(shots: []) }
        let eyes = views.map { F3(Float($0.camera.pose.center.x), Float($0.camera.pose.center.y), Float($0.camera.pose.center.z)) }
        let ways = views.map { v in -F3(Float(v.camera.pose.z.x), Float(v.camera.pose.z.y), Float(v.camera.pose.z.z)) }
        // Le temps suit la distance et l'angle parcourus : un arrêt de dix secondes ne fige pas la vidéo.
        var at: [Float] = [0]
        for i in 1..<views.count { at.append(at[i - 1] + length(eyes[i] - eyes[i - 1]) + 0.6 * acos(max(-1, min(1, dotted(ways[i], ways[i - 1])))) + 0.01) }
        let all = at[at.count - 1], seconds = max(6, min(60, Double(all) / 0.55)), n = Int(seconds * Double(rate)), wide = all / Float(seconds) * 0.7
        var first = 0
        return Film(shots: (0..<n).map { i in
            let s = all * Float(i) / Float(n - 1)
            while first < at.count - 1, at[first] < s - 3 * wide { first += 1 }
            var eye = F3.zero, way = F3.zero, sum: Float = 0
            for k in first..<at.count {
                let d = (at[k] - s) / wide
                if d > 3 { break }
                let w = exp(-d * d / 2)
                eye += eyes[k] * w; way += ways[k] * w; sum += w
            }
            // Un grand vide entre deux photos : la plus proche.
            if sum < 1e-4 || length(way) < 1e-4 { let k = at.indices.min { abs(at[$0] - s) < abs(at[$1] - s) } ?? 0; return Shot(eye: eyes[k], target: eyes[k] + ways[k]) }
            eye /= sum
            return Shot(eye: eye, target: eye + way / length(way))
        })
    }
}
