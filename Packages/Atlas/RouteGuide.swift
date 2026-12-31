import Foundation
import SensorKit

/// Situe une position sur un itinéraire : distance restante, prochaine manœuvre, écart.
public struct RouteGuide: Sendable {
    public struct Step: Sendable, Equatable {
        public let instruction: String, distance: Double
        public init(instruction: String, distance: Double) { self.instruction = instruction; self.distance = distance }
    }
    public struct Position: Sendable, Equatable {
        /// Écart à l'itinéraire, chemin parcouru et restant, en mètres.
        public let offset: Double, along: Double, remaining: Double
        public let nextStep: Int?, distanceToNext: Double
    }
    public let steps: [Step]
    public let length: Double
    private let path: [GeoPoint]
    private let starts: [Double]       // distance au départ de chaque point du tracé
    private let stepStarts: [Double]   // distance à laquelle commence chaque étape
    private var along: Double?

    public init?(path: [GeoPoint], steps: [Step]) {
        guard path.count > 1 else { return nil }
        self.path = path
        var total = 0.0, s = [0.0]
        for (a, b) in zip(path, path.dropFirst()) { total += a.distance(to: b); s.append(total) }
        guard total > 0 else { return nil }
        starts = s; length = total
        let kept = steps.filter { !$0.instruction.isEmpty || $0.distance > 0 }
        // Les distances annoncées diffèrent un peu de celles du tracé : ramenées à la même échelle.
        let announced = kept.reduce(0) { $0 + $1.distance }, scale = announced > 0 ? total / announced : 1
        var at = 0.0, r: [Double] = []
        for k in kept { r.append(at); at += k.distance * scale }
        self.steps = kept; stepStarts = r
    }

    public mutating func update(_ p: GeoPoint) -> Position {
        var hits: [(offset: Double, along: Double)] = []
        hits.reserveCapacity(path.count - 1)
        let kx = 111_320 * cos(p.latitude * .pi / 180), ky = 110_574.0
        for i in 0..<(path.count - 1) {
            // Repère plan centré sur la position : exact au mètre près à l'échelle d'un segment.
            let ax = (path[i].longitude - p.longitude) * kx, ay = (path[i].latitude - p.latitude) * ky
            let dx = (path[i + 1].longitude - path[i].longitude) * kx, dy = (path[i + 1].latitude - path[i].latitude) * ky
            let l = dx * dx + dy * dy
            let t = l > 0 ? min(1, max(0, -(ax * dx + ay * dy) / l)) : 0
            hits.append((hypot(ax + t * dx, ay + t * dy), starts[i] + t * (starts[i + 1] - starts[i])))
        }
        let nearest = hits.map(\.offset).min()!
        // Une boucle ou un aller-retour repasse au même endroit : garder le passage le plus proche du précédent.
        let candidates = hits.filter { $0.offset <= nearest + 15 }, reference = along ?? 0
        let best = candidates.min { abs($0.along - reference) + $0.offset < abs($1.along - reference) + $1.offset }!
        along = best.along
        let next = stepStarts.indices.first { stepStarts[$0] > best.along + 1 && !steps[$0].instruction.isEmpty }
        return Position(offset: best.offset, along: best.along, remaining: length - best.along,
                        nextStep: next, distanceToNext: (next.map { stepStarts[$0] } ?? length) - best.along)
    }
}

/// Décide quoi annoncer, une seule fois par manœuvre, et quand recalculer.
public struct GuidanceState: Sendable {
    public enum Event: Sendable, Equatable { case announce(String), arrived, reroute }
    private let lead: Double
    private var spoken: Set<Int> = []
    private var strays = 0
    private var arrived = false
    /// `lead` : distance d'annonce avant la manœuvre, selon l'allure.
    public init(lead: Double) { self.lead = lead }

    public mutating func react(to p: RouteGuide.Position, accuracy: Double, steps: [RouteGuide.Step]) -> Event? {
        guard !arrived, accuracy >= 0, accuracy <= 100 else { return nil }
        // Trois relevés de suite : un seul saut du GPS ne doit pas faire recalculer.
        strays = p.offset > max(50, accuracy * 2) ? strays + 1 : 0
        if strays >= 3 { strays = 0; return .reroute }
        guard strays == 0 else { return nil }
        if p.remaining <= max(20, min(accuracy, 40)) { arrived = true; return .arrived }
        guard let n = p.nextStep, p.distanceToNext <= lead, spoken.insert(n).inserted else { return nil }
        let d = Int((p.distanceToNext / 10).rounded()) * 10
        return .announce(d >= 20 ? "Dans \(d) mètres, \(steps[n].instruction)" : steps[n].instruction)
    }
}

public enum Measure {
    public static func distance(_ m: Double) -> String {
        m < 1000 ? "\(Int((m / 10).rounded()) * 10) m" : String(format: m < 10_000 ? "%.1f km" : "%.0f km", m / 1000).replacingOccurrences(of: ".", with: ",")
    }
    public static func duration(_ s: TimeInterval) -> String {
        let m = max(1, Int((s / 60).rounded()))
        return m < 60 ? "\(m) min" : "\(m / 60) h \(String(format: "%02d", m % 60))"
    }
    /// Compteur d'une sortie : « 3,42 km », là où `distance` arrondit pour un panneau.
    public static func odometer(_ m: Double) -> String {
        m < 1000 ? "\(Int(m)) m" : String(format: m < 100_000 ? "%.2f km" : "%.1f km", m / 1000).replacingOccurrences(of: ".", with: ",")
    }
    public static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s < 3600 ? String(format: "%02d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
    /// Mètres par seconde en « 18,4 km/h ».
    public static func speed(_ v: Double) -> String { String(format: "%.1f km/h", max(0, v) * 3.6).replacingOccurrences(of: ".", with: ",") }
    /// Mètres par seconde en « 5:30 /km ». À l'arrêt, une allure n'a pas de sens.
    public static func pace(_ v: Double) -> String {
        guard v >= 0.3 else { return "—" }
        let s = Int((1000 / v).rounded())
        return String(format: "%d:%02d /km", s / 60, s % 60)
    }
}
