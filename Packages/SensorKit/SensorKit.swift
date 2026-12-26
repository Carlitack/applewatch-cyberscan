import Foundation

/// Maths pures des instruments de la montre, sans aucun framework Apple : testables partout.
/// Les capteurs (CoreMotion, CoreLocation, micro) alimentent ces fonctions côté watchOS.

public enum LevelMath {
    /// À partir du vecteur gravité (g, normalisé ~1), angles en degrés.
    /// pitch = inclinaison avant/arrière, roll = gauche/droite, tilt = écart total au plan horizontal.
    public static func angles(gx: Double, gy: Double, gz: Double) -> (pitch: Double, roll: Double, tilt: Double) {
        let pitch = atan2(gy, sqrt(gx * gx + gz * gz)) * 180 / .pi
        let roll = atan2(gx, sqrt(gy * gy + gz * gz)) * 180 / .pi
        // Angle entre l'axe z de l'appareil et la verticale : 0° = posé à plat écran vers le haut.
        let tilt = acos(min(1, max(-1, -gz))) * 180 / .pi
        return (pitch, roll, tilt)
    }
    /// Décalage de bulle pour l'affichage (x vers la droite, y vers le bas), borné au rayon donné.
    /// La bulle monte : elle va à l'opposé de la gravité. L'axe y de la montre pointe vers le haut de l'écran, d'où un seul signe inversé.
    public static func bubble(gx: Double, gy: Double, radius: Double) -> (x: Double, y: Double) {
        let x = -max(-1, min(1, gx)) * radius
        let y = max(-1, min(1, gy)) * radius
        return (x, y)
    }
    /// Vrai si à plat (ou vertical) à la tolérance donnée, pour le retour haptique « pile au niveau ».
    public static func isLevel(pitch: Double, roll: Double, tolerance: Double = 1.0) -> Bool {
        abs(pitch) <= tolerance && abs(roll) <= tolerance
    }
}

public enum MagnetMath {
    /// Intensité du champ en microteslas.
    public static func magnitude(x: Double, y: Double, z: Double) -> Double { sqrt(x * x + y * y + z * z) }

    public enum Level: Int, Sendable, Comparable { case calm, near, strong, veryStrong
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        public var title: String { switch self { case .calm: "Champ normal"; case .near: "Métal/aimant proche"; case .strong: "Champ fort"; case .veryStrong: "Champ très fort" } }
    }
    /// Classe l'écart au champ ambiant de référence (terrestre ~25–65 µT selon le lieu).
    /// Un aimant opposé au champ terrestre, ou du fer qui le détourne, le réduit : l'écart compte dans les deux sens.
    public static func level(magnitude: Double, baseline: Double) -> Level {
        let d = abs(magnitude - baseline)
        switch d {
        case ..<15: return .calm
        case ..<60: return .near
        case ..<200: return .strong
        default: return .veryStrong
        }
    }
    /// Intensité 0…1 pour piloter la fréquence des vibrations (détecteur de métal).
    public static func intensity(magnitude: Double, baseline: Double) -> Double {
        min(1, abs(magnitude - baseline) / 300)
    }
}

/// Moyenne mobile exponentielle, pour lisser une mesure bruitée ou suivre une référence.
public struct EMA: Sendable {
    public private(set) var value: Double?
    public let factor: Double
    public init(factor: Double = 0.1) { self.factor = factor }
    public mutating func update(_ x: Double) -> Double {
        let v = value.map { $0 + factor * (x - $0) } ?? x
        value = v
        return v
    }
}

public enum Barometer {
    public struct Sample: Codable, Sendable, Equatable { public let date: Date; public let hPa: Double
        public init(date: Date, hPa: Double) { self.date = date; self.hPa = hPa } }

    public enum Trend: String, Sendable { case storm = "Chute rapide — risque d'orage", falling = "En baisse — temps se dégradant",
        steady = "Stable", rising = "En hausse — temps s'améliorant" }

    /// Pente en hPa/heure par régression linéaire simple sur les échantillons récents.
    public static func slopePerHour(_ s: [Sample]) -> Double? {
        guard s.count >= 2, let t0 = s.first?.date else { return nil }
        let xs = s.map { $0.date.timeIntervalSince(t0) / 3600 }, ys = s.map(\.hPa)
        let n = Double(s.count), sx = xs.reduce(0, +), sy = ys.reduce(0, +)
        let sxy = zip(xs, ys).reduce(0) { $0 + $1.0 * $1.1 }, sxx = xs.reduce(0) { $0 + $1 * $1 }
        let denom = n * sxx - sx * sx
        guard abs(denom) > 1e-9 else { return nil }
        return (n * sxy - sx * sy) / denom
    }
    public static let minimumSpan: TimeInterval = 1800
    /// Historique : un point par minute au plus, sur les trois dernières heures.
    public static func record(_ x: Sample, in s: [Sample]) -> [Sample] {
        let kept = s.filter { x.date.timeIntervalSince($0.date) <= 3 * 3600 && $0.date <= x.date }
        guard kept.last.map({ x.date.timeIntervalSince($0.date) >= 60 }) ?? true else { return kept }
        return kept + [x]
    }
    /// Nil si le dernier relevé date : la tendance d'hier n'annonce pas le temps d'aujourd'hui.
    public static func trend(_ s: [Sample], at now: Date) -> Trend? {
        guard let last = s.last?.date, now.timeIntervalSince(last) < 600 else { return nil }
        return trend(s)
    }
    public static func trend(_ s: [Sample]) -> Trend? {
        // Sur quelques secondes, le bruit du capteur ressemblerait à un orage.
        guard let a = s.first?.date, let b = s.last?.date, b.timeIntervalSince(a) >= minimumSpan, let slope = slopePerHour(s) else { return nil }
        switch slope {
        case ..<(-2): return .storm
        case ..<(-0.5): return .falling
        case ...0.5: return .steady
        default: return .rising
        }
    }
    /// Altitude approximative (m) depuis la pression, formule barométrique internationale.
    public static func altitude(hPa: Double, seaLevel: Double = 1013.25) -> Double {
        44330 * (1 - pow(hPa / seaLevel, 0.1903))
    }
}

