import Foundation
import SensorKit

/// Sortie en cours sur la montre : un trajet, un chronomètre qui s'arrête en pause, un temps par kilomètre.
public struct Outing: Codable, Sendable, Equatable {
    public enum Activity: String, Codable, Sendable, CaseIterable, Identifiable {
        case walk, run, bike
        public var id: String { rawValue }
        public var title: String { switch self { case .walk: "Marche"; case .run: "Course"; case .bike: "Vélo" } }
        public var symbol: String { switch self { case .walk: "figure.walk"; case .run: "figure.run"; case .bike: "bicycle" } }
        /// Distance d'annonce avant une manœuvre, en mètres.
        public var lead: Double { self == .bike ? 80 : 40 }
        /// À vélo on lit une vitesse, à pied une allure.
        public func rate(_ metresPerSecond: Double) -> String { self == .bike ? Measure.speed(metresPerSecond) : Measure.pace(metresPerSecond) }
    }
    public struct Lap: Codable, Sendable, Equatable { public let number: Int, duration: TimeInterval }

    public let activity: Activity
    public private(set) var track: Track
    public private(set) var laps: [Lap] = []
    /// Temps couru avant la dernière reprise.
    private var banked = 0.0
    private var resumedAt: Date?

    public init(activity: Activity, name: String, at date: Date) {
        self.activity = activity; track = Track(name: name); resumedAt = date
    }
    public var isPaused: Bool { resumedAt == nil }
    /// Durée hors pauses.
    public func elapsed(at now: Date) -> TimeInterval { banked + (resumedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0) }

    public mutating func pause(at now: Date) {
        guard !isPaused else { return }
        banked = elapsed(at: now); resumedAt = nil
        track.interrupt()
    }
    public mutating func resume(at now: Date) { if isPaused { resumedAt = now } }

    /// Renvoie le kilomètre qui vient d'être franchi, s'il y en a un.
    public mutating func add(_ p: GeoPoint, altitude: Double?, accuracy: Double, at date: Date) -> Lap? {
        // Le GPS livre d'abord sa dernière position connue, parfois vieille de plusieurs minutes.
        guard let resumedAt, date >= resumedAt, track.add(p, altitude: altitude, accuracy: accuracy, at: date) else { return nil }
        let kilometre = Int(track.distance / 1000)
        guard kilometre > laps.last?.number ?? 0 else { return nil }
        let lap = Lap(number: kilometre, duration: elapsed(at: date) - laps.reduce(0) { $0 + $1.duration })
        laps.append(lap)
        return lap
    }

    /// nil quand il n'y a pas de tracé à garder.
    public func finished(at now: Date) -> Track? {
        guard track.fixes.count > 1 else { return nil }
        var t = track
        t.close(active: elapsed(at: now))
        return t
    }
    /// Après un arrêt brutal de l'app : la sortie s'est terminée au dernier relevé.
    public func recovered() -> Track? { track.fixes.last.flatMap { finished(at: $0.date) } }
}

public extension Track {
    /// Le tracé, coupé à chaque pause.
    var segments: [[Fix]] {
        let cuts = [0] + (breaks ?? []).filter { $0 > 0 && $0 < fixes.count } + [fixes.count]
        return zip(cuts, cuts.dropFirst()).map { Array(fixes[$0..<$1]) }.filter { !$0.isEmpty }
    }
    /// Tracé allégé pour l'écran : une carte n'a pas besoin d'un point tous les cinq mètres sur cent kilomètres.
    func lines(limit: Int = 400) -> [[GeoPoint]] {
        let step = max(1, Int((Double(fixes.count) / Double(limit)).rounded(.up)))
        return segments.map { s in s.indices.filter { $0 % step == 0 || $0 == s.count - 1 }.map { s[$0].point } }
    }
    var activeDuration: TimeInterval { active ?? duration }
    var averageSpeed: Double { activeDuration > 0 ? distance / activeDuration : 0 }
    /// Dénivelé positif. L'altitude du GPS tremble de quelques mètres : seuls les écarts de cinq mètres comptent.
    var ascent: Double {
        var total = 0.0
        for s in segments {
            var level: Double?
            for a in s.compactMap(\.altitude) {
                guard let l = level else { level = a; continue }
                guard abs(a - l) >= 5 else { continue }
                total += max(0, a - l); level = a
            }
        }
        return total
    }
}
