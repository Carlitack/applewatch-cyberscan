import Foundation

/// Fonctions de Bessel par récurrence descendante (Miller), stable pour tout ordre.
enum Bessel {
    /// Écrit dans `out` les ordres `low...top` de J(x), ou de I(x)·exp(-x) si `modified`.
    static func fill(_ low: Int, _ top: Int, _ x: Double, modified: Bool, _ out: UnsafeMutablePointer<Double>) {
        guard x >= 1e-12 else { for m in low...top { out[m - low] = m == 0 ? 1 : 0 }; return }
        let big = max(Double(top), x)
        var k = 2 * Int(((big + 18 + (60 * big).squareRoot()) / 2).rounded(.up))
        var a = 0.0, b = 1e-280, sum = 0.0
        while k > 0 {
            let c = 2 * Double(k) / x * b + (modified ? a : -a)
            a = b; b = c; k -= 1
            if k >= low, k <= top { out[k - low] = b }
            if modified || k & 1 == 0 { sum += k == 0 ? b : 2 * b }
            if abs(b) > 1e200 {
                a *= 1e-200; b *= 1e-200; sum *= 1e-200
                var i = max(k, low)
                while i <= top { out[i - low] *= 1e-200; i += 1 }
            }
        }
        for i in 0...(top - low) { out[i] /= sum }
    }
    /// Ordres m et m+1.
    static func pair(_ m: Int, _ x: Double, modified: Bool) -> (Double, Double) {
        withUnsafeTemporaryAllocation(of: Double.self, capacity: 2) { p in
            fill(m, m + 1, x, modified: modified, p.baseAddress!)
            return (p[0], p[1])
        }
    }
}

/// J et I·exp(-x) tabulées pour tous les ordres, puis interpolées avec leur dérivée exacte.
final class BesselTable: @unchecked Sendable { // jamais modifiée après sa création
    static let step = 0.025, reach = 151.0, orders = 152
    private let count = Int((reach / step).rounded()) + 2
    private let j: UnsafeMutablePointer<Double>, i: UnsafeMutablePointer<Double>

    init() {
        let size = count * Self.orders
        j = .allocate(capacity: size); i = .allocate(capacity: size)
        withUnsafeTemporaryAllocation(of: Double.self, capacity: Self.orders) { row in
            for (table, modified) in [(j, false), (i, true)] {
                for k in 0..<count {
                    Bessel.fill(0, Self.orders - 1, Double(k) * Self.step, modified: modified, row.baseAddress!)
                    for m in 0..<Self.orders { table[m * count + k] = row[m] }
                }
            }
        }
    }
    deinit { j.deallocate(); i.deallocate() }

    private func value(_ t: UnsafeMutablePointer<Double>, _ m: Int, _ x: Double, _ s: Double) -> Double {
        let q = x / Self.step, k = min(count - 2, Int(q)), u = q - Double(k), v = u - 1, z = m * count + k
        func slope(_ d: Int) -> Double {
            let hi = t[z + count + d], lo = m > 0 ? t[z - count + d] : s * hi
            return Self.step * (s < 0 ? (lo - hi) / 2 : (lo + hi) / 2 - t[z + d])
        }
        return t[z] * (1 + 2 * u) * v * v + slope(0) * u * v * v + t[z + 1] * u * u * (3 - 2 * u) + slope(1) * u * u * v
    }
    /// J_m(λr) + C·I_m(λr)·exp(-λ), la forme d'un mode sur un rayon.
    func shape(_ m: Int, _ lambda: Double, _ c: Double, _ r: Double) -> Double {
        value(j, m, lambda * r, -1) + (c == 0 ? 0 : c * value(i, m, lambda * r, 1) * exp(lambda * (r - 1)))
    }
}
