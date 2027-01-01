import Foundation

// Ce que le LiDAR a vu de travers, trop peu, ou pas du tout : bords, objets sombres, vitres et miroirs.

extension Skin {
    /// Ajoute ce qui manque, sans toucher à ce qui est là.
    ///
    /// D'abord la surface à peine vue, que l'assemblage écarte par prudence : gardée seulement là où il n'y a rien d'autre, en morceaux assez grands,
    /// et si une photo peut la voir. Puis un plan à la place des vitres, des miroirs et du noir, qui ne renvoient pas le LiDAR :
    /// dans un mur ou une ouverture que l'iPhone a reconnus, et jamais là où un endroit réel a été vu derrière.
    /// `eyes` : d'où les photos ont été prises. Tout est dans le même repère.
    public func completed(voxel: Float, volume: Volume? = nil, scans: [RoomScan], eyes: [DepthCamera]) -> Skin {
        guard positions.count > 500, positions.count == normals.count, positions.count == colours.count else { return self }
        let panes = self.panes(scans, eyes, voxel)
        var out = self
        if let volume, !eyes.isEmpty { out.add(faint(volume, voxel, scans, panes, eyes)) }
        for p in panes { out.add(p.skin) }
        return out
    }
    /// Bords libres adoucis le long de leur ligne : le LiDAR les rend en dents de scie. Rien d'autre ne bouge, et jamais de plus de `most`.
    public func evened(most: Float = 0.015) -> Skin {
        let near = Painter.neighbours(triangles)
        var one = [Int32](repeating: -1, count: positions.count), two = one, number = [Int](repeating: 0, count: positions.count)
        for i in near.indices where near[i] < 0 {
            let a = Int(triangles[i]), b = Int(triangles[i % 3 == 2 ? i - 2 : i + 1])
            for (p, q) in [(a, b), (b, a)] { if number[p] == 0 { one[p] = Int32(q) } else { two[p] = Int32(q) }; number[p] += 1 }
        }
        let edge = positions.indices.filter { number[$0] == 2 }
        guard !edge.isEmpty else { return self }
        var out = self
        // Aller puis retour : les dents partent, la longueur reste.
        for pass in 0..<30 {
            let k: Float = pass >= 24 || pass % 2 == 0 ? 0.5 : -0.53, now = out.positions
            for i in edge { out.positions[i] = now[i] + ((now[Int(one[i])] + now[Int(two[i])]) / 2 - now[i]) * k }
        }
        for i in edge { let d = out.positions[i] - positions[i], l = length(d); if l > most { out.positions[i] = positions[i] + d * (most / l) } }
        // Un triangle retourné deviendrait un trou.
        for _ in 0..<3 {
            var bad: [Int] = []
            for i in stride(from: 0, to: triangles.count, by: 3) {
                let a = Int(triangles[i]), b = Int(triangles[i + 1]), c = Int(triangles[i + 2])
                guard number[a] == 2 || number[b] == 2 || number[c] == 2 else { continue }
                let was = crossed(positions[b] - positions[a], positions[c] - positions[a]), now = crossed(out.positions[b] - out.positions[a], out.positions[c] - out.positions[a])
                if dotted(was, now) <= 0 { bad += [a, b, c] }
            }
            if bad.isEmpty { break }
            for i in bad { out.positions[i] = positions[i] }
        }
        return out
    }
    private mutating func add(_ s: Skin) {
        let n = UInt32(positions.count)
        positions += s.positions; normals += s.normals; colours += s.colours; triangles += s.triangles.map { $0 + n }
    }

    // MARK: Surface à peine vue

    private struct Spot: Hashable { var x: Int32, y: Int32, z: Int32
        init(_ x: Int32, _ y: Int32, _ z: Int32) { self.x = x; self.y = y; self.z = z }
        init(_ p: F3, _ side: Float) { x = Int32((p.x / side).rounded(.down)); y = Int32((p.y / side).rounded(.down)); z = Int32((p.z / side).rounded(.down)) }
    }

