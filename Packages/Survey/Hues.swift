import Foundation

/// Vraies couleurs des meubles et des sols, lues sur la surface du scan.
public struct Hues: Codable, Sendable, Equatable {
    /// De 0 à 1, en sRVB. `top` : le dessus, quand il n'est pas de la couleur des façades.
    public struct Hue: Codable, Sendable, Equatable { public var main: V3, top: V3? }
    public var items: [UUID: Hue] = [:], floors: [UUID: V3] = [:]
    public init() {}
}

extension Dollhouse.Matter {
    /// Ce qui prend la couleur du meuble. Poignées, pieds en métal, verre et céramique gardent la leur.
    func hue(_ h: Hues.Hue, _ k: FloorPlan.Item.Kind) -> V3? {
        switch k {
        case .toilet, .bathtub, .television, .fireplace, .stairs, .stove, .sink: return self == .worktop ? h.top : nil
        case .bed: return self == .duvet ? h.main : nil
        default: break
        }
        switch self {
        case .oak, .walnut, .lacquer, .plain, .fabric, .cushion: return h.main
        case .steel: return k == .refrigerator || k == .oven || k == .dishwasher ? h.main : nil
        case .worktop: return h.top
        default: return nil
        }
    }
}

extension FloorPlan {
    /// Couleurs relevées dans la surface gardée d'un scan. `turn` : angle dont elle a été tournée. Vide si le plan ne sait pas d'où il vient.
    public func hues(from s: Skin, turn: Double) -> Hues? {
        guard let mount, s.colours.count == s.positions.count, s.normals.count == s.positions.count, !s.isEmpty else { return nil }
        let back = Joiner.Motion(yaw: -turn), spin = Joiner.Motion(yaw: mount.turn), places = scanned
        struct Spot { var p: V3, up: Double, side: V2, c: SIMD4<UInt8> }
        let step = max(1, s.positions.count / 400_000)
        let spots = stride(from: 0, to: s.positions.count, by: step).map { i -> Spot in
            let n = spin.turned(back.turned(V3(s.normals[i])))
            return Spot(p: mount.spot(back.turned(V3(s.positions[i]))), up: n.y, side: V2(n.x, n.z), c: s.colours[i])
        }
        // Éclairage : un mur intérieur est presque toujours clair. Ce qui le rend sombre ou jaune vient des lampes.
        var wall = Median()
        for w in places.walls where !w.isCurved {
            let l = norm(w.end - w.start)
            guard l > 0.5 else { continue }
            let u = (w.end - w.start) / l, o = V2(-u.y, u.x)
            for q in spots where q.p.z > w.base + 0.3 && q.p.z < w.base + w.height - 0.1 {
                let r = V2(q.p.x, q.p.y) - w.start, t = dotted(r, u)
                if t > 0, t < l, abs(dotted(r, o)) < 0.05, abs(dotted(q.side, o)) > 0.9 { wall.add(q.c) }
            }
        }
        let light = Light(wall.count >= 200 ? wall.value : nil)
        var out = Hues()
        for i in places.items {
            var whole = Median(), top = Median(), front = Median()
            let ca = cos(i.angle), sa = sin(i.angle), half = i.size / 2
            for q in spots {
                let r = V2(q.p.x, q.p.y) - i.center
                guard abs(r.x * ca + r.y * sa) < half.x + 0.02, abs(r.y * ca - r.x * sa) < half.y + 0.02 else { continue }
                let z = q.p.z - i.base
                guard z < i.height + 0.03, q.p.z > 0.06 || i.base > 0.06 else { continue }
                whole.add(q.c)
                if q.up > 0.8, z > i.height * 0.35 { top.add(q.c) } else if abs(q.up) < 0.5 { front.add(q.c) }
            }
            let isFlat = i.kind == .table || i.kind == .bed, first = isFlat ? top : i.kind == .sofa || i.kind == .chair ? whole : front
            guard let m = [first, whole].first(where: { $0.count >= 40 }) else { continue }
            out.items[i.id] = Hue(main: light.corrected(m.value), top: top.count >= 40 ? light.corrected(top.value) : nil)
        }
        for r in places.rooms {
            var ground = Median()
            for q in spots where abs(q.p.z - r.base) < 0.04 && q.up > 0.9 && Polygon.contains(r.outline, V2(q.p.x, q.p.y)) { ground.add(q.c) }
            if ground.count >= 200 { out.floors[r.id] = light.corrected(ground.value) }
        }
        return out
    }
    private typealias Hue = Hues.Hue

    /// La couleur du milieu : un objet posé sur la table ne la change pas.
    private struct Median {
        private(set) var count = 0
        private var bins = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        mutating func add(_ c: SIMD4<UInt8>) { count += 1; for k in 0..<3 { bins[k][Int(c[k])] += 1 } }
        var value: V3 {
            var out = V3.zero
            for k in 0..<3 { var sum = 0; out[k] = Double(bins[k].firstIndex { sum += $0; return sum * 2 >= count } ?? 0) / 255 }
            return out
        }
    }
    private struct Light {
        private var gain = V3(repeating: 1.5)
        private static let wall = V3(0.90, 0.89, 0.87)
        init(_ measured: V3?) {
            guard let m = measured.map(Light.linear), m.min() > 0.005 else { return }
            let g = Light.linear(Light.wall) / m
            // Des lampes jaunes, pas un mur bleu : seule une lumière chaude est corrigée, et à moitié.
            let isWarm = m.x >= m.y * 0.97 && m.y >= m.z * 0.97, mean = min(4, max(0.7, g.sum() / 3)) * 0.85, tone = g / (g.sum() / 3)
            gain = isWarm ? V3(tone.x.squareRoot(), tone.y.squareRoot(), tone.z.squareRoot()) * mean : V3(repeating: min(3, 0.7 / m.max()))
        }
        func corrected(_ c: V3) -> V3 {
            var l = Light.linear(c) * gain
            let top = l.max()
            // Trop clair : la teinte reste, seule la force baisse.
            if top > 0.88 { l *= 0.88 / top }
            var out = V3.zero
            for k in 0..<3 { out[k] = max(0.05, l[k] <= 0.0031308 ? l[k] * 12.92 : 1.055 * pow(l[k], 1 / 2.4) - 0.055) }
            return out
        }
        private static func linear(_ c: V3) -> V3 { var o = V3.zero; for k in 0..<3 { o[k] = c[k] <= 0.04045 ? c[k] / 12.92 : pow((c[k] + 0.055) / 1.055, 2.4) }; return o }
    }
}

extension Grain {
    /// Le même motif, d'une autre couleur : les fils et les veines restent.
    public static func tinted(_ pixels: [UInt8], _ m: Dollhouse.Matter, _ hue: V3) -> [UInt8] {
        let base = Grain(m).colour
        // Une table par couleur : pas de calcul à virgule pour chaque pixel.
        let tables = (0..<3).map { k in (0..<256).map { UInt8(max(0, min(255, (Double($0) * hue[k] / max(0.01, base[k])).rounded()))) } }
        var out = pixels
        out.withUnsafeMutableBufferPointer { o in for i in stride(from: 0, to: o.count - 3, by: 4) { for k in 0..<3 { o[i + k] = tables[k][Int(o[i + k])] } } }
        return out
    }
}
