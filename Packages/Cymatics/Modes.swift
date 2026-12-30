import Foundation

/// Un mode propre : m diamètres, n cercles, et sa forme le long d'un rayon.
public struct Mode: Sendable {
    public let m: Int, n: Int
    public let lambda: Double, frequency: Double
    /// Part de I_m dans la forme (0 pour une membrane).
    let c: Double
    /// Forme sur 0...1, en `Mode.steps` pas, plus une valeur de garde.
    let shape: [Double]
    let top: Double, norm: Double
    static let steps = 800

    init(m: Int, n: Int, lambda: Double, frequency: Double, c: Double, mass: Double, radius: Double, _ w: (Double) -> Double) {
        var t = [Double](); t.reserveCapacity(Self.steps + 2)
        for i in 0...Self.steps { t.append(w(Double(i) / Double(Self.steps))) }
        t.append(t[Self.steps])
        var s = 0.0 // Simpson : ∫ W² r dr
        for i in 0...Self.steps { s += (i == 0 || i == Self.steps ? 1 : i & 1 == 1 ? 4 : 2) * t[i] * t[i] * Double(i) }
        s /= Double(Self.steps * Self.steps) * 3
        (self.m, self.n, self.lambda, self.frequency, self.c, shape) = (m, n, lambda, frequency, c, t)
        top = t.reduce(0) { max($0, abs($1)) }
        norm = mass * radius * radius * s * (m == 0 ? 2 * .pi : .pi)
    }
}

/// Réponse d'un ensemble de modes à une force régulière.
public struct Drive: Sendable {
    public let modes: [Mode]
    /// Force modale de chaque mode : `count` points en phase sur le cercle de rayon `radius`. Seuls les ordres multiples de `count` répondent.
    let gains: [Double]
    let damping: Double

    init(_ all: [Mode], radius: Double, count: Int, damping: Double, table: BesselTable) {
        modes = all.filter { $0.m % count == 0 }
        gains = modes.map { md in
            let w = md.lambda == 0 ? (md.m == 0 ? 1 : radius) : table.shape(md.m, md.lambda, md.c, radius)
            return Double(count) * w / md.norm
        }
        self.damping = damping
    }
    /// Parties en phase et en retard, pour une force d'un newton par point.
    func response(_ i: Int, _ f: Double) -> (Double, Double) {
        let g = modes[i].frequency, a = g * g - f * f, b = 2 * damping * g * f, d = (a * a + b * b) * 4 * .pi * .pi
        return (gains[i] * a / d, -gains[i] * b / d)
    }
}

/// Plaque d'aluminium à bord libre : 20 cm de diamètre, 1 mm d'épaisseur. À 80 cm, les fréquences sont divisées par 16.
enum Plate {
    static let radius = 0.1, thickness = 0.001, young = 69e9, density = 2700.0, poisson = 0.33
    static let stiffness = young * thickness * thickness * thickness / 12 / (1 - poisson * poisson)
    static func frequency(_ l: Double) -> Double { l * l / (2 * .pi * radius * radius) * (stiffness / density / thickness).squareRoot() }

