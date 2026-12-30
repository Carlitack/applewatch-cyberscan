import Foundation

/// Point relevé par le LiDAR : médiane de plusieurs images.
public struct Shot: Sendable, Equatable {
    public var position: V3
    /// Dispersion des relevés, en mètres.
    public var spread: Double
    /// Distance entre l'iPhone et le point.
    public var range: Double
    public init(position: V3, spread: Double, range: Double) { self.position = position; self.spread = spread; self.range = range }

    public init?(samples: [V3], camera: V3) {
        guard samples.count >= 3 else { return nil }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2 }
        let p = V3(median(samples.map(\.x)), median(samples.map(\.y)), median(samples.map(\.z)))
        self.init(position: p, spread: 1.4826 * median(samples.map { norm($0 - p) }), range: norm(p - camera))
    }
    /// Incertitude : ce qu'on observe, plus celle du capteur, au moins 1 cm et 1 % de la distance.
    public var error: Double { let s = max(0.01, 0.01 * range); return (spread * spread + s * s).squareRoot() }
}

public enum MeasureKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case distance, height, area, volume, angle
    public var id: String { rawValue }
    public var title: String { switch self { case .distance: "Longueur"; case .height: "Hauteur"; case .area: "Surface"; case .volume: "Volume"; case .angle: "Angle" } }
    public var symbol: String { switch self { case .distance: "ruler"; case .height: "arrow.up.and.down"; case .area: "square.dashed"; case .volume: "cube"; case .angle: "angle" } }
    /// Points à partir desquels un résultat existe, et nombre au-delà duquel on n'en ajoute plus.
    public var needed: Int { switch self { case .distance, .height: 2; case .area, .angle: 3; case .volume: 4 } }
    public var limit: Int { switch self { case .distance, .height: 2; case .angle: 3; case .area, .volume: 24 } }
    public var advice: String {
        switch self {
        case .distance: "Visez un bout, puis l'autre."
        case .height: "Visez un point bas, puis un point haut. Seul l'écart vertical compte."
        case .area: "Visez chaque coin, dans l'ordre."
        case .volume: "Visez les coins de la base, dans l'ordre, puis un point du dessus."
        case .angle: "Visez un côté, le sommet, puis l'autre côté."
        }
    }
}

public struct Measure: Codable, Sendable, Equatable {
    public var kind: MeasureKind, value: Double, margin: Double
    public init(kind: MeasureKind, value: Double, margin: Double) { self.kind = kind; self.value = value; self.margin = margin }

    public init?(_ kind: MeasureKind, _ s: [Shot]) {
        guard s.count >= kind.needed else { return nil }
        func hyp(_ v: Double...) -> Double { v.reduce(0) { $0 + $1 * $1 }.squareRoot() }
        let p = s.map(\.position)
        switch kind {
        case .distance: self.init(kind: kind, value: norm(p[1] - p[0]), margin: hyp(s[0].error, s[1].error))
        case .height: self.init(kind: kind, value: abs(p[1].y - p[0].y), margin: hyp(s[0].error, s[1].error))
        case .area: let a = Self.area(s); self.init(kind: kind, value: a.value, margin: a.margin)
        case .volume:
            let base = Array(s.dropLast()), a = Self.area(base), c = base.reduce(V3.zero) { $0 + $1.position } / Double(base.count)
            guard a.value > 1e-6 else { return nil }
            let h = abs(dot(p.last! - c, a.normal)), eh = hyp(s.last!.error, base.reduce(0) { $0 + $1.error } / Double(base.count))
            // Tant que le dernier point est dans le plan de la base, il n'y a pas encore de hauteur.
            guard h > eh else { return nil }
            self.init(kind: kind, value: a.value * h, margin: hyp(a.margin * h, a.value * eh))
        case .angle:
            let u = p[0] - p[1], v = p[2] - p[1], a = norm(u), b = norm(v)
            guard a > 1e-3, b > 1e-3 else { return nil }
            // atan2 reste précis près de 0° et de 180°.
            self.init(kind: kind, value: atan2(norm(cross(u, v)), dot(u, v)) * 180 / .pi, margin: hyp(hyp(s[0].error, s[1].error) / a, hyp(s[2].error, s[1].error) / b) * 180 / .pi)
        }
    }
    /// Polygone à peu près plan : normale de Newell, et erreur de chaque coin propagée.
    private static func area(_ s: [Shot]) -> (value: Double, margin: Double, normal: V3) {
        let n = s.count, o = s[0].position
        let v = s.indices.reduce(V3.zero) { $0 + cross(s[$1].position - o, s[($1 + 1) % n].position - o) } / 2, a = norm(v)
        let e = s.indices.reduce(0.0) { let d = norm(s[($1 + 1) % n].position - s[($1 + n - 1) % n].position) * s[$1].error / 2; return $0 + d * d }
        return (a, e.squareRoot(), a > 0 ? v / a : V3(0, 1, 0))
    }

    public var text: String {
        switch kind {
        case .distance, .height: value < 1 ? Units.number(value * 100, 1) + " cm" : Units.metres(value)
        case .area: value < 1 ? Units.number(value * 10_000, 0) + " cm²" : Units.number(value, 2) + " m²"
        case .volume: value < 0.1 ? Units.number(value * 1000, 1) + " L" : Units.cubicMetres(value)
        case .angle: Units.number(value, 0) + "°"
        }
    }
    public var marginText: String {
        switch kind {
        case .distance, .height: "± " + Units.centimetres(margin)
        case .area: value < 1 ? "± " + Units.number((margin * 10_000).rounded(.up), 0) + " cm²" : "± " + Units.number((margin * 100).rounded(.up) / 100, 2) + " m²"
        case .volume: value < 0.1 ? "± " + Units.number((margin * 10_000).rounded(.up) / 10, 1) + " L" : "± " + Units.number((margin * 1000).rounded(.up) / 1000, 3) + " m³"
        case .angle: "± " + Units.number(margin.rounded(.up), 0) + "°"
        }
    }
}

/// Du pixel de profondeur au point de l'espace.
public struct DepthCamera: Codable, Sendable, Equatable {
    /// Focales et centre optique, dans l'unité des pixels de l'image de profondeur.
    public var fx: Double, fy: Double, cx: Double, cy: Double, pose: Pose
    public init(fx: Double, fy: Double, cx: Double, cy: Double, pose: Pose) { self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy; self.pose = pose }
    /// La caméra d'ARKit regarde vers -z, son image descend quand v augmente. `depth` se mesure le long de l'axe optique.
    public func point(u: Double, v: Double, depth: Double) -> V3 { pose.world(V3((u - cx) / fx * depth, -(v - cy) / fy * depth, -depth)) }
}
