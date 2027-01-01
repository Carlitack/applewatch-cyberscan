import Foundation

/// Visite d'un scan de photo en photo : chacune est regardée de l'endroit exact où elle a été prise, donc nette et sans déformation.
public struct Visit: Sendable {
    public let views: [Viewpoint]
    public private(set) var at: Int
    public var view: Viewpoint { views[at] }

    /// Commence par la photo la plus droite, à hauteur d'yeux, qui regarde le plus vers le milieu du scan.
    public init?(_ v: [Viewpoint], middle: V3) {
        guard !v.isEmpty else { return nil }
        views = v; at = 0
        at = v.indices.min { rank($0, middle) < rank($1, middle) } ?? 0
    }
    private func rank(_ i: Int, _ middle: V3) -> Double {
        let e = middle - eye(i), flat = V3(e.x, 0, e.z), g = gaze(i)
        // Le plus de recul possible, sans regarder ses pieds.
        return abs(g.y) * 2 - min(3, norm(flat)) * 0.4 + (norm(flat) > 0.1 ? Self.angle(V3(g.x, 0, g.z), flat) : 1)
    }
    public func eye(_ i: Int) -> V3 { views[i].camera.pose.center }
    /// Direction regardée par une photo.
    public func gaze(_ i: Int) -> V3 { let z = views[i].camera.pose.z; return V3(-z.x, -z.y, -z.z) }
    /// Haut de l'image tenue droite : l'iPhone a pu être tenu debout ou couché.
    public func up(_ i: Int) -> V3 {
        let p = views[i].camera.pose
        return [p.y, p.y * -1, p.x, p.x * -1].max { $0.y < $1.y } ?? p.y
    }
    /// Vrai si la photo est tenue debout.
    public func isUpright(_ i: Int) -> Bool { let p = views[i].camera.pose; return abs(p.x.y) > abs(p.y.y) }
    private static func angle(_ a: V3, _ b: V3) -> Double { let l = norm(a) * norm(b); return l > 1e-9 ? acos(max(-1, min(1, dot(a, b) / l))) : 0 }

    public mutating func go(to i: Int) { if views.indices.contains(i) { at = i } }

    /// La photo qui montre le mieux un endroit : bien au milieu, ni de trop près ni de trop loin. `isClear` : rien ne le cache depuis là.
    public func best(showing p: V3, isClear: (V3) -> Bool = { _ in true }) -> Int? {
        let ranked = views.indices.compactMap { i -> (Int, Double)? in
            guard i != at else { return nil }
            let c = views[i].camera, e = p - c.pose.center, far = -dot(e, c.pose.z)
            guard far > 0.35 else { return nil }
            let u = dot(e, c.pose.x) / far * c.fx / c.cx, v = dot(e, c.pose.y) / far * c.fy / c.cy
            guard abs(u) < 0.7, abs(v) < 0.7 else { return nil }
            return (i, u * u + v * v + abs(log(far / 1.5)) + Self.angle(gaze(i), gaze(at)) * 0.2)
        }.sorted { $0.1 < $1.1 }
        // Le calcul de ce qui cache est lent : seules les meilleures sont vérifiées.
        return ranked.prefix(12).first { isClear(eye($0.0)) }?.0
    }
    /// La photo voisine en tournant sur place, vers la gauche ou la droite. Vide s'il n'y en a pas de ce côté.
    public func beside(isLeft: Bool) -> Int? {
        let g = gaze(at), turn = { (v: V3) -> Double in atan2(g.x * v.z - g.z * v.x, g.x * v.x + g.z * v.z) * (isLeft ? -1 : 1) }
        return views.indices.compactMap { i -> (Int, Double)? in
            guard i != at else { return nil }
            let a = turn(gaze(i)), far = norm(eye(i) - eye(at))
            guard a > 0.26, a < 1.4 else { return nil }
            return (i, abs(a - 0.6) + far * 0.8 + abs(gaze(i).y - g.y) * 0.8)
        }.min { $0.1 < $1.1 }?.0
    }
    /// La photo un peu plus loin dans la direction regardée, et qui regarde encore par là.
    public var ahead: Int? {
        let g = gaze(at), l = max(1e-6, (g.x * g.x + g.z * g.z).squareRoot()), way = V3(g.x / l, 0, g.z / l)
        return views.indices.compactMap { i -> (Int, Double)? in
            guard i != at else { return nil }
            let e = eye(i) - eye(at), step = dot(e, way), aside = norm(V3(e.x, 0, e.z) - way * step), a = Self.angle(gaze(i), g)
            guard step > 0.25, aside < step, a < 1 else { return nil }
            return (i, abs(step - 0.7) + aside + a)
        }.min { $0.1 < $1.1 }?.0
    }
}