    /// Moment et cisaillement nuls au bord. `det` s'annule sur un mode, `c` est alors la part de I_m.
    static func edge(_ m: Int, _ l: Double) -> (c: Double, det: Double) {
        let (j0, j1) = Bessel.pair(m, l, modified: false), (i0, i1) = Bessel.pair(m, l, modified: true)
        let q = Double(m), m2 = q * q, l2 = l * l, l3 = l2 * l, nu = poisson
        let dj = q * j0 / l - j1, di = q * i0 / l + i1
        let mj = -l * dj - (l2 - m2) * j0 + nu * (l * dj - m2 * j0), mi = -l * di + (l2 + m2) * i0 + nu * (l * di - m2 * i0)
        let vj = -l3 * dj - (1 - nu) * m2 * (l * dj - j0), vi = l3 * di - (1 - nu) * m2 * (l * di - i0)
        return (-mj / mi, (mj * vi - mi * vj) / (l2 * l2))
    }
    /// Un mode dont λ est connu.
    static func mode(_ m: Int, _ n: Int, _ l: Double, mass: Double = density * thickness, radius: Double = Plate.radius, _ table: BesselTable) -> Mode {
        let c = edge(m, l).c
        return Mode(m: m, n: n, lambda: l, frequency: frequency(l), c: c, mass: mass, radius: radius) { table.shape(m, l, c, $0) }
    }
    /// Tous les modes d'ordre multiple de `step`, jusqu'à λ = `limit`.
    static func family(_ step: Int, limit: Double, _ table: BesselTable) -> [Mode] {
        var all: [Mode] = []
        for m in stride(from: 0, to: Int(limit), by: step) {
            // Les ordres 0 et 1 commencent par un mouvement d'ensemble (translation, bascule), à fréquence nulle.
            if m < 2 { all.append(Mode(m: m, n: 0, lambda: 0, frequency: 0, c: 0, mass: density * thickness, radius: radius) { m == 0 ? 1 : $0 }) }
            for (i, l) in roots(from: max(1, Double(m) * 0.7), to: limit, step: 0.11, { edge(m, $0).det }).enumerated() {
                all.append(mode(m, i + (m < 2 ? 1 : 0), l, table))
            }
        }
        return all.sorted { $0.frequency < $1.frequency }
    }
}

/// Membrane de tambour de 20 cm, tendue à 400 N/m.
enum Drum {
    static let radius = 0.1, tension = 400.0, mass = 0.262
    static func family(_ table: BesselTable) -> [Mode] {
        var all: [Mode] = []
        for m in 0...58 {
            for (i, l) in roots(from: max(1, Double(m)), to: 64, step: 0.1, { Bessel.pair(m, $0, modified: false).0 }).enumerated() {
                all.append(Mode(m: m, n: i + 1, lambda: l, frequency: l / (2 * .pi * radius) * (tension / mass).squareRoot(), c: 0, mass: mass, radius: radius) { table.shape(m, l, 0, $0) })
            }
        }
        return all.sorted { $0.frequency < $1.frequency }
    }
}

func roots(from start: Double, to end: Double, step: Double, _ g: (Double) -> Double) -> [Double] {
    var found: [Double] = [], x = start, fx = g(x)
    while x < end {
        let y = x + step, fy = g(y)
        if fx * fy < 0 {
            var a = x, b = y, fa = fx
            for _ in 0..<70 {
                let c = (a + b) / 2
                if c == a || c == b { break }
                let fc = g(c)
                if fa * fc <= 0 { b = c } else { a = c; fa = fc }
            }
            found.append((a + b) / 2)
        }
        x = y; fx = fy
    }
    return found
}

/// Eau secouée verticalement (ondes de Faraday), 5 mm de profondeur dans une cuve de 10 cm de rayon.
enum Water {
    static let radius = 0.1, depth = 0.005, gravity = 9.81, density = 998.2, tension = 0.073, viscosity = 1.003e-6
    /// Pulsation au carré des ondes de nombre d'onde k.
    static func omega2(_ k: Double) -> Double { (gravity * k + tension / density * k * k * k) * tanh(k * depth) }
    static func waveNumber(_ om: Double) -> Double {
        var k = max(om / (gravity * depth).squareRoot(), cbrt(om * om * density / tension))
        for _ in 0..<60 {
            let t = tanh(k * depth), a = gravity * k + tension / density * k * k * k
            let d = (gravity + 3 * tension / density * k * k) * t + a * depth * (1 - t * t), s = (a * t - om * om) / d
            k -= s
            if abs(s) < 1e-13 * k { break }
        }
        return k
    }
    static func damping(_ k: Double, _ om: Double) -> Double { 2 * viscosity * k * k + k * (viscosity * om / 2).squareRoot() / sinh(2 * k * depth) }
    /// La surface répond à la moitié de la fréquence, au-dessus d'une accélération seuil.
    static func faraday(_ f: Double) -> (k: Double, threshold: Double) {
        let om = Double.pi * f, k = waveNumber(om)
        return (k, 4 * damping(k, om) * om / (k * tanh(k * depth)))
    }
}
