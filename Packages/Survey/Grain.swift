import Foundation

/// Aspect d'une matière de la maquette : couleur, brillance, et motif calculé qui se répète sans raccord.
public struct Grain: Sendable {
    /// De 0 à 1, en sRVB.
    public var colour: SIMD3<Double>, roughness: Double, metalness: Double, opacity: Double
    /// Côté du motif, en mètres. Nul : matière unie.
    public var span: Double

    public init(_ m: Dollhouse.Matter) {
        func set(_ r: Double, _ g: Double, _ b: Double, _ rough: Double, metal: Double = 0, opacity: Double = 1, span: Double = 0) -> Grain { Grain(colour: SIMD3(r, g, b), roughness: rough, metalness: metal, opacity: opacity, span: span) }
        self = switch m {
        case .planks: set(0.77, 0.66, 0.53, 0.55, span: 2.4)
        case .tiles: set(0.84, 0.84, 0.82, 0.35, span: 1.2)
        case .planksDark: set(0.42, 0.33, 0.25, 0.5, span: 2.4)
        case .chevron: set(0.74, 0.60, 0.45, 0.5, span: 2.55)
        case .tilesGrey: set(0.60, 0.60, 0.59, 0.4, span: 1.2)
        case .concrete: set(0.67, 0.67, 0.66, 0.45, span: 2.4)
        case .carpet: set(0.66, 0.63, 0.59, 1, span: 0.8)
        case .wall: set(0.90, 0.89, 0.87, 0.95, span: 1.0)
        case .paintWhite: set(0.965, 0.965, 0.96, 0.95, span: 1.0)
        case .paintSand: set(0.87, 0.81, 0.71, 0.95, span: 1.0)
        case .paintClay: set(0.79, 0.62, 0.53, 0.95, span: 1.0)
        case .paintBlue: set(0.64, 0.71, 0.78, 0.95, span: 1.0)
        case .paintGrey: set(0.70, 0.70, 0.70, 0.95, span: 1.0)
        case .crown: set(1, 1, 1, 0.9)
        case .ceiling: set(0.96, 0.96, 0.95, 0.95)
        case .trim: set(0.97, 0.97, 0.96, 0.45)
        case .door: set(0.95, 0.94, 0.92, 0.45)
        case .glass: set(0.72, 0.85, 0.93, 0.05, opacity: 0.32)
        case .metal: set(0.76, 0.77, 0.79, 0.28, metal: 1)
        case .steel: set(0.72, 0.73, 0.75, 0.38, metal: 0.75, span: 0.5)
        case .dark: set(0.13, 0.13, 0.14, 0.6)
        case .screen: set(0.035, 0.037, 0.045, 0.12)
        case .oak: set(0.74, 0.60, 0.45, 0.5, span: 1.4)
        case .walnut: set(0.40, 0.27, 0.18, 0.5, span: 1.2)
        case .lacquer: set(0.94, 0.94, 0.93, 0.35)
        case .worktop: set(0.33, 0.33, 0.35, 0.3, span: 0.9)
        case .ceramic: set(0.97, 0.97, 0.97, 0.12)
        case .fabric: set(0.55, 0.57, 0.60, 0.95, span: 0.12)
        case .cushion: set(0.62, 0.64, 0.67, 0.95, span: 0.12)
        case .linen: set(0.95, 0.95, 0.94, 0.9, span: 0.12)
        case .duvet: set(0.56, 0.62, 0.70, 0.92, span: 0.12)
        case .stone: set(0.86, 0.84, 0.80, 0.7, span: 0.9)
        case .soot: set(0.09, 0.08, 0.08, 1)
        case .plain: set(0.80, 0.80, 0.81, 0.8)
        case .shade: set(0.06, 0.05, 0.045, 1, opacity: 0.46)
        }
    }
    private init(colour: SIMD3<Double>, roughness: Double, metalness: Double, opacity: Double, span: Double) {
        self.colour = colour; self.roughness = roughness; self.metalness = metalness; self.opacity = opacity; self.span = span
    }

