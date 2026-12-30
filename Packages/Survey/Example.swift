#if DEBUG
import Foundation

extension FloorPlan {
    /// Bâtiment inventé aux dimensions connues, pour les essais. Absent des versions installées.
    public static var example: FloorPlan {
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
        return FloorPlan(scans: scans, reliefs: [scans[0].surfaces[2].id: dented(V2(5, 2.5), at: V2(3.4, 1.3), 0.018, tilt: 0.016), scans[0].surfaces[3].id: dented(V2(4, 2.5), at: V2(1, 1), 0.004),
                                                 scans[0].id: dented(V2(5, 4), at: V2(1.6, 2.6), -0.014)])
    }
}
#endif
