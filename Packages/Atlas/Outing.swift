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
    /// Terrain dont on a fait le tour, en mètres carrés. Vide si la fin est loin du départ, ou si le tour est trop petit pour un GPS.
    /// Un tracé qui se croise en huit compterait une boucle en moins : lui aussi est refusé.
    var enclosed: Double? {
        let p = fixes.map(\.point)
        guard p.count > 8, let a = p.first, let z = p.last, a.distance(to: z) < max(20, distance * 0.05) else { return nil }
        // Repère local en mètres, sur l'ellipsoïde WGS 84.
        let f = a.latitude * .pi / 180, e2 = 0.006_694_379_990_14, w = 1 - e2 * sin(f) * sin(f), north = 6_378_137 * (1 - e2) / (w * w.squareRoot()) * .pi / 180, east = 6_378_137 / w.squareRoot() * cos(f) * .pi / 180
        // Quatre cents côtés au plus : assez pour l'aire, et la recherche de croisements reste immédiate.
        let step = max(1, p.count / 400), q = p.indices.filter { $0 % step == 0 }.map { ((p[$0].longitude - a.longitude) * east, (p[$0].latitude - a.latitude) * north) }, n = q.count
        func side(_ a: (Double, Double), _ b: (Double, Double), _ c: (Double, Double)) -> Double { (b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0) }
        // Près du départ, l'arrivée croise souvent le début du tracé sans rien changer à l'aire.
        let edge = max(2, n / 12)
        for i in edge..<max(edge, n - edge) {
            for j in i + 2..<max(i + 2, n - edge) where side(q[i], q[i + 1], q[j]) * side(q[i], q[i + 1], q[j + 1]) < 0 && side(q[j], q[j + 1], q[i]) * side(q[j], q[j + 1], q[i + 1]) < 0 { return nil }
        }
        let area = abs(q.indices.reduce(0.0) { let b = q[($1 + 1) % n]; return $0 + q[$1].0 * b.1 - q[$1].1 * b.0 }) / 2
        return area > 100 ? area : nil
    }
    /// « Environ 1 240 m² », ou en hectares.
    var enclosedText: String? {
        enclosed.map { a in
            let digits = max(0, Int(log10(a)) - 1), k = pow(10.0, Double(digits)), v = (a / k).rounded() * k
            return v < 10_000 ? "environ \(Int(v)) m²" : "environ " + String(format: "%.1f", v / 10_000).replacingOccurrences(of: ".", with: ",") + " ha"
        }
    }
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
