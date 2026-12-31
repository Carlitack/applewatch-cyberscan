import Foundation

/// Champ calculé pixel par pixel sur un disque, puis mis en couleurs. Processeur seul : Metal n'existe pas pour les apps watchOS.
struct Canvas {
    struct Term { let m: Int, shape: [Double], a: Double, b: Double }
    let size: Int
    /// Rayon et angle de chaque pixel ; un rayon négatif marque un pixel hors du disque.
    private let radius: [Float], angle: [Float]
    /// Partie en phase, partie en retard.
    private(set) var p: [Float], q: [Float]

    init(size n: Int) {
        size = n
        var r = [Float](), t = [Float]()
        r.reserveCapacity(n * n); t.reserveCapacity(n * n)
        let limit = 1 + 3 / Double(n)
        for j in 0..<n {
            for i in 0..<n {
                let x = Double(2 * i + 1) / Double(n) - 1, y = Double(2 * j + 1) / Double(n) - 1, d = (x * x + y * y).squareRoot()
                r.append(d > limit ? -1 : Float(d)); t.append(Float(atan2(y, x)))
            }
        }
        radius = r; angle = t
        p = [Float](repeating: 0, count: n * n); q = p
    }
    mutating func clear() { for o in p.indices { p[o] = 0; q[o] = 0 } }