    private func faint(_ volume: Volume, _ voxel: Float, _ scans: [RoomScan], _ panes: [Pane], _ eyes: [DepthCamera]) -> Skin {
        let all = volume.skin(least: 10).cleaned().smoothed(most: voxel * 0.6).single(voxel: voxel), side = max(0.015, voxel * 1.5)
        var known: Set<Spot> = [], verdicts: [Spot: Bool] = [:], sights: [Spot: Bool] = [:]
        known.reserveCapacity(positions.count / 2)
        for p in positions { known.insert(Spot(p, side)) }
        /// Rien à moins d'une case.
        func isNew(_ p: F3) -> Bool {
            let s = Spot(p, side)
            if let v = verdicts[s] { return v }
            var v = true
            search: for x in -1...1 { for y in -1...1 { for z in -1...1 where known.contains(Spot(s.x + Int32(x), s.y + Int32(y), s.z + Int32(z))) { v = false; break search } } }
            verdicts[s] = v
            return v
        }
        // Un rayon ne traverse ni un mur ni une vitre : ce qu'on croit voir derrière est un reflet.
        let surfaces = scans.flatMap(\.surfaces), walls = surfaces.filter { $0.isWall && $0.isSure && !$0.isCurved }, glass = panes.filter(\.isOpening).map(\.surface)
        let ways = surfaces.filter { s in if case .opening = s.kind { !glass.contains { $0.id == s.id } } else { false } }
        func isStopped(_ eye: V3, _ p: V3) -> Bool {
            for (list, isGlass) in [(walls, false), (glass, true)] { for w in list {
                let a = dot(eye - w.pose.center, w.pose.z), b = dot(p - w.pose.center, w.pose.z)
                guard a * b < 0, abs(a) > 0.05, abs(b) > 0.15 else { continue }
                let q = eye + (p - eye) * (a / (a - b))
                if w.holds(q, -0.05, 0.01), isGlass || !ways.contains(where: { $0.holds(q, 0.15, 0.4) }) { return true }
            } }
            return false
        }
        let views = stride(from: 0, to: eyes.count, by: max(1, eyes.count / 100)).map { eyes[$0] }
        func isSighted(_ p: F3) -> Bool {
            let s = Spot(p, 0.1)
            if let v = sights[s] { return v }
            let q = V3((Double(s.x) + 0.5) * 0.1, (Double(s.y) + 0.5) * 0.1, (Double(s.z) + 0.5) * 0.1)
            let v = views.contains { c in
                let e = q - c.pose.center, far = -dot(e, c.pose.z)
                guard far > 0.15, far < 6, abs(dot(e, c.pose.x)) * c.fx < far * c.cx * 1.1, abs(dot(e, c.pose.y)) * c.fy < far * c.cy * 1.1 else { return false }
                return !isStopped(c.pose.center, q)
            }
            sights[s] = v
            return v
        }
        var fresh = all.positions.indices.map { isNew(all.positions[$0]) && isSighted(all.positions[$0]) }
        // Les miettes ne servent à rien.
        let parts = all.kept { fresh[$0] }.cleaned(share: 1, least: 0.08)
        var wanted: Set<Spot> = []
        for p in parts.positions { wanted.insert(Spot(p, voxel * 0.5)) }
        for i in fresh.indices where fresh[i] { fresh[i] = wanted.contains(Spot(all.positions[i], voxel * 0.5)) }
        // Un bord de plus sur ce qui était déjà là : aucune fente au raccord.
        for _ in 0..<3 {
            let now = fresh
            for i in stride(from: 0, to: all.triangles.count, by: 3) {
                let a = Int(all.triangles[i]), b = Int(all.triangles[i + 1]), c = Int(all.triangles[i + 2])
                if now[a] || now[b] || now[c] { fresh[a] = true; fresh[b] = true; fresh[c] = true }
            }
        }
        var out = all.kept { fresh[$0] }
        for i in out.colours.indices { out.colours[i].w = max(out.colours[i].w, Self.rebuiltMark + 1) }
        return out
    }

    // MARK: Vitres, miroirs et noir

    private struct Pane { var surface: RoomScan.Surface, skin: Skin, isOpening: Bool }

