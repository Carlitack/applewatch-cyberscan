#if DEBUG
import Dispatch
import Foundation

extension FloorPlan {
    /// Bâtiment inventé aux dimensions connues, pour les essais. Absent des versions installées.
    public static var example: FloorPlan { example(at: nil).plan }
    static func example(at place: Georeference?) -> (plan: FloorPlan, scans: [RoomScan]) {
        func room(_ name: String?, _ x: Double, _ z: Double, _ w: Double, _ d: Double, floor y: Double, altitude: Double?, _ extra: (_ wall: [RoomScan.Surface]) -> ([RoomScan.Surface], [RoomScan.Object])) -> RoomScan {
            // Tout est tourné de 20° : le plan doit se redresser.
            let t = 20 * Double.pi / 180, X = V3(cos(t), 0, sin(t)), Z = V3(-sin(t), 0, cos(t)), Y = V3(0, 1, 0)
            func at(_ a: Double, _ h: Double, _ b: Double) -> V3 { X * a + Z * b + Y * (y + h) }
            func wall(_ a: Double, _ b: Double, _ l: Double, along: V3, normal: V3) -> RoomScan.Surface { .init(kind: .wall, pose: Pose(x: along, y: Y, z: normal, center: at(a, 1.25, b)), width: l, height: 2.5) }
            let walls = [wall(x + w / 2, z, w, along: X, normal: Z), wall(x + w, z + d / 2, d, along: Z, normal: -X), wall(x + w / 2, z + d, w, along: -X, normal: -Z), wall(x, z + d / 2, d, along: -Z, normal: X)]
            let (surfaces, objects) = extra(walls)
            return RoomScan(name: name, surfaces: walls + surfaces, objects: objects, altitude: altitude)
        }
        func hole(_ kind: FloorPlan.Opening.Kind, in w: RoomScan.Surface, at x: Double, _ width: Double, _ height: Double, sill: Double) -> RoomScan.Surface {
            var p = w.pose
            p.center += p.x * x + p.y * (sill + height / 2 - w.height / 2)
            return .init(kind: .opening(kind), pose: p, width: width, height: height, parent: w.id)
        }
        let scans = [
            room("Salon", 0, 0, 5, 4, floor: -1.4, altitude: 0) { w in
                ([hole(.door, in: w[1], at: 0.5, 0.9, 2.04, sill: 0), hole(.window, in: w[0], at: -1, 1.4, 1.2, sill: 0.9)],
                 [.init(kind: .table, pose: Pose(x: w[0].pose.x, y: V3(0, 1, 0), z: w[0].pose.z, center: w[0].pose.center + w[0].pose.z * 2 - V3(0, 0.88, 0)), size: V3(1.6, 0.74, 0.9))])
            },
            room("Chambre", 5.1, 0, 3, 4, floor: -1.4, altitude: 0.1) { w in ([hole(.window, in: w[1], at: 0, 1.2, 1.2, sill: 0.9)], []) },
            room(nil, 0, 0, 4, 3, floor: 1.4, altitude: 2.9) { w in ([hole(.opening, in: w[2], at: 0, 1, 2.1, sill: 0)], []) },
        ]
        // Un mur bombé et un sol creusé dans le salon.
        func dented(_ size: V2, at p: V2, _ depth: Double, tilt: Double = 0) -> Relief {
            let c = Int(size.x * 10), r = Int(size.y * 10)
            let v = (0..<(c * r)).map { k -> Int16 in
                let d = norm(V2(Double(k % c) + 0.5, Double(k / c) + 0.5) / 10 - p)
                return Int16(10_000 * (depth * exp(-d * d / 0.25) + 0.0015 * sin(Double(k % c) * 0.7) * cos(Double(k / c) * 0.9)))
            }
            return Relief(columns: c, rows: r, origin: .zero, values: v, slope: V2(0, tilt), slopeSigma: 0.005, sigma: 0.002)
        }
        // La pièce du haut est sous les combles : 1 m contre un mur, puis 45° jusqu'à 2,50 m.
        let attic = Ceiling(columns: 40, rows: 30, origin: .zero, values: (0..<1200).map { Int16(min(2500, 1050 + $0 / 40 * 100)) })
        let plan = FloorPlan(scans: scans, reliefs: [scans[0].surfaces[2].id: dented(V2(5, 2.5), at: V2(3.4, 1.3), 0.018, tilt: 0.016), scans[0].surfaces[3].id: dented(V2(4, 2.5), at: V2(1, 1), 0.004),
                                                 scans[0].id: dented(V2(5, 4), at: V2(1.6, 2.6), -0.014)], ceilings: [scans[2].id: attic], place: place)
        return (plan, scans)
    }
}

