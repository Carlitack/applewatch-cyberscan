import Foundation

/// Ce que l'iPhone garde d'une image de profondeur : des points de murs, de sols et de plafonds, au millimètre, vus de l'appareil.
public struct Keyframe: Sendable {
    /// Position en millimètres et normale sur 127, dans le repère de l'appareil : 10 octets au lieu de 24.
    public struct Point: Sendable, Equatable {
        public var x: Int16, y: Int16, z: Int16, nx: Int8, ny: Int8, nz: Int8
        public init(_ p: V3, normal n: V3) {
            func mm(_ v: Double) -> Int16 { Int16(max(-32_000, min(32_000, (v * 1000).rounded()))) }
            func unit(_ v: Double) -> Int8 { Int8(max(-127, min(127, (v * 127).rounded()))) }
            x = mm(p.x); y = mm(p.y); z = mm(p.z); nx = unit(n.x); ny = unit(n.y); nz = unit(n.z)
        }
        init(x: Int16, y: Int16, z: Int16, nx: Int8, ny: Int8, nz: Int8) { self.x = x; self.y = y; self.z = z; self.nx = nx; self.ny = ny; self.nz = nz }
        var position: V3 { V3(Double(x), Double(y), Double(z)) / 1000 }
        var normal: V3 { V3(Double(nx), Double(ny), Double(nz)) / 127 }
    }
    public var time: Double, pose: Pose, points: [Point]
    public init(time: Double, pose: Pose, points: [Point]) { self.time = time; self.pose = pose; self.points = points }

    /// Portée utile du LiDAR : au-delà, les mesures ne valent plus rien.
    static let reach = 0.3...4.5

    /// Un point sur `step`, sûr, loin des bords d'objets, sur une surface verticale, horizontale, ou qui penche au-dessus de l'iPhone (rampant).
    /// `depth` et `confidence` se lisent par ligne et colonne ; la confiance d'ARKit va de 0 à 2.
    public init(time: Double, camera c: DepthCamera, width: Int, height: Int, step: Int = 3, depth: (Int, Int) -> Double, confidence: (Int, Int) -> Int) {
        self.time = time; pose = c.pose; points = []
        let gap = 3
        // Hors `init` de Swift, une fermeture : la distance n'est lue que là où il le faut.
        func at(_ u: Int, _ v: Int) -> V3? {
            let d = depth(u, v)
            return d.isFinite && d > 0.1 && d < 8 ? V3((Double(u) - c.cx) / c.fx * d, -(Double(v) - c.cy) / c.fy * d, -d) : nil
        }
        points.reserveCapacity(width * height / (step * step))
        for v in stride(from: gap, to: height - gap, by: step) {
            for u in stride(from: gap, to: width - gap, by: step) {
                guard confidence(u, v) >= 2, let p = at(u, v), Self.reach ~= -p.z, let l = at(u - gap, v), let r = at(u + gap, v), let t = at(u, v - gap), let b = at(u, v + gap) else { continue }
                let across = r - l, down = b - t, n = cross(across, down), size = norm(n)
                guard size > 1e-9, max(norm(across), norm(down)) < 0.25 * -p.z else { continue }
                // La normale regarde l'appareil.
                let unit = n / (dot(n, p) > 0 ? -size : size), up = pose.x.y * unit.x + pose.y.y * unit.y + pose.z.y * unit.z
                if up < 0.25 || up > 0.97 { points.append(Point(p, normal: unit)) }
            }
        }
    }
}