    private func panes(_ scans: [RoomScan], _ eyes: [DepthCamera], _ voxel: Float) -> [Pane] {
        let surfaces = scans.flatMap(\.surfaces).filter { $0.isSure && !$0.isCurved && $0.width > 0.3 && $0.height > 0.3 && $0.width < 30 && $0.height < ($0.isFloor ? 30 : 10) }
        let openings = surfaces.filter { if case .opening = $0.kind { true } else { false } }
        var middle = V3.zero
        for p in positions { middle += V3(p) }
        middle = middle / Double(positions.count)
        let from = eyes.isEmpty ? [middle] : eyes.map(\.pose.center)
        return surfaces.compactMap { (s: RoomScan.Surface) -> Pane? in
            switch s.kind {
            case .wall: pane(s, without: openings, from, voxel)
            // Un passage sans porte n'a pas de vitre.
            case .opening(let k): k == .opening ? nil : pane(s, without: [], from, voxel)
            case .floor: pane(s, without: [], from, voxel)
            }
        }
    }

    /// Le plan d'un mur ou d'une ouverture, là où rien n'a été vu. Vide s'il n'y manque rien.
    private func pane(_ s: RoomScan.Surface, without openings: [RoomScan.Surface], _ eyes: [V3], _ voxel: Float) -> Pane? {
        let side = max(0.04, Double(voxel) * 2), wide = Int(s.width / side), tall = Int(s.height / side), X = F3(s.pose.x), Y = F3(s.pose.y), Z = F3(s.pose.z), O = F3(s.pose.center)
        let isFloor = s.isFloor, isOpening = !s.isWall && !isFloor, left = Float(s.width) / 2, low = Float(s.height) / 2, step = (left * 2 / Float(wide), low * 2 / Float(tall))
        let sides = eyes.map { dot($0 - s.pose.center, s.pose.z) }.sorted(), front: Float = sides[sides.count / 2] >= 0 ? 1 : -1
        // Ce qui a été vu sur ce plan, et derrière lui.
        var seen = [Bool](repeating: false, count: wide * tall), behind = seen, above = seen, depths: [Float] = [], colour = F3.zero, tints: [Int: (F3, Float)] = [:]
        /// Carreau devant lequel se trouve ce point, et distance au plan.
        func cell(_ p: F3) -> (Int, Float)? {
            let e = p - O, h = dotted(e, Z)
            guard abs(h) < 2.5 else { return nil }
            let x = dotted(e, X), y = dotted(e, Y)
            guard abs(x) < left, abs(y) < low else { return nil }
            return (min(tall - 1, Int((y + low) / step.1)) * wide + min(wide - 1, Int((x + left) / step.0)), h)
        }
        // Le milieu des triangles compte aussi : une surface aux grandes mailles n'a pas un point par carreau.
        var made = [Bool](repeating: false, count: wide * tall)
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let a = Int(triangles[i])
            guard let (k, h) = cell((positions[a] + positions[Int(triangles[i + 1])] + positions[Int(triangles[i + 2])]) / 3), abs(h) < 0.2 else { continue }
            seen[k] = true
            if colours[a].w == Self.rebuiltMark { made[k] = true }
        }
        /// Grand carreau de sol, d'environ 25 cm : sa teinte sert à ce qui manque autour.
        let coarse = max(1, Int(0.25 / side)), across = wide / coarse + 1
        func bin(_ k: Int) -> Int { k / wide / coarse * across + k % wide / coarse }
        for i in positions.indices {
            guard let (k, h) = cell(positions[i]) else { continue }
            if abs(h) < 0.2 {
                seen[k] = true
                if abs(dotted(normals[i], Z)) > 0.8 { depths.append(h); let c = colours[i], t = F3(Float(c.x), Float(c.y), Float(c.z)); colour += t; if isFloor, c.w != Self.rebuiltMark { let j = bin(k), o = tints[j] ?? (.zero, 0); tints[j] = (o.0 + t, o.1 + 1) } }
            } else if isFloor, h * front > 0, h * front < 1.6 { above[k] = true
            } else if h * front < 0 { behind[k] = true }
        }
        depths.sort()
        let at = depths.count > 50 ? depths[depths.count / 2] : 0
        func centre(_ k: Int) -> F3 { O + X * ((Float(k % wide) + 0.5) * step.0 - left) + Y * ((Float(k / wide) + 0.5) * step.1 - low) + Z * at }
        /// Un endroit réel a été vu derrière, autour de ce carreau : c'est une ouverture.
        func isThrough(_ k: Int) -> Bool {
            var n = 0, of = 0
            for y in max(0, k / wide - 4)...min(tall - 1, k / wide + 4) { for x in max(0, k % wide - 4)...min(wide - 1, k % wide + 4) { of += 1; if behind[y * wide + x] { n += 1 } } }
            return n * 4 >= of
        }
        var empty = seen.indices.map { (k: Int) -> Bool in !seen[k] && !isThrough(k) && !openings.contains { $0.holds(V3(centre(k)), 0.06, 0.3) } }
        // Le sol ne continue que sous les meubles et dans ses petits trous, jamais au-delà de ce qui a été vu.
        if isFloor {
            let r = Int(0.4 / side), known = seen.indices.map { seen[$0] || above[$0] }
            func grown(_ m: [Bool]) -> [Bool] {
                var m = m
                for (count, length, hop, line) in [(tall, wide, 1, wide), (wide, tall, wide, 1)] {
                    let from = m
                    for l in 0..<count {
                        var last = -r - 1
                        for i in 0..<length { if from[l * line + i * hop] { last = i }; if i - last <= r { m[l * line + i * hop] = true } }
                        last = length + r
                        for i in (0..<length).reversed() { if from[l * line + i * hop] { last = i }; if last - i <= r { m[l * line + i * hop] = true } }
                    }
                }
                return m
            }
            let out = grown(grown(known).map { !$0 })
            for k in empty.indices where out[k] { empty[k] = false }
        }
        // Déjà fermée une première fois : elle arrête toujours les reflets.
        if isOpening, made.filter({ $0 }).count * 5 >= made.count * 2 { return Pane(surface: s, skin: Skin(), isOpening: true) }
        // Une ouverture est vitrée ou fermée en entier, ou elle est ouverte.
        let missing = seen.filter { !$0 }.count
        if isOpening, empty.filter({ $0 }).count * 4 < missing * 3 { return nil }
        // Les carreaux isolés ne valent pas la peine.
        func beside(_ k: Int) -> [Int] { [k % wide > 0 ? k - 1 : -1, k % wide < wide - 1 ? k + 1 : -1, k - wide, k + wide < empty.count ? k + wide : -1].filter { $0 >= 0 } }
        var rest = empty
        for k in rest.indices where rest[k] {
            var part = [k], n = 0
            rest[k] = false
            while n < part.count { for j in beside(part[n]) where rest[j] { rest[j] = false; part.append(j) }; n += 1 }
            if part.count < 6 { for j in part { empty[j] = false } }
        }
        guard empty.contains(true) else { return nil }

