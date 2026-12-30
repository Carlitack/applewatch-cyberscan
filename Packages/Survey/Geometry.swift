import Foundation

public typealias V2 = SIMD2<Double>
public typealias V3 = SIMD3<Double>

func norm(_ v: V2) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }
func norm(_ v: V3) -> Double { (v * v).sum().squareRoot() }
func dot(_ a: V3, _ b: V3) -> Double { (a * b).sum() }
func cross(_ a: V3, _ b: V3) -> V3 { V3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
func cross(_ a: V2, _ b: V2) -> Double { a.x * b.y - a.y * b.x }
func dotted(_ a: V2, _ b: V2) -> Double { a.x * b.x + a.y * b.y }

/// Position et orientation d'une surface ou d'un objet. Axe y vers le haut, comme ARKit.
public struct Pose: Codable, Sendable, Equatable {
    public var x: V3, y: V3, z: V3, center: V3
    public init(x: V3, y: V3, z: V3, center: V3) { self.x = x; self.y = y; self.z = z; self.center = center }
    func world(_ p: V3) -> V3 { center + x * p.x + y * p.y + z * p.z }
}

enum Polygon {
    /// Positive ou négative selon le sens de parcours.
    static func signedArea(_ p: [V2]) -> Double {
        guard p.count > 2 else { return 0 }
        return p.indices.reduce(0) { $0 + cross(p[$1], p[($1 + 1) % p.count]) } / 2
    }
    static func perimeter(_ p: [V2]) -> Double { p.count < 2 ? 0 : p.indices.reduce(0) { $0 + norm(p[($1 + 1) % p.count] - p[$1]) } }
    static func centroid(_ p: [V2]) -> V2 {
        let a = signedArea(p)
        guard abs(a) > 1e-9 else { return p.isEmpty ? .zero : p.reduce(.zero, +) / Double(p.count) }
        return p.indices.reduce(V2.zero) { let q = p[($1 + 1) % p.count]; return $0 + (p[$1] + q) * cross(p[$1], q) } / (6 * a)
    }
    static func contains(_ p: [V2], _ q: V2) -> Bool {
        var inside = false
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            if (a.y > q.y) != (b.y > q.y), q.x < (b.x - a.x) * (q.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
        }
        return inside
    }
    /// Découpe en triangles par les « oreilles ». Suffisant pour un sol sans trou.
    static func triangles(_ polygon: [V2]) -> [(V2, V2, V2)] {
        var p = signedArea(polygon) < 0 ? polygon.reversed() : polygon, out: [(V2, V2, V2)] = []
        while p.count > 3 {
            guard let i = p.indices.first(where: { i in
                let a = p[(i + p.count - 1) % p.count], b = p[i], c = p[(i + 1) % p.count]
                guard cross(b - a, c - b) > 1e-12 else { return false }
                return !p.contains { q in q != a && q != b && q != c && cross(b - a, q - a) >= 0 && cross(c - b, q - b) >= 0 && cross(a - c, q - c) >= 0 }
            }) else { return out } // contour croisé : on garde ce qui est sûr
            out.append((p[(i + p.count - 1) % p.count], p[i], p[(i + 1) % p.count]))
            p.remove(at: i)
        }
        if p.count == 3 { out.append((p[0], p[1], p[2])) }
        return out
    }
}

/// Nombres à la française, indépendants des réglages de l'appareil : ils servent aussi aux fichiers exportés.
public enum Units {
    public static func number(_ v: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", v).replacingOccurrences(of: ".", with: ",") }
    public static func metres(_ v: Double) -> String { number(v, 2) + " m" }
    public static func squareMetres(_ v: Double) -> String { number(v, 1) + " m²" }
    public static func cubicMetres(_ v: Double) -> String { number(v, v < 1 ? 3 : 1) + " m³" }
    public static func millimetres(_ v: Double) -> String { "\(Int((v * 1000).rounded())) mm" }
    /// Une marge s'arrondit toujours vers le haut.
    public static func centimetres(_ v: Double) -> String { "\(Int((v * 100 - 1e-9).rounded(.up))) cm" }
}
