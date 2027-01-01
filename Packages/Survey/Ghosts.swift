import Foundation

// Une vitre ou un miroir renvoie des surfaces qui n'existent pas, ou pas là : elles flottent derrière les murs.

extension Skin {
    private struct Block: Hashable { var x: Int32, y: Int32, z: Int32 }
    private struct Pane { var centre: V3, x: V3, y: V3, z: V3, wide: Double, tall: Double
        init(_ s: RoomScan.Surface) { centre = s.pose.center; x = s.pose.x; y = s.pose.y; z = s.pose.z; wide = s.width / 2; tall = s.height / 2 }
        func holds(_ p: V3, _ edge: Double, _ deep: Double) -> Bool {
            let e = p - centre
            return abs(dot(e, x)) < wide + edge && abs(dot(e, y)) < tall + edge && abs(dot(e, z)) < deep
        }
    }

    /// Retire ce que le LiDAR n'a vu qu'au travers d'un mur : reflets d'un miroir, et dehors vu par une vitre.
    ///
    /// Un rayon ne traverse pas un mur. Ce qu'il a vu par une porte ou un passage reste, comme une pièce où l'on est entré.
    /// Derrière un mur sans fenêtre reconnue, les 80 premiers centimètres restent aussi : ce peut être une niche.
    /// Sans les images du scan, rien ne le prouve : rien n'est retiré.
    public func cleared(_ scans: [RoomScan], footage: Footage?, nudges: [Nudge] = []) -> Skin {
        let all = scans.flatMap(\.surfaces), walls = all.filter { $0.isWall && $0.isSure && !$0.isCurved }.map(Pane.init)
        guard let footage, footage.count > 0, !walls.isEmpty, !triangles.isEmpty, positions.count == colours.count else { return self }
        var doors: [Pane] = [], windows: [Pane] = []
        for s in all { if case .opening(let k) = s.kind { if k == .window { windows.append(Pane(s)) } else { doors.append(Pane(s)) } } }

        // Dix centimètres de côté suffisent pour juger.
        let side: Float = 0.1
        func block(_ p: F3) -> Block { Block(x: Int32((p.x / side).rounded(.down)), y: Int32((p.y / side).rounded(.down)), z: Int32((p.z / side).rounded(.down))) }
        var place: [Block: Int] = [:], middle: [V3] = [], number: [Double] = [], home = [Int](repeating: 0, count: positions.count)
        for i in positions.indices {
            let b = block(positions[i])
            if let j = place[b] { middle[j] += V3(positions[i]); number[j] += 1; home[i] = j }
            else { place[b] = middle.count; home[i] = middle.count; middle.append(V3(positions[i])); number.append(1) }
        }
        for j in middle.indices { middle[j] /= number[j] }

        /// Vrai si, de l'appareil à ce point, il y a un mur sans porte.
        func isBlocked(_ eye: V3, _ p: V3) -> Bool {
            for w in walls {
                let a = dot(eye - w.centre, w.z), b = dot(p - w.centre, w.z)
                guard a * b < 0, abs(a) > 0.05, abs(b) > 0.25 else { continue }
                let q = eye + (p - eye) * (a / (a - b))
                guard w.holds(q, -0.08, 0.01), !doors.contains(where: { $0.holds(q, 0.15, 0.4) }) else { continue }
                if abs(b) > 0.8 || windows.contains(where: { $0.holds(q, 0.1, 0.4) }) { return true }
            }
            return false
        }
        var blocked = [Int](repeating: 0, count: middle.count), free = blocked
        for k in stride(from: 0, to: footage.count, by: max(1, footage.count / 300)) {
            var f = footage.frame(k)
            if k < nudges.count { f.camera.pose = nudges[k].applied(to: f.camera.pose) }
            let c = f.camera, eye = c.pose.center
            for j in middle.indices {
                let e = middle[j] - eye, far = -dot(e, c.pose.z)
                guard far > 0.2, far < 8 else { continue }
                let u = dot(e, c.pose.x) / far * c.fx + c.cx, v = -dot(e, c.pose.y) / far * c.fy + c.cy
                guard u >= 0, v >= 0, u < Double(f.width - 1), v < Double(f.height - 1) else { continue }
                let d = Double(f.depth[Int(v + 0.5) * f.width + Int(u + 0.5)])
                guard d > 0.05, abs(d - far) < 0.1 + far * 0.02 else { continue }
                if isBlocked(eye, middle[j]) { blocked[j] += 1 } else { free[j] += 1 }
            }
        }
        let isGhost = middle.indices.map { blocked[$0] >= 2 && blocked[$0] > free[$0] * 4 }
        let gone = home.reduce(0) { $0 + (isGhost[$1] ? 1 : 0) }
        // Autant de surface derrière les murs : ce sont les murs reconnus qui sont faux.
        guard gone > 0, Double(gone) < 0.35 * Double(positions.count) else { return self }
        return kept { !isGhost[home[$0]] }.cleaned(faint: 24)
    }
}