    /// Opacité d'une ombre, `side` pixels par côté : forte contre le mur, puis elle fond.
    public static func shade(side n: Int = 64) -> [UInt8] {
        let g = Grain(.shade)
        func fade(_ i: Int) -> Double { let t = 1 - Double(i) / Double(n - 1); return t * t * (0.55 + 0.45 * t) }
        return (0..<n * n).flatMap { i -> [UInt8] in
            let a = g.opacity * fade(i % n) * fade(i / n)
            func b(_ v: Double) -> UInt8 { UInt8((v * a * 255).rounded()) }
            return [b(g.colour.x), b(g.colour.y), b(g.colour.z), b(1)]
        }
    }
    /// Motif carré de `side` pixels, rouge vert bleu et opacité, ligne par ligne. `nil` : matière unie.
    public static func pixels(_ m: Dollhouse.Matter, side n: Int = 512) -> [UInt8]? {
        let g = Grain(m)
        guard g.span > 0, n > 1 else { return nil }
        var out = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n { for x in 0..<n {
            let u = Double(x) / Double(n), v = Double(y) / Double(n)
            var c = g.colour
            switch m {
            case .planks, .planksDark:
                // Lames de 14 cm, coupées tous les 1,2 à 2,4 m et décalées : chacune a sa teinte et son fil.
                let rows = 16, r = min(rows - 1, Int(v * Double(rows))), shift = hash(r, 7), at = (u + shift).truncatingRemainder(dividingBy: 1), split = 0.42 + 0.2 * hash(r, 3), b = at < split ? 0 : 1
                let tone = 0.90 + 0.17 * hash(r * 2 + b, 11), fil = noise(u * 10, v * 260, 10, 260), vein = noise(u * 4, v * 64, 4, 64), edge = min(abs(at), abs(at - split), abs(1 - at)) * g.span, joint = min(v * Double(rows) - Double(r), Double(r + 1) - v * Double(rows)) * g.span / Double(rows)
                c *= tone * (0.93 + 0.07 * fil + 0.07 * vein)
                if edge < 0.003 || joint < 0.0025 { c *= 0.66 }
            case .tiles, .tilesGrey:
                let k = 2.0, a = (u * k).truncatingRemainder(dividingBy: 1), b = (v * k).truncatingRemainder(dividingBy: 1), side = g.span / k, i = Int(u * k) * 2 + Int(v * k)
                c *= 0.965 + 0.03 * hash(i, 5) + 0.035 * noise(u * 9, v * 9, 9, 9)
                if min(a, b, 1 - a, 1 - b) * side < 0.0022 { c *= 0.80 }
            case .chevron:
                // Lames de 9 cm sur 45, posées en épi à 45° des murs : le motif se répète tous les dix carreaux.
                let long = 5, cells = 20, p = (u + v) * Double(cells), q = (v - u) * Double(cells), i = Int(p.rounded(.down)), j = Int(q.rounded(.down)), k = (((i - j) % (2 * long)) + 2 * long) % (2 * long), isFlat = k < long
                let a = isFlat ? p - Double(i - k) : q - Double(j - (2 * long - 1 - k)), b = isFlat ? q - Double(j) : p - Double(i), wide = g.span / (Double(cells) * 2.0.squareRoot())
                func turn(_ n: Int) -> Int { ((n % cells) + cells) % cells }
                let tag = turn(isFlat ? i - k : i) * cells + turn(isFlat ? j : j - (2 * long - 1 - k)), tone = 0.88 + 0.18 * hash(tag, 11), fil = noise(a * 1.6 + 40 * hash(tag, 5), b * 13 + 60 * hash(tag, 9), 997, 991), vein = noise(a * 0.7 + 40 * hash(tag, 6), b * 4 + 60 * hash(tag, 8), 997, 991)
                c *= tone * (0.92 + 0.08 * fil + 0.08 * vein)
                if min(a, Double(long) - a, b, 1 - b) * wide < 0.0022 { c *= 0.70 }
            case .concrete:
                c *= 0.90 + 0.10 * noise(u * 4, v * 4, 4, 4) + 0.05 * noise(u * 14, v * 14, 14, 14) + 0.025 * noise(u * 170, v * 170, 170, 170)
            case .carpet:
                c *= 0.84 + 0.20 * noise(u * 210, v * 210, 210, 210) + 0.06 * noise(u * 24, v * 24, 24, 24)
            case .oak, .walnut:
                let wave = noise(u * 3, v * 12, 3, 12), fil = noise(u * 8, v * 230 + wave * 9, 8, 230), vein = noise(u * 2, v * 46, 2, 46)
                c *= 0.88 + 0.10 * fil + 0.12 * vein
            case .fabric, .cushion, .linen, .duvet:
                // Fils croisés d'un demi-centimètre.
                let k = 24.0, a = sin(u * k * 2 * .pi), b = sin(v * k * 2 * .pi)
                c *= 0.95 + 0.035 * a * b + 0.05 * noise(u * 40, v * 40, 40, 40)
            case .worktop:
                let speck = noise(u * 180, v * 180, 180, 180)
                c *= 0.92 + 0.12 * noise(u * 40, v * 40, 40, 40); if speck > 0.86 { c += SIMD3(repeating: 0.12) }
            case .stone:
                let a = noise(u * 5, v * 5, 5, 5), vein = abs(noise(u * 6 + a * 2, v * 6 + a, 6, 6) - 0.5)
                c *= 0.95 + 0.06 * a - (vein < 0.02 ? 0.06 : 0)
            case .steel: c *= 0.97 + 0.05 * noise(u * 3, v * 200, 3, 200)
            default: c *= 0.985 + 0.02 * noise(u * 120, v * 120, 120, 120)
            }
            for k in 0..<3 { out[(y * n + x) * 4 + k] = UInt8(max(0, min(255, c[k] * 255))) }
        } }
        return out
    }
    private static func hash(_ a: Int, _ b: Int) -> Double {
        var h = UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663)) &+ 0x9E37_79B9_7F4A_7C15
        h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9; h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB; h ^= h >> 31
        return Double(h % 10_000) / 10_000
    }
    /// Bruit lissé, périodique tous les `px` et `py` carreaux.
    private static func noise(_ x: Double, _ y: Double, _ px: Int, _ py: Int) -> Double {
        let i = Int(x.rounded(.down)), j = Int(y.rounded(.down)), a = x - Double(i), b = y - Double(j), s = a * a * (3 - 2 * a), t = b * b * (3 - 2 * b)
        func at(_ i: Int, _ j: Int) -> Double { hash(((i % px) + px) % px &* 4099 &+ ((j % py) + py) % py, px &* 31 &+ py) }
        return (at(i, j) * (1 - s) + at(i + 1, j) * s) * (1 - t) + (at(i, j + 1) * (1 - s) + at(i + 1, j + 1) * s) * t
    }
}
