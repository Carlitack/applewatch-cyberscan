import Foundation

// Pendant le scan, l'iPhone propose parfois deux fois le même mur, un peu décalé, avant de se raviser.

extension RoomScan {
    /// Le même relevé, où chaque mur et chaque ouverture n'apparaît qu'une fois. Le plus grand l'emporte.
    /// Pour la maquette en direct seulement : deux murs proches, de part et d'autre d'une cloison, s'y confondent.
    public var tidied: RoomScan {
        var kept: [Surface] = [], home: [UUID: Surface] = [:]
        for w in surfaces.filter(\.isWall).sorted(by: { $0.width * $0.height > $1.width * $1.height }) {
            if !w.isCurved, let k = kept.first(where: { !$0.isCurved && $0.isTwin(of: w) }) { home[w.id] = k } else { kept.append(w) }
        }
        var holes: [Surface] = []
        for o in surfaces.filter({ if case .opening = $0.kind { true } else { false } }).sorted(by: { $0.width * $0.height > $1.width * $1.height }) {
            var o = o
            // L'ouverture d'un mur retiré rejoint le plan de celui qui reste.
            if let p = o.parent, let k = home[p] { o.parent = k.id; o.pose.center -= k.pose.z * dot(o.pose.center - k.pose.center, k.pose.z) }
            if !holes.contains(where: { $0.isTwin(of: o) }) { holes.append(o) }
        }
        var out = self
        out.surfaces = kept + holes + surfaces.filter { if case .floor = $0.kind { true } else { false } }
        return out
    }
}

extension RoomScan.Surface {
    /// Parallèle, à moins de 30 cm, et devant au moins la moitié de l'autre, plus petite.
    fileprivate func isTwin(of o: RoomScan.Surface) -> Bool {
        let e = o.pose.center - pose.center
        guard abs(dot(pose.x, o.pose.x)) > 0.97, abs(dot(e, pose.z)) < 0.3 else { return false }
        func shared(_ at: Double, _ mine: Double, _ other: Double) -> Double { min(mine / 2, at + other / 2) - max(-mine / 2, at - other / 2) }
        return shared(dot(e, pose.x), width, o.width) > o.width * 0.5 && shared(dot(e, pose.y), height, o.height) > o.height * 0.5
    }
    /// Distance au sol entre un point et la ligne du mur.
    func reach(to p: V2) -> Double {
        let e = V3(p.x - pose.center.x, 0, p.y - pose.center.z), x = dot(e, pose.x), over = max(0, abs(x) - width / 2), side = dot(e, pose.z)
        return (over * over + side * side).squareRoot()
    }
}
