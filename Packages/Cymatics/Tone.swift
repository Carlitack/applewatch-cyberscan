import Foundation

/// Somme de sinus sans claquement : un changement de note se fait en fondu, un changement de fréquence garde la phase.
public struct ToneBank: Sendable {
    private struct Partial { var frequency: Double, x = 1.0, y = 0.0, c = 1.0, s = 0.0, level = 0.0, target: Double }
    private var partials: [Partial] = []
    private let rate: Double, fade: Double
    /// Somme des niveaux : jamais d'écrêtage tant qu'elle reste sous 1.
    public static let ceiling = 0.5

    public init(rate: Double) { self.rate = rate; fade = 1 - exp(-1 / (0.012 * rate)) }
    public var isSilent: Bool { partials.isEmpty }

    /// Notes à jouer (fréquence, amplitude). Une liste vide éteint le son.
    public mutating func play(_ notes: [(frequency: Double, amplitude: Double)]) {
        let audible = notes.filter { $0.frequency > 0 && $0.frequency < rate / 2 }, sum = audible.reduce(0) { $0 + $1.amplitude }
        if audible.count == 1, let i = partials.firstIndex(where: { $0.target > 0 }), partials.count(where: { $0.target > 0 }) == 1 {
            set(&partials[i], audible[0].frequency); return
        }
        for i in partials.indices { partials[i].target = 0 }
        for n in audible {
            var p = Partial(frequency: n.frequency, target: n.amplitude / sum * Self.ceiling)
            set(&p, n.frequency)
            // Départs décalés : des sinus tous en phase feraient un claquement.
            let a = Double(partials.count) * 2.399963
            p.x = cos(a); p.y = sin(a)
            partials.append(p)
        }
    }
    private func set(_ p: inout Partial, _ f: Double) { p.frequency = f; p.c = cos(2 * .pi * f / rate); p.s = sin(2 * .pi * f / rate) }

    public mutating func render(_ out: UnsafeMutableBufferPointer<Float>) {
        out.update(repeating: 0)
        for i in partials.indices {
            var p = partials[i]
            for k in out.indices {
                p.level += (p.target - p.level) * fade
                out[k] += Float(p.y * p.level)
                (p.x, p.y) = (p.x * p.c - p.y * p.s, p.x * p.s + p.y * p.c)
            }
            // La rotation dérive d'un arrondi par échantillon : ramenée à longueur 1 à chaque bloc.
            let n = 1 / (p.x * p.x + p.y * p.y).squareRoot(); p.x *= n; p.y *= n
            partials[i] = p
        }
        partials.removeAll { $0.target == 0 && $0.level < 1e-5 }
    }
}