extension FloorPlan {
    /// Appartement meublé inventé : chaque sorte de meuble y est, à sa place habituelle.
    public static var home: FloorPlan {
        typealias Hole = (wall: Int, kind: Opening.Kind, at: Double, width: Double, height: Double, sill: Double)
        typealias Thing = (kind: Item.Kind, x: Double, z: Double, w: Double, d: Double, h: Double, base: Double, turn: Double, style: Item.Style?)
        let up = V3(0, 1, 0)
        func room(_ name: String, _ x: Double, _ z: Double, _ w: Double, _ d: Double, _ holes: [Hole], _ things: [Thing]) -> RoomScan {
            func wall(_ a: Double, _ b: Double, _ l: Double, _ along: V3, _ n: V3) -> RoomScan.Surface { .init(kind: .wall, pose: Pose(x: along, y: up, z: n, center: V3(a, 1.25, b)), width: l, height: 2.5) }
            let X = V3(1, 0, 0), Z = V3(0, 0, 1), walls = [wall(x + w / 2, z, w, X, Z), wall(x + w, z + d / 2, d, Z, -X), wall(x + w / 2, z + d, w, -X, -Z), wall(x, z + d / 2, d, -Z, X)]
            let open = holes.map { h -> RoomScan.Surface in
                var p = walls[h.wall].pose
                p.center += p.x * h.at + p.y * (h.sill + h.height / 2 - 1.25)
                return .init(kind: .opening(h.kind), pose: p, width: h.width, height: h.height, parent: walls[h.wall].id)
            }
            return RoomScan(name: name, surfaces: walls + open, objects: things.map { t in
                let a = t.turn * .pi / 180
                return .init(kind: t.kind, pose: Pose(x: V3(cos(a), 0, sin(a)), y: up, z: V3(-sin(a), 0, cos(a)), center: V3(x + t.x, t.base + t.h / 2, z + t.z)), size: V3(t.w, t.h, t.d), style: t.style)
            })
        }
        return FloorPlan(scans: [
            room("Salon", 0, 0, 5.4, 4.2, [(0, .window, -1.2, 1.8, 1.35, 0.85), (0, .window, 1.4, 1.2, 1.35, 0.85), (2, .door, 1.7, 0.9, 2.04, 0)], [
                (.sofa, 1.5, 0.52, 2.2, 0.92, 0.82, 0, 0, nil), (.table, 1.5, 1.75, 1.1, 0.6, 0.4, 0, 0, .coffee), (.chair, 3.1, 1.5, 0.8, 0.8, 0.85, 0, 90, .armchair),
                (.storage, 1.5, 3.98, 1.7, 0.42, 0.5, 0, 180, nil), (.television, 1.5, 3.98, 1.25, 0.2, 0.75, 0.5, 180, nil), (.storage, 5.24, 0.9, 1.1, 0.3, 2.0, 0, 90, .shelf),
                (.table, 4.1, 2.8, 1.5, 0.85, 0.75, 0, 0, nil), (.chair, 3.75, 2.2, 0.45, 0.5, 0.88, 0, 0, nil), (.chair, 4.45, 2.2, 0.45, 0.5, 0.88, 0, 0, nil), (.chair, 3.75, 3.4, 0.45, 0.5, 0.88, 0, 0, nil), (.chair, 4.45, 3.4, 0.45, 0.5, 0.88, 0, 0, nil),
                (.fireplace, 5.2, 3.6, 1.1, 0.4, 1.1, 0, 90, nil)]),
            room("Cuisine", 5.5, 0, 3.2, 4.2, [(0, .window, 0, 1.2, 1.05, 1.1), (3, .opening, 0.1, 1.1, 2.1, 0)], [
                (.storage, 1.0, 0.3, 2.0, 0.6, 0.9, 0, 0, nil), (.sink, 1.1, 0.3, 0.6, 0.45, 0.2, 0.7, 0, nil), (.dishwasher, 2.3, 0.3, 0.6, 0.6, 0.9, 0, 0, nil), (.storage, 2.9, 0.3, 0.6, 0.6, 0.9, 0, 0, nil),
                (.storage, 2.9, 0.9, 0.6, 0.6, 0.9, 0, 90, nil), (.oven, 2.9, 1.5, 0.6, 0.6, 0.9, 0, 90, nil), (.stove, 2.9, 1.5, 0.58, 0.5, 0.06, 0.87, 90, nil), (.storage, 2.9, 2.2, 0.8, 0.6, 0.9, 0, 90, nil), (.refrigerator, 2.86, 3.0, 0.7, 0.68, 1.85, 0, 90, nil),
                (.storage, 3.02, 1.45, 1.9, 0.35, 0.7, 1.45, 90, nil), (.table, 1.1, 3.0, 0.9, 0.9, 0.74, 0, 0, .roundTable), (.chair, 1.1, 2.3, 0.4, 0.4, 0.65, 0, 0, .stool), (.chair, 0.45, 3.2, 0.4, 0.4, 0.65, 0, 0, .stool)]),
            room("Chambre", 0, 5.5, 4.2, 3.6, [(3, .window, 0, 1.4, 1.35, 0.85), (0, .door, 1.4, 0.85, 2.04, 0)], [
                (.bed, 1.9, 2.55, 1.6, 2.05, 1.0, 0, 180, nil), (.storage, 0.8, 3.38, 0.45, 0.4, 0.5, 0, 180, nil), (.storage, 3.0, 3.38, 0.45, 0.4, 0.5, 0, 180, nil), (.storage, 3.9, 1.9, 1.8, 0.6, 2.2, 0, 90, nil), (.table, 0.95, 0.32, 1.2, 0.6, 0.74, 0, 0, nil), (.chair, 0.95, 0.95, 0.6, 0.6, 1.0, 0, 0, .swivel)]),
            room("Salle de bains", 4.3, 5.5, 2.5, 3.6, [(0, .door, 0.4, 0.8, 2.04, 0), (2, .window, 0.5, 0.6, 0.6, 1.5)], [
                (.bathtub, 0.9, 3.23, 1.7, 0.72, 0.56, 0, 180, nil), (.sink, 0.27, 1.6, 0.9, 0.5, 0.86, 0, 270, nil), (.toilet, 0.35, 0.6, 0.38, 0.66, 0.8, 0, 270, nil), (.washer, 2.18, 1.4, 0.6, 0.6, 0.86, 0, 90, nil)]),
            room("Entrée", 0, 4.3, 8.7, 1.1, [(1, .door, 0, 0.95, 2.1, 0), (0, .door, -1.35, 0.9, 2.04, 0), (2, .door, 0.85, 0.85, 2.04, 0)], [(.storage, 6.4, 0.2, 1.0, 0.36, 0.95, 0, 0, nil)]),
        ])
    }
}

