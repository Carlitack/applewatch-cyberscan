import Foundation

/// Partie privée d'un scan : ce qui se trouve dans cette boule disparaît de la surface, et de toutes les photos qui la montrent.
public struct Veil: Codable, Sendable, Equatable {
    public var centre: V3, radius: Double
    public init(centre: V3, radius: Double) { self.centre = centre; self.radius = radius }
    /// Un peu plus large sur les photos : leur place est connue à quelques millimètres près.
    var reach: Double { radius * 1.05 + 0.02 }
    public func holds(_ p: V3) -> Bool { norm(p - centre) < radius }

    /// Faux si aucune de ces parties ne peut être sur la photo : inutile de l'ouvrir.
    public static func mayShow(_ veils: [Veil], _ v: Viewpoint) -> Bool {
        let e = Painter.Eye(v.camera)
        return veils.contains { b in
            let r = Float(b.reach), c = F3(b.centre), s = e.see(c)
            if length(c - e.o) < r * 1.5 { return true }
            guard dotted(c - e.o, e.z) < r else { return false }
            // Trop près du plan de l'objectif, la projection s'envole.
            guard s.z > r * 1.2 else { return true }
            let spare = r / (s.z - r) * max(e.fx, e.fy) * 1.5 + 16
            return s.x > -spare && s.y > -spare && s.x < Float(v.width) + spare && s.y < Float(v.height) + spare
        }
    }
    /// Un seul gris, sans rien de l'image d'origine. Vrai si la photo a changé.
    /// `skin` : la surface sans les parties cachées. Ce qui passe devant une boule reste visible ; là où elle ne dit rien, on cache.
    public static func hide(_ veils: [Veil], in rgb: inout [UInt8], view: Viewpoint, behind skin: Skin) -> Bool {
        let w = view.width, h = view.height, side = Painter.coarse, e = Painter.Eye(view.camera)
        guard w >= side, h >= side, rgb.count == w * h * 3 else { return false }
        let balls = veils.map { (F3($0.centre) - e.o, Float($0.reach)) }.filter { c, r in length(c) < r || dotted(c, e.z) < r }
        guard !balls.isEmpty else { return false }
        let cw = w / side, ch = h / side, depth = Painter.depth(skin, e, cw, ch)
        // Demi-diagonale d'un carreau, pour ne jamais rogner un bord.
        let spare = Float(side) * 0.75 / min(e.fx, e.fy)
        var isChanged = false
        for by in 0...(h - 1) / side { for bx in 0...(w - 1) / side {
            let u = (Float(bx * side) + Float(side) / 2 - e.cx) / e.fx, v = (Float(by * side) + Float(side) / 2 - e.cy) / e.fy, ray = e.x * u - e.y * v - e.z, l = length(ray), d = ray / l
            var front: Float = 0
            for y in max(0, by - 1)...max(0, min(ch - 1, by + 1)) where y < ch { for x in max(0, bx - 1)...max(0, min(cw - 1, bx + 1)) where x < cw { front = max(front, depth[y * cw + x]) } }
            let isHidden = balls.contains { c, r in
                if length(c) < r { return true }
                let t = dotted(c, d), off = max(0, dotted(c, c) - t * t).squareRoot()
                guard t > 0, off < r + spare * t else { return false }
                let entry = (t - max(0, r * r - off * off).squareRoot()) / l
                return front > entry - 0.05
            }
            guard isHidden else { continue }
            isChanged = true
            for y in by * side..<min(h, (by + 1) * side) { for k in (y * w + bx * side) * 3..<(y * w + min(w, (bx + 1) * side)) * 3 { rgb[k] = 48 } }
        } }
        return isChanged
    }
}

extension Skin {
    /// Sans ce qui est caché.
    public func veiled(_ v: [Veil]) -> Skin { v.isEmpty ? self : kept { let p = V3(positions[$0]); return !v.contains { $0.holds(p) } } }
    /// Pour la pose des photos : à la place de chaque partie cachée, une boule pleine. Rien de gris ne se pose alors sur le mur de derrière.
    public func screened(_ v: [Veil]) -> Skin {
        var out = veiled(v)
        let turns = 24, rows = 12
        for b in v {
            let first = UInt32(out.positions.count), r = Float(b.reach + 0.01), c = F3(b.centre)
            for y in 0...rows { for x in 0..<turns {
                let a = Float(y) / Float(rows) * .pi, t = Float(x) / Float(turns) * 2 * .pi, n = F3(sin(a) * cos(t), cos(a), sin(a) * sin(t))
                // Les facettes d'une boule passent un peu en dedans : on l'agrandit d'autant.
                out.positions.append(c + n * r * 1.02); out.normals.append(n); out.colours.append([48, 48, 48, 0])
            } }
            for y in 0..<rows { for x in 0..<turns {
                let p = first + UInt32(y * turns + x), q = first + UInt32(y * turns + (x + 1) % turns), s = p + UInt32(turns), u = q + UInt32(turns)
                out.triangles += [p, q, s, q, u, s]
            } }
        }
        return out
    }
}
