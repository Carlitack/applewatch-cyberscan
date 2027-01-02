import Foundation

/// Compte les coups et les secousses, garde leur force, et reconnaît un rythme.
public struct KnockCounter: Sendable, Equatable {
    public struct Knock: Sendable, Equatable { public let time: Double; public internal(set) var force: Double }
    public private(set) var knocks: [Knock] = []
    /// Force à partir de laquelle un coup compte, en g.
    public let threshold: Double
    private var isArmed = true
    /// Un choc fait vibrer l'objet : ses rebonds ne sont pas d'autres coups.
    private static let rest = 0.12
    public init(threshold: Double) { self.threshold = threshold }

    /// Vrai si un nouveau coup commence. `force` en g, `time` en secondes.
    public mutating func add(_ force: Double, at time: Double) -> Bool {
        guard force.isFinite else { return false }
        if isArmed {
            guard force > threshold else { return false }
            isArmed = false
            knocks.append(Knock(time: time, force: force))
            return true
        }
        guard let last = knocks.indices.last else { isArmed = true; return false }
        knocks[last].force = max(knocks[last].force, force)
        if force < threshold / 3, time - knocks[last].time > Self.rest { isArmed = true }
        return false
    }
    public var strongest: Double { knocks.map(\.force).max() ?? 0 }
    /// Coups par minute, si les derniers sont réguliers. Nil sinon.
    public var rhythm: Double? {
        let t = knocks.suffix(9).map(\.time)
        guard t.count >= 4 else { return nil }
        let gaps = zip(t, t.dropFirst()).map { $1 - $0 }.sorted(), middle = gaps[gaps.count / 2]
        guard middle > 0, middle < 3, gaps.allSatisfy({ abs($0 - middle) < middle * 0.25 }) else { return nil }
        return 60 * Double(gaps.count) / gaps.reduce(0, +)
    }
}