public enum SoundMeter {
    /// Niveau en dB à partir d'une amplitude linéaire (0…1) : 20·log10. Référence 1.0 = 0 dBFS.
    public static func dBFS(amplitude: Double) -> Double {
        amplitude <= 0 ? -120 : max(-120, 20 * log10(amplitude))
    }
    /// Estimation non calibrée du niveau sonore (dB SPL) : dBFS + décalage d'étalonnage.
    public static func estimatedSPL(dBFS: Double, calibration: Double = 100) -> Double {
        max(0, dBFS + calibration)
    }
    public enum Scale: String, Sendable { case quiet = "Calme", moderate = "Modéré", loud = "Fort", harmful = "Nocif à la longue" }
    public static func scale(spl: Double) -> Scale {
        switch spl { case ..<50: .quiet; case ..<70: .moderate; case ..<85: .loud; default: .harmful }
    }
}

/// Niveau moyen en énergie (Leq) et maximum : dix secondes de vacarme comptent plus que dix secondes de calme.
public struct SoundStats: Sendable, Equatable {
    private var energy = 0.0
    public private(set) var count = 0
    public private(set) var peak = 0.0
    public init() {}
    public mutating func add(_ dB: Double) { energy += pow(10, dB / 10); count += 1; peak = max(peak, dB) }
    public var average: Double? { count == 0 ? nil : 10 * log10(energy / Double(count)) }
}

/// Fréquence cardiaque d'une mesure en cours. Rien n'est conservé après.
public struct HeartStats: Sendable, Equatable {
    public struct Sample: Sendable, Equatable { public let date: Date, bpm: Double }
    public private(set) var samples: [Sample] = []
    public private(set) var minimum: Double?, maximum: Double?
    private var sum = 0.0
    private var count = 0
    public init() {}
    /// Ignore les valeurs impossibles et les relevés déjà reçus.
    public mutating func add(_ bpm: Double, at date: Date) {
        guard (20...260).contains(bpm), date > samples.last?.date ?? .distantPast else { return }
        samples.append(Sample(date: date, bpm: bpm))
        if samples.count > 300 { samples.removeFirst() }
        minimum = min(minimum ?? bpm, bpm); maximum = max(maximum ?? bpm, bpm)
        sum += bpm; count += 1
    }
    public var average: Double? { count == 0 ? nil : sum / Double(count) }
    /// Un relevé trop ancien n'est plus « en direct » : montre desserrée ou retirée.
    public func isLive(at date: Date) -> Bool { samples.last.map { date.timeIntervalSince($0.date) < 20 } ?? false }
}

public struct GeoPoint: Codable, Sendable, Equatable {
    public let latitude: Double, longitude: Double
    public init(latitude: Double, longitude: Double) { self.latitude = latitude; self.longitude = longitude }

    public func distance(to b: GeoPoint) -> Double {
        let r = Double.pi / 180, dLat = (b.latitude - latitude) * r, dLon = (b.longitude - longitude) * r
        let h = pow(sin(dLat / 2), 2) + cos(latitude * r) * cos(b.latitude * r) * pow(sin(dLon / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(h)))
    }
    /// Point cardinal le plus proche d'un cap.
    public static func cardinal(_ degrees: Double) -> String {
        guard degrees.isFinite else { return "—" }
        let i = Int((degrees / 45).rounded()) % 8
        return ["N", "NE", "E", "SE", "S", "SO", "O", "NO"][(i + 8) % 8]
    }
    /// Cap à suivre, en degrés depuis le nord géographique (0 à 360).
    public func bearing(to b: GeoPoint) -> Double {
        let r = Double.pi / 180, dLon = (b.longitude - longitude) * r
        let y = sin(dLon) * cos(b.latitude * r)
        let x = cos(latitude * r) * sin(b.latitude * r) - sin(latitude * r) * cos(b.latitude * r) * cos(dLon)
        return (atan2(y, x) / r + 360).truncatingRemainder(dividingBy: 360)
    }
}