        // Un carreau de plus sous ce qui a été vu, et le plan juste derrière : aucune fente, et le vrai reste devant.
        var laid = empty
        for k in empty.indices where empty[k] {
            for y in max(0, k / wide - 1)...min(tall - 1, k / wide + 1) { for x in max(0, k % wide - 1)...min(wide - 1, k % wide + 1) {
                let j = y * wide + x
                if !openings.contains(where: { $0.holds(V3(centre(j)), 0, 0.3) }) { laid[j] = true }
            } }
        }
        if !depths.isEmpty { colour /= Float(depths.count) }
        let tint = isOpening || depths.isEmpty ? F3(118, 130, 138) : colour, look = SIMD4(UInt8(tint.x), UInt8(tint.y), UInt8(tint.z), Self.rebuiltMark), face = Z * front, back = face * -0.004
        var out = Skin(), index: [Int: UInt32] = [:]
        func corner(_ x: Int, _ y: Int) -> UInt32 {
            let key = y * (wide + 1) + x
            if let i = index[key] { return i }
            let i = UInt32(out.positions.count)
            var look = look
            if isFloor {
                let u = min(x, wide - 1) / coarse, v = min(y, tall - 1) / coarse
                for r in [1, 2, 4, 8, 16] {
                    var t = F3.zero, n: Float = 0
                    for b in max(0, v - r)...(v + r) { for a in max(0, u - r)...min(across - 1, u + r) { if let q = tints[b * across + a] { let w = 1 / Float(1 + (a - u) * (a - u) + (b - v) * (b - v)); t += q.0 * w; n += q.1 * w } } }
                    if n > 0 { t /= n; look = SIMD4(UInt8(t.x), UInt8(t.y), UInt8(t.z), Self.rebuiltMark); break }
                }
            }
            out.positions.append(O + X * (Float(x) * step.0 - left) + Y * (Float(y) * step.1 - low) + Z * at + back); out.normals.append(face); out.colours.append(look)
            index[key] = i
            return i
        }
        let isDirect = dotted(crossed(X, Y), face) > 0
        for k in laid.indices where laid[k] {
            let x = k % wide, y = k / wide, a = corner(x, y), b = corner(x + 1, y), c = corner(x + 1, y + 1), d = corner(x, y + 1)
            out.triangles += isDirect ? [a, b, c, a, c, d] : [a, c, b, a, d, c]
        }
        return Pane(surface: s, skin: out, isOpening: isOpening)
    }
}