/// Pièce inventée vue de l'intérieur, avec une balle au sol : tout est calculé, donc connu au millimètre.
public struct ExampleRoom: Sendable {
    public var size = V3(3, 2.4, 2.6), ball: (centre: V3, radius: Double)? = (V3(2, 0.4, 1.3), 0.4)
    public init() {}

    /// Les surfaces planes que l'iPhone y reconnaîtrait.
    public var panels: [Panel] {
        let x = V3(1, 0, 0), y = V3(0, 1, 0), z = V3(0, 0, 1), m = size / 2
        return [Panel(.floor, center: V3(m.x, 0, m.z), x: x, z: z, width: size.x, depth: size.z), Panel(.ceiling, center: V3(m.x, size.y, m.z), x: x, z: z, width: size.x, depth: size.z),
                Panel(.wall, center: V3(m.x, m.y, 0), x: x, z: y, width: size.x, depth: size.y), Panel(.wall, center: V3(m.x, m.y, size.z), x: x, z: y, width: size.x, depth: size.y),
                Panel(.wall, center: V3(0, m.y, m.z), x: z, z: y, width: size.z, depth: size.y), Panel(.wall, center: V3(size.x, m.y, m.z), x: z, z: y, width: size.z, depth: size.y)]
    }
    /// Ce que l'iPhone y reconnaîtrait : quatre murs, une porte, une fenêtre, et un fauteuil à la place de la balle.
    public var scan: RoomScan {
        let up = V3(0, 1, 0), X = V3(1, 0, 0), Z = V3(0, 0, 1), m = size / 2
        func wall(_ c: V3, _ along: V3, _ n: V3, _ l: Double) -> RoomScan.Surface { .init(kind: .wall, pose: Pose(x: along, y: up, z: n, center: c), width: l, height: size.y) }
        let walls = [wall(V3(m.x, m.y, 0), X, Z, size.x), wall(V3(size.x, m.y, m.z), Z, -X, size.z), wall(V3(m.x, m.y, size.z), -X, -Z, size.x), wall(V3(0, m.y, m.z), -Z, X, size.z)]
        func hole(_ k: FloorPlan.Opening.Kind, _ w: RoomScan.Surface, _ x: Double, _ width: Double, _ height: Double, _ sill: Double) -> RoomScan.Surface {
            var p = w.pose
            p.center += p.x * x + up * (sill + height / 2 - m.y)
            return .init(kind: .opening(k), pose: p, width: width, height: height, parent: w.id)
        }
        let seat = ball.map { b in [RoomScan.Object(kind: .chair, pose: Pose(x: X, y: up, z: Z, center: b.centre), size: V3(repeating: b.radius * 2), style: .armchair)] } ?? []
        return RoomScan(name: nil, surfaces: walls + [hole(.door, walls[2], 0.6, 0.9, 2.04, 0), hole(.window, walls[0], 0, 1.2, 1.1, 0.9)], objects: seat)
    }
    /// Distance le long du rayon, et couleur : sol rouge, plafond bleu, murs verts, balle blanche.
    func hit(_ o: V3, _ d: V3) -> (Double, [UInt8]) {
        var best = (Double.infinity, [UInt8](repeating: 0, count: 3))
        for k in 0..<3 where abs(d[k]) > 1e-9 {
            let t = ((d[k] > 0 ? size[k] : 0) - o[k]) / d[k]
            if t > 0, t < best.0 { best = (t, k == 1 ? (d[k] > 0 ? [20, 40, 220] : [220, 30, 20]) : [30, 200, 40]) }
        }
        if let (c, r) = ball {
            let q = o - c, a = dot(d, d), b = dot(q, d), e = b * b - a * (dot(q, q) - r * r)
            if e > 0 { let t = (-b - e.squareRoot()) / a; if t > 0, t < best.0 { best = (t, [240, 240, 240]) } }
        }
        return best
    }
    func frame(from o: V3, yaw: Double, pitch: Double, noise: Double = 0, seed: Int = 0) -> DepthFrame {
        let forward = V3(cos(yaw) * cos(pitch), sin(pitch), sin(yaw) * cos(pitch)), right = V3(-sin(yaw), 0, cos(yaw)), up = cross(right, forward), w = 128, h = 96
        let c = DepthCamera(fx: 105, fy: 105, cx: 63.5, cy: 47.5, pose: Pose(x: right, y: up, z: -forward, center: o))
        var depth: [Float] = [], colour: [UInt8] = []
        for v in 0..<h { for u in 0..<w {
            let x = (Double(u) - c.cx) / c.fx, y = (Double(v) - c.cy) / c.fy, r = hit(o, forward + right * x - up * y), k = Double((u * 7919 + v * 104_729 + seed * 1299) % 1000) / 500 - 1
            depth.append(Float(r.0 + k * noise)); colour += r.1
        } }
        return DepthFrame(camera: c, width: w, height: h, depth: depth, confidence: [UInt8](repeating: 2, count: w * h), colour: colour, colourWidth: w, colourHeight: h)
    }
    /// Même pièce, avec un motif peint partout : ce que verrait l'appareil photo.
    func paint(_ p: V3, _ base: [UInt8]) -> [UInt8] {
        let a: Double = sin(p.x * 21 + 2 * sin(p.z * 9)), b: Double = sin(p.y * 19 + 2 * sin(p.x * 7)), c: Double = sin(p.z * 23 + 2 * sin(p.y * 8)), k = (a + b + c) * 14 + 60
        return base.map { v -> UInt8 in UInt8(max(0, min(255, Double(v) * 0.6 + k))) }
    }
    /// Vue et image, rouge, vert, bleu.
    public func photo(from o: V3, yaw: Double, pitch: Double, width w: Int = 640, height h: Int = 480) -> (view: Viewpoint, rgb: [UInt8]) {
        let forward = V3(cos(yaw) * cos(pitch), sin(pitch), sin(yaw) * cos(pitch)), right = V3(-sin(yaw), 0, cos(yaw)), up = cross(right, forward), f = Double(w) * 0.8
        let c = DepthCamera(fx: f, fy: f, cx: Double(w - 1) / 2, cy: Double(h - 1) / 2, pose: Pose(x: right, y: up, z: -forward, center: o))
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        rgb.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: h) { v in for u in 0..<w {
                let d = forward + right * ((Double(u) - c.cx) / f) - up * ((Double(v) - c.cy) / f), r = hit(o, d), p = paint(o + d * r.0, r.1)
                for k in 0..<3 { out[(v * w + u) * 3 + k] = p[k] }
            } }
        }
        return (Viewpoint(camera: c, width: w, height: h), rgb)
    }
    public func photo(_ i: Int, width: Int = 480, height: Int = 360) -> (view: Viewpoint, rgb: [UInt8]) {
        let ring = i / 12, eye = V3(1 + 0.25 * Double(ring), 1.3, i % 2 == 0 ? 1.1 : 1.5), yaw: Double = Double(i) * Double.pi / 6 + 0.17 * Double(ring)
        return photo(from: eye, yaw: yaw, pitch: Double(ring) * 0.5 - 0.6, width: width, height: height)
    }
    /// Trois tours de douze photos : chaque endroit est vu sur trois ou quatre, comme dans un vrai scan.
    public func photos(width: Int = 480, height: Int = 360) -> [(view: Viewpoint, rgb: [UInt8])] {
        (0..<Self.count).map { photo($0, width: width, height: height) }
    }
    /// Deux tours de la pièce, en regardant le sol, les murs puis le plafond.
    public static let count = 36
    public func frame(_ i: Int, noise: Double = 0.006) -> DepthFrame {
        frame(from: V3(1 + 0.2 * sin(Double(i)), 1.3, 1.3), yaw: Double(i) / 36 * 4 * .pi, pitch: i % 3 == 0 ? -0.8 : i % 3 == 1 ? 0 : 0.7, noise: noise, seed: i)
    }
    func scan(into v: Volume, noise: Double = 0.006) { for i in 0..<Self.count { v.add(frame(i, noise: noise)) } }
}
#endif