    /// Σ forme(r)·cos(mθ) : exacte en rayon, puis cos(mθ) par récurrence de Tchebychev. Tous les ordres sont multiples de `step`.
    mutating func sum(_ terms: [Term], step: Int, rotation: Double = 0, late: Bool = false) {
        let orders = (terms.map(\.m).max() ?? 0) / step + 1, rows = Mode.steps + 2
        // Rangé rayon par rayon : les ordres d'un pixel se suivent en mémoire.
        var a = [Float](repeating: 0, count: orders * rows), b = [Float](repeating: 0, count: late ? orders * rows : 0)
        a.withUnsafeMutableBufferPointer { a in
            b.withUnsafeMutableBufferPointer { b in
                var wa = [Double](repeating: 0, count: orders * rows), wb = late ? wa : []
                for t in terms {
                    let k = t.m / step
                    t.shape.withUnsafeBufferPointer { s in
                        wa.withUnsafeMutableBufferPointer { w in for i in 0..<rows { w[i * orders + k] += t.a * s[i] } }
                        if late { wb.withUnsafeMutableBufferPointer { w in for i in 0..<rows { w[i * orders + k] += t.b * s[i] } } }
                    }
                }
                for i in a.indices { a[i] = Float(wa[i]) }
                for i in b.indices { b[i] = Float(wb[i]) }
            }
        }
        let k = Float(Mode.steps), turn = Float(rotation), s = Float(step), count = size * size
        radius.withUnsafeBufferPointer { radius in angle.withUnsafeBufferPointer { angle in
            a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in
                p.withUnsafeMutableBufferPointer { p in q.withUnsafeMutableBufferPointer { q in
                    for o in 0..<count {
                        guard radius[o] >= 0 else { p[o] = 0; q[o] = 0; continue }
                        let x = min(1, radius[o]) * k, row = Int(x), u = x - Float(row), c = cos(s * (angle[o] - turn)), c2 = 2 * c
                        let z0 = row * orders, z1 = z0 + orders
                        var t0: Float = 1, t1 = c, v: Float = 0, w: Float = 0
                        if late {
                            for i in 0..<orders {
                                v += (a[z0 + i] + (a[z1 + i] - a[z0 + i]) * u) * t0
                                w += (b[z0 + i] + (b[z1 + i] - b[z0 + i]) * u) * t0
                                (t0, t1) = (t1, c2 * t1 - t0)
                            }
                        } else {
                            for i in 0..<orders {
                                v += (a[z0 + i] + (a[z1 + i] - a[z0 + i]) * u) * t0
                                (t0, t1) = (t1, c2 * t1 - t0)
                            }
                        }
                        p[o] = v; q[o] = w
                    }
                } }
            } }
        } }
    }
    mutating func mapInPhase(_ f: (Float) -> Float) { for o in p.indices { p[o] = f(p[o]) } }
    /// Remplace le champ par son amplitude.
    mutating func amplitude() { for o in p.indices { p[o] = (p[o] * p[o] + q[o] * q[o]).squareRoot() } }

    /// Six ondes planes à 30°, l'arrangement observé par Edwards et Fauve (1994).
    mutating func waves(_ k: Double, _ height: Double, field: Double) {
        let n = size
        for d in 0..<6 {
            let t = Double(d) * .pi / 6
            func table(_ g: Double) -> ([Float], [Float]) {
                let v = (0..<n).map { k * g * (Double(2 * $0 + 1) / Double(n) - 1) * field }
                return (v.map { Float(cos($0)) }, v.map { Float(sin($0)) })
            }
            let (cx, sx) = table(cos(t)), (cy, sy) = table(sin(t)), h = Float(height)
            for j in 0..<n { for i in 0..<n { p[j * n + i] += h * (cx[i] * cy[j] - sx[i] * sy[j]) } }
        }
    }
    /// Fines ondes émises par le bord, à la fréquence d'excitation, amorties vers le centre.
    mutating func meniscus(_ f: Double, field: Double) {
        let om = 2 * .pi * f, k = Water.waveNumber(om), dk = k * 1e-4
        let speed = (Water.omega2(k + dk).squareRoot() - Water.omega2(k - dk).squareRoot()) / 2 / dk, loss = Water.damping(k, om) / speed
        for o in p.indices where radius[o] >= 0 {
            let r = Double(radius[o]) * field
            if r < Water.radius { p[o] += Float(0.018 / k * exp(-loss * (Water.radius - r)) * (Water.radius / max(r, 0.004)).squareRoot() * cos(k * r)) }
        }
    }

    /// Valeur dépassée par une part `1 - share` du disque.
    func level(_ share: Double) -> Double {
        var v: [Float] = []
        for o in stride(from: 0, to: p.count, by: max(1, size / 40)) where radius[o] >= 0 && radius[o] < 1 { v.append(p[o]) }
        v.sort()
        return v.isEmpty ? 1 : Double(v[min(v.count - 1, Int(Double(v.count) * share))])
    }

    private static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    private func coverage(_ o: Int) -> Float { radius[o] < 0 ? 0 : 1 - Self.smooth(1 - 2.5 / Float(size), 1, radius[o]) }

    /// Bleu nuit là où rien ne bouge, clair là où ça vibre le plus.
    func glass(from low: Double, to high: Double, gamma: Float) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: p.count * 4)
        let lo = Float(low), span = max(Float(high - low), 1e-30)
        let ramp = (0...512).map { i -> (Float, Float, Float) in
            let v = pow(Float(i) / 512, gamma), t = v * 2
            return v < 0.5 ? (26 * t, 60 * t, 150 * t) : (26 + 229 * (t - 1), 60 + 154 * (t - 1), 150)
        }
        for o in p.indices {
            let e = coverage(o)
            guard e > 0 else { continue }
            let c = ramp[Int(min(1, max(0, (p[o] - lo) / span)) * 512)]
            out[o * 4] = UInt8(c.0 * e); out[o * 4 + 1] = UInt8(c.1 * e); out[o * 4 + 2] = UInt8(c.2 * e); out[o * 4 + 3] = UInt8(255 * e)
        }
        return out
    }

    /// Relief exact : lignes blanches où rien ne bouge, orange en haut, bleu en bas, une ligne fine par huitième de hauteur.
    /// `turning` : on montre l'instant du cycle où la figure est la plus haute.
    func contours(turning: Bool) -> [UInt8] {
        let n = size
        var h = p, a: Float = 0, b: Float = 0
        if turning {
            for o in p.indices { a += p[o] * p[o] - q[o] * q[o]; b += 2 * p[o] * q[o] }
            let z = atan2(b, a) / 2, c = cos(z), s = sin(z)
            for o in p.indices { h[o] = p[o] * c + q[o] * s }
        }
        var top: Float = 1e-30
        for o in h.indices where radius[o] >= 0 && radius[o] < 0.985 { top = max(top, abs(h[o])) }
        let levels: Float = 8, z = levels / top, width = Float(n) / 340
        var out = [UInt8](repeating: 0, count: n * n * 4)
        for j in 0..<n {
            for i in 0..<n {
                let o = j * n + i, e = coverage(o)
                guard e > 0 else { continue }
                let v = h[o] * z, dx = (h[i < n - 1 ? o + 1 : o] - h[i > 0 ? o - 1 : o]) * z / 2, dy = (h[j < n - 1 ? o + n : o] - h[j > 0 ? o - n : o]) * z / 2
                let g = max((dx * dx + dy * dy).squareRoot(), 1e-4), r = v.rounded(), d = abs(v - r) / g
                // Distance à la ligne = écart de hauteur / pente : chaque ligne passe à sa vraie place, à une fraction de pixel près.
                let line = r == 0 ? 0 : max(0, 1 - max(0, d - 0.35 * width) / width) * min(1, 0.42 / g / width)
                let node = 1 - Self.smooth(0.7 * width, 1.9 * width, abs(v) / g), s = min(1, abs(v) / levels), k = 0.05 + 0.6 * pow(s, 1.25), m = line * (0.3 + 0.55 * s)
                func channel(_ base: Float, _ bright: Float) -> UInt8 { var c = base * k; c += (bright - c) * m; c += (255 - c) * node; return UInt8(min(255, max(0, c * e))) }
                if v > 0 { out[o * 4] = channel(255, 255); out[o * 4 + 1] = channel(112, 226); out[o * 4 + 2] = channel(40, 178) }
                else { out[o * 4] = channel(30, 196); out[o * 4 + 1] = channel(178, 240); out[o * 4 + 2] = channel(255, 255) }
                out[o * 4 + 3] = UInt8(255 * e)
            }
        }
        return out
    }
}
