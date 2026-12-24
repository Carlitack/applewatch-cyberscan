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
    /// Décalage de bulle pour l'affichage, borné au rayon donné.
    public static func bubble(gx: Double, gy: Double, radius: Double) -> (x: Double, y: Double) {
        let x = max(-1, min(1, gx)) * radius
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
    public static func level(magnitude: Double, baseline: Double) -> Level {
        let d = magnitude - baseline
        switch d {
        case ..<15: return .calm
        case ..<60: return .near
        case ..<200: return .strong
        default: return .veryStrong
        }
    }
    /// Intensité 0…1 pour piloter la fréquence des vibrations (détecteur de métal).
    public static func intensity(magnitude: Double, baseline: Double) -> Double {
        max(0, min(1, (magnitude - baseline) / 300))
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
    public struct Sample: Sendable { public let date: Date; public let hPa: Double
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
    public static func trend(_ s: [Sample]) -> Trend? {
        guard let slope = slopePerHour(s) else { return nil }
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