extension RoomScan.Surface {
    fileprivate var isFloor: Bool { if case .floor = kind { true } else { false } }
    /// Le point est sur cette surface, agrandie de `edge`, à moins de `deep`.
    fileprivate func holds(_ p: V3, _ edge: Double, _ deep: Double) -> Bool {
        let e = p - pose.center
        return abs(dot(e, pose.x)) < width / 2 + edge && abs(dot(e, pose.y)) < height / 2 + edge && abs(dot(e, pose.z)) < deep
    }
}

// MARK: Scans déjà gardés

extension SurveyArchive {
    /// Façon de finir un scan : à augmenter quand elle s'améliore, pour que les anciens en profitent à leur ouverture.
    static let craft: UInt8 = 2
    private func crafted(_ id: UUID, _ s: Capture.Shape) -> URL { home(id, s).appending(path: "facon") }
    private func craft(_ id: UUID, _ s: Capture.Shape) -> [UInt8] { (try? Data(contentsOf: crafted(id, s))).map(Array.init) ?? [] }
    /// Vrai si ce scan peut encore s'améliorer seul : il a toutes ses photos, et vient d'une version plus ancienne.
    public func awaitsCraft(_ c: Capture) -> Bool {
        let now = craft(c.id, c.shape), n = viewpoints(c.id, c.shape).count
        // Arrêté deux fois par l'iPhone : la troisième ne serait pas plus légère.
        if now.count == 2, now[0] >= Self.craft, now[1] >= 2 { return false }
        return n >= Painter.few && (0..<n).allSatisfy { FileManager.default.fileExists(atPath: photo(c.id, $0).path) }
    }
    /// `isDone` : plus rien à faire. Sinon, un essai commence.
    public func note(craft c: Capture, isDone: Bool) throws {
        let now = craft(c.id, c.shape), tries = now.count == 2 && now[0] == Self.craft ? now[1] : 0
        try write(Data([Self.craft, isDone ? 2 : tries + 1]), to: crafted(c.id, c.shape))
    }
    /// Un essai interrompu exprès ne compte pas.
    public func forgetCraft(_ c: Capture) { try? FileManager.default.removeItem(at: crafted(c.id, c.shape)) }
    /// Complète la surface d'un scan gardé, avec son volume et les murs reconnus. Rend la fiche à jour, à garder ensuite, ou rien si rien ne change. Sans effet la seconde fois.
    /// Une copie retouchée, réunie ou redressée garde sa surface : elle n'est plus celle du volume.
    public func complete(_ c: Capture) throws -> Capture? {
        let rooms = loadKeptRooms(c.id)
        guard c.shape == .scanned, !isRetouched(c.id), canExtend(c.id), !rooms.isEmpty else { return nil }
        let turn = c.turn ?? 0, old = try loadSkin(c.id), volume = try? Volume(contentsOf: skin(c.id).deletingLastPathComponent().appending(path: "volume.cwvol"))
        let new = old.turned(-turn).completed(voxel: Float(c.voxel), volume: volume, scans: rooms, eyes: viewpoints(c.id).map { $0.turned(-turn).camera }).turned(turn)
        guard new.triangles.count > old.triangles.count else { return nil }
        // Ce qui était là n'a pas bougé, pas même d'un arrondi.
        var out = new
        out.positions.replaceSubrange(old.positions.indices, with: old.positions); out.normals.replaceSubrange(old.normals.indices, with: old.normals)
        try write(out.data(.ply), to: skin(c.id))
        var card = c
        card.describe(out)
        return card
    }
}
