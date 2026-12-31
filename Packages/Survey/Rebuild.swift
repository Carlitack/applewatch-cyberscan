import Foundation

private struct Cell: Hashable { var x: Int32, y: Int32, z: Int32 }

// MARK: Murs dédoublés

extension Skin {
    /// Retire les murs en double : quand l'iPhone se décale en marchant, le même mur est relevé deux fois, à quelques centimètres.
    ///
    /// On ne voit pas à travers un mur : de deux couches parallèles à moins de 12 cm, tournées du même côté, la bien moins vue est en trop.
    public func single(voxel: Float) -> Skin {
        let side = max(0.02, voxel * 2), first = max(0.03, voxel * 3)
        guard first < 0.1, positions.count == normals.count, positions.count == colours.count, !triangles.isEmpty else { return self }
        func cell(_ p: F3) -> Cell { Cell(x: Int32((p.x / side).rounded(.down)), y: Int32((p.y / side).rounded(.down)), z: Int32((p.z / side).rounded(.down))) }
        var place: [Cell: Int32] = [:], look: [F3] = [], seen: [Float] = [], number: [Float] = []
        place.reserveCapacity(positions.count / 3)
        for i in positions.indices {
            let k = cell(positions[i]), q = Float(colours[i].w)
            if let j = place[k].map(Int.init) { look[j] += normals[i]; seen[j] += q; number[j] += 1 }
            else { place[k] = Int32(look.count); look.append(normals[i]); seen.append(q); number.append(1) }
        }
        var share = [Float](repeating: 0, count: positions.count), isAny = false
        for i in positions.indices where abs(normals[i].y) < 0.5 {
            let n = normals[i], least = Float(colours[i].w) * 1.5 + 15
            guard least < 255 else { continue }
            var d = first
            search: while d <= 0.12 {
                for s in [d, -d] {
                    guard let j = place[cell(positions[i] + n * s)].map(Int.init) else { continue }
                    if seen[j] > least * number[j], dotted(look[j], n) > 0.8 * number[j] { share[i] = 1; isAny = true; break search }
                }
                d += 0.015
            }
        }
        guard isAny else { return self }
        // L'avis des voisins compte : un point isolé ne perce pas un mur, et une couche en trop part en entier.
        for _ in 0..<5 {
            var sum = share, count = [Float](repeating: 1, count: share.count)
            for i in stride(from: 0, to: triangles.count, by: 3) {
                let a = Int(triangles[i]), b = Int(triangles[i + 1]), c = Int(triangles[i + 2]), t = share[a] + share[b] + share[c]
                for k in [a, b, c] { sum[k] += t; count[k] += 3 }
            }
            for i in share.indices { share[i] = sum[i] / count[i] }
        }
        return kept { share[$0] <= 0.5 }
    }
}

// MARK: Parties reconstituées

extension Skin {
    /// Qualité réservée à ce que l'app a reconstitué : jamais donnée à un endroit vraiment vu.
    public static let rebuiltMark: UInt8 = 1

    /// Surface reconstituée, en mètres carrés.
    public var rebuiltArea: Double {
        stride(from: 0, to: triangles.count, by: 3).reduce(0.0) { sum, i in
            let a = Int(triangles[i]), b = Int(triangles[i + 1]), c = Int(triangles[i + 2])
            guard colours[a].w == Self.rebuiltMark, colours[b].w == Self.rebuiltMark, colours[c].w == Self.rebuiltMark else { return sum }
            return sum + Double(length(crossed(positions[b] - positions[a], positions[c] - positions[a]))) / 2
        }
    }

    /// Complète les murs, le sol et le plafond là où leur suite ne fait pas de doute : derrière un lit, sous un canapé, entre deux passages.
    ///
    /// Un trou n'est rempli que s'il est entouré de la même surface plane sur au moins trois côtés, sans rien derrière.
    /// `footage` : si un rayon du LiDAR est passé au travers, ou s'est perdu comme dans une vitre, c'est une ouverture et elle reste ouverte.
    /// Sans ces images, seuls les petits trous sont remplis. `scan` : portes et fenêtres reconnues, toujours laissées telles quelles.
    /// Ce qui a été vu n'est pas déplacé ; ce qui est ajouté porte `rebuiltMark`.
    public func rebuilt(voxel: Float, scan: RoomScan? = nil, footage: Footage? = nil, nudges: [Nudge] = []) -> Skin {
        guard positions.count > 500, positions.count == normals.count, positions.count == colours.count else { return self }
        let angle = wallAngle, c = Float(cos(Double(angle))), s = Float(sin(Double(angle)))
        // Repère aligné sur les murs, et retour.
        func straight(_ p: F3) -> F3 { F3(p.x * c + p.z * s, p.y, p.z * c - p.x * s) }
        func back(_ p: F3) -> F3 { F3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) }
        let p = positions.map(straight), n = normals.map(straight)
        var low = p[0], high = p[0]
        for q in p { low = pointwiseMin(low, q); high = pointwiseMax(high, q) }
        low -= F3(repeating: 0.1); high += F3(repeating: 0.1)
        let extent = high - low
        guard extent.max() < 60 else { return self }

        /// Grands plans tournés vers `sign` le long de `axis`, du plus grand au plus petit : place et surface.
        func planes(_ axis: Int, _ sign: Float, _ least: Float) -> [(at: Float, area: Float)] {
            var bins = [Float](repeating: 0, count: Int(extent[axis] / 0.02) + 6), out: [(at: Float, area: Float)] = []
            for i in p.indices where n[i][axis] * sign > 0.9 { bins[Int((p[i][axis] - low[axis]) / 0.02) + 2] += voxel * voxel }
            var wide = bins.indices.map { (i: Int) -> Float in bins[max(0, i - 2)...min(bins.count - 1, i + 2)].reduce(0, +) }
            while let i = wide.indices.max(by: { wide[$0] < wide[$1] }), wide[i] > least {
                out.append((at: low[axis] + (Float(i) - 1.5) * 0.02, area: wide[i]))
                for k in max(0, i - 7)...min(wide.count - 1, i + 7) { wide[k] = 0 }
            }
            return out
        }
        let floors = planes(1, 1, 2), ceilings = planes(1, -1, 2)
        guard let ground = floors.filter({ $0.area > floors[0].area * 0.4 }).map(\.at).min() else { return self }
        let top = ceilings.filter { $0.area > ceilings[0].area * 0.4 }.map(\.at).max() ?? high.y
        var sheets: [Sheet] = []
        let g = max(0.04, voxel * 2.5), full = max(2, Int((g / voxel) * (g / voxel) / 4))
        for (axis, sign) in [(1, Float(1)), (1, -1), (0, 1), (0, -1), (2, 1), (2, -1)] {
            for plane in planes(axis, sign, axis == 1 ? 2 : 1.5) {
                if axis == 1, abs(plane.at - (sign > 0 ? ground : top)) > 0.05 { continue }
                var sheet = Sheet(axis: axis, sign: sign, at: plane.at, low: low, extent: extent, side: g)
                sheet.gather(p, n, colours, full: full)
                sheet.search(ground: ground, top: top)
                if !sheet.holes.isEmpty { sheets.append(sheet) }
            }
        }
        guard !sheets.isEmpty else { return self }

        // Les portes et fenêtres reconnues ne sont jamais bouchées.
        let openings = (scan?.surfaces ?? []).filter { if case .opening = $0.kind { true } else { false } }
        for i in sheets.indices where sheets[i].axis != 1 && !openings.isEmpty {
            sheets[i].drop { q in
                let w = V3(back(q))
                return openings.contains { (o: RoomScan.Surface) -> Bool in
                    let e = w - o.pose.center, x = abs(dot(e, o.pose.x)), y = abs(dot(e, o.pose.y)), z = abs(dot(e, o.pose.z))
                    return x < o.width / 2 + 0.06 && y < o.height / 2 + 0.06 && z < 0.3
                }
            }
        }
        if let footage, footage.count > 0 {
            for k in stride(from: 0, to: footage.count, by: max(1, footage.count / 400)) {
                var f = footage.frame(k)
                if k < nudges.count { f.camera.pose = nudges[k].applied(to: f.camera.pose) }
                for i in sheets.indices { sheets[i].look(f, back) }
            }
        }
        var out = self
        for i in out.colours.indices where out.colours[i].w <= Self.rebuiltMark { out.colours[i].w = Self.rebuiltMark + 1 }
        for s in sheets { s.fill(&out, most: footage == nil ? 0.25 : 4, back) }
        return out
    }
}

/// Un grand plan découpé en petits carreaux : ce qui est vu, et les trous à remplir.
private struct Sheet {
    let axis: Int, sign: Float, at: Float, low: F3, side: Float
    /// Axes des colonnes et des lignes. Pour un mur, les lignes montent.
    let u: Int, v: Int, wide: Int, tall: Int
    var isSeen: [Bool], isBehind: [Bool]
    /// Écart au plan et couleur.
    var value: [SIMD4<Float>]
    /// Carreaux à remplir, trou par trou.
    var holes: [[Int]] = []
    /// Rayons passés au travers, perdus, et arrêtés avant.
    var through: [UInt16], lost: [UInt16], stopped: [UInt16]

    init(axis: Int, sign: Float, at: Float, low: F3, extent: F3, side: Float) {
        self.axis = axis; self.sign = sign; self.at = at; self.low = low; self.side = side
        u = axis == 0 ? 2 : 0; v = axis == 1 ? 2 : 1
        wide = Int(extent[u] / side) + 1; tall = Int(extent[v] / side) + 1
        let n = wide * tall
        isSeen = [Bool](repeating: false, count: n); isBehind = isSeen; value = [SIMD4<Float>](repeating: .zero, count: n)
        through = [UInt16](repeating: 0, count: n); lost = through; stopped = through
    }
    func centre(_ i: Int, _ h: Float = 0) -> F3 {
        var q = F3.zero
        q[axis] = at + h; q[u] = low[u] + (Float(i % wide) + 0.5) * side; q[v] = low[v] + (Float(i / wide) + 0.5) * side
        return q
    }

    mutating func gather(_ p: [F3], _ n: [F3], _ colours: [SIMD4<UInt8>], full: Int) {
        var count = [Int](repeating: 0, count: wide * tall), rear = count
        for i in p.indices {
            let face = n[i][axis] * sign
            guard face > 0.6 else { continue }
            let h = p[i][axis] - at, k = Int((p[i][v] - low[v]) / side) * wide + Int((p[i][u] - low[u]) / side)
            if abs(h) < 0.06 { if face > 0.8 { count[k] += 1; let c = colours[i]; value[k] += SIMD4(h, Float(c.x), Float(c.y), Float(c.z)) } }
            else if h * sign < 0, abs(h) < 0.6 { rear[k] += 1 }
        }
        for k in count.indices { isSeen[k] = count[k] >= full; isBehind[k] = rear[k] >= full; if count[k] > 0 { value[k] /= Float(count[k]) } }
    }

    /// Voisins par un côté, sans sortir de la feuille.
    private func beside(_ i: Int) -> [Int] {
        let x = i % wide, y = i / wide
        var out: [Int] = []
        if x > 0 { out.append(i - 1) }; if x < wide - 1 { out.append(i + 1) }
        if y > 0 { out.append(i - wide) }; if y < tall - 1 { out.append(i + wide) }
        return out
    }
    /// Agrandit une zone d'un carreau, ou la réduit.
    private func grown(_ m: [Bool], _ grows: Bool) -> [Bool] {
        var out = m
        for i in m.indices where m[i] != grows {
            // Au bord de la feuille, il n'y a rien autour : la zone y recule aussi.
            let near = beside(i)
            if near.contains(where: { m[$0] == grows }) || (!grows && near.count < 4) { out[i] = grows }
        }
        return out
    }
    /// Un mur n'existe qu'entre le sol et le plafond.
    private func isInside(_ row: Int, _ ground: Float, _ top: Float) -> Bool {
        let h = low.y + (Float(row) + 0.5) * side
        return axis == 1 || (h > ground && h < top)
    }

    mutating func search(ground: Float, top: Float) {
        let reach = Int(1.8 / side)
        // Un meuble n'est pas un mur : seules comptent les colonnes vues jusqu'en haut.
        var isWall = [Bool](repeating: true, count: wide)
        if axis != 1 {
            var high = [Bool](repeating: false, count: wide)
            for i in isSeen.indices where isSeen[i] { let h = low.y + (Float(i / wide) + 0.5) * side; if h < top, top - h < 0.6 { high[i % wide] = true } }
            let near = Int((0.16 / side).rounded(.up))
            isWall = (0..<wide).map { (x: Int) -> Bool in high[max(0, x - near)...min(wide - 1, x + near)].contains(true) }
            guard Float(isWall.filter { $0 }.count) * side >= 0.8 else { return }
        }
        // De chaque côté, à quelle distance se trouve la même surface.
        var sides = [UInt8](repeating: 0, count: isSeen.count), hasAbove = [Bool](repeating: axis == 1, count: isSeen.count)
        func sweep(_ line: [Int], isDown: Bool) {
            var since = Int.max
            for i in line {
                if isSeen[i] { since = 0 } else if since < Int.max { since += 1 }
                var isHeld = since <= reach
                if axis != 1, line.count > 1, abs(line[1] - line[0]) == wide, isInside(i / wide, ground, top) {
                    let h = low.y + (Float(i / wide) + 0.5) * side
                    if isDown ? top - h < 0.6 : h - ground < 1.3 { isHeld = true }
                }
                if isHeld { sides[i] += 1; if isDown { hasAbove[i] = true } }
            }
        }
        for y in 0..<tall { let l = (0..<wide).map { y * wide + $0 }; sweep(l, isDown: false); sweep(l.reversed(), isDown: false) }
        for x in 0..<wide { let l = (0..<tall).map { $0 * wide + x }; sweep(l, isDown: false); sweep(l.reversed(), isDown: true) }
        var fill = isSeen
        for i in fill.indices where !isSeen[i] { fill[i] = sides[i] >= 3 && hasAbove[i] && isWall[i % wide] && isInside(i / wide, ground, top) }
        fill = grown(grown(grown(grown(fill, true), true), false), false)
        for i in fill.indices where isSeen[i] || !isInside(i / wide, ground, top) || !isWall[i % wide] { fill[i] = false }
        holes = pieces(fill)
    }
    /// Morceaux d'un seul tenant.
    private func pieces(_ fill: [Bool]) -> [[Int]] {
        var left = fill, out: [[Int]] = []
        for i in left.indices where left[i] {
            var part = [i], k = 0
            left[i] = false
            while k < part.count { for j in beside(part[k]) where left[j] { left[j] = false; part.append(j) }; k += 1 }
            out.append(part)
        }
        return out
    }
    /// Retire des trous les carreaux désignés, dans le repère des murs.
    mutating func drop(_ isOut: (F3) -> Bool) {
        var fill = [Bool](repeating: false, count: isSeen.count)
        for i in holes.joined() where !isOut(centre(i)) { fill[i] = true }
        holes = pieces(fill)
    }

    /// Ce qu'une image de profondeur dit de chaque carreau.
    mutating func look(_ f: DepthFrame, _ back: (F3) -> F3) {
        let k = f.camera, X = F3(k.pose.x), Y = F3(k.pose.y), Z = F3(k.pose.z), O = F3(k.pose.center)
        let fx = Float(k.fx), fy = Float(k.fy), cx = Float(k.cx), cy = Float(k.cy)
        for part in holes { for i in part {
            let e = back(centre(i)) - O, z = -dotted(e, Z)
            guard z > 0.2, z < 5 else { continue }
            let x = dotted(e, X) / z * fx + cx, y = -dotted(e, Y) / z * fy + cy
            guard x >= 1, y >= 1, x < Float(f.width - 2), y < Float(f.height - 2) else { continue }
            let j = Int(y + 0.5) * f.width + Int(x + 0.5), d = f.depth[j]
            if d < 0.05 || f.confidence[j] == 0 { lost[i] &+= 1 }
            else if d > z * 1.02 + 0.12 { through[i] &+= 1 }
            else { stopped[i] &+= 1 }
        } }
    }

    /// Des rayons sont passés au travers : un sur dix, et au moins deux si l'endroit a été souvent regardé.
    private func isOpen(_ i: Int) -> Bool { through[i] >= (stopped[i] > 1 ? 2 : 1) && Int(through[i]) * 9 >= Int(stopped[i]) }
    /// Une ouverture, une vitre ou un miroir où les rayons se perdent plus souvent qu'ils ne reviennent, ou une vraie surface juste derrière.
    private func isDoubtful(_ i: Int) -> Bool { isOpen(i) || lost[i] > stopped[i] || isBehind[i] }

    func fill(_ out: inout Skin, most: Float, _ back: (F3) -> F3) {
        // Chaque endroit douteux est découpé d'abord, avec son bord : une vitre ne se noie pas dans un grand trou voisin.
        var sure = [Bool](repeating: false, count: isSeen.count)
        for whole in holes {
            let doubts = Set(whole.filter(isDoubtful))
            guard Double(doubts.count) <= 0.25 * Double(whole.count) else { continue }
            for i in whole where !doubts.contains(i) { sure[i] = !beside(i).contains { j in doubts.contains(j) && beside(j).filter(doubts.contains).count >= 2 } }
        }
        for part in pieces(sure) {
            guard part.count >= 2, Float(part.count) * side * side <= most else { continue }
            let mine = Set(part), ring = Set(part.flatMap(beside)).subtracting(mine), edge = ring.filter { isSeen[$0] }
            guard edge.count >= 4, axis != 1 || Double(edge.count) >= 0.45 * Double(ring.count) else { continue }
            let heights = edge.map { value[$0].x }.sorted()
            guard heights[heights.count * 9 / 10] - heights[heights.count / 10] <= 0.06 else { continue }
            pave(part, edge, &out, back)
        }
    }

    /// Tend la surface et ses couleurs d'un bord à l'autre du trou.
    private func pave(_ part: [Int], _ edge: Set<Int>, _ out: inout Skin, _ back: (F3) -> F3) {
        var now: [Int: SIMD4<Float>] = [:]
        // L'ordre d'un ensemble change à chaque lancement : trié, le même scan donne toujours la même surface.
        var sum = SIMD4<Float>.zero
        for i in edge.sorted() { sum += value[i] }
        let start = sum / Float(edge.count), cells = part.sorted(), inner = Set(part)
        var tight = cells.map { _ in start }
        let place = Dictionary(uniqueKeysWithValues: cells.enumerated().map { ($1, $0) })
        // Voisins du trou, et somme de ceux qui ont été vus.
        let links = cells.map { i in beside(i).compactMap { place[$0] } }, rims = cells.map { i in beside(i).filter { isSeen[$0] } }
        let held = rims.map { (r: [Int]) -> SIMD4<Float> in var t = SIMD4<Float>.zero; for i in r { t += value[i] }; return t }
        for _ in 0..<300 {
            for i in cells.indices {
                let n = links[i].count + rims[i].count
                guard n > 0 else { continue }
                var t = held[i]
                for j in links[i] { t += tight[j] }
                tight[i] = t / Float(n)
            }
        }
        for (k, i) in cells.enumerated() { now[i] = tight[k] }
        // Un carreau de plus sur ce qui a été vu : aucune fente au raccord.
        for i in cells { for y in -1...1 { for x in -1...1 {
            let a = i % wide + x, b = i / wide + y, j = b * wide + a
            guard a >= 0, a < wide, b >= 0, b < tall, !inner.contains(j), isSeen[j], now[j] == nil else { continue }
            now[j] = value[j]
        } } }
        var index: [Int: UInt32] = [:]
        var look = F3.zero
        look[axis] = sign
        let normal = back(look)
        func corner(_ i: Int) -> UInt32 {
            if let k = index[i] { return k }
            let q = now[i]!, k = UInt32(out.positions.count)
            func byte(_ x: Float) -> UInt8 { UInt8(max(0, min(255, x.rounded()))) }
            // Juste derrière la surface vue, qui reste devant.
            out.positions.append(back(centre(i, q.x - sign * 0.002))); out.normals.append(normal)
            out.colours.append(SIMD4(byte(q.y), byte(q.z), byte(q.w), Skin.rebuiltMark))
            index[i] = k
            return k
        }
        for i in now.keys.sorted() where i % wide < wide - 1 && i / wide < tall - 1 {
            let q = [i, i + 1, i + 1 + wide, i + wide]
            guard q.allSatisfy({ now[$0] != nil }), q.contains(where: inner.contains) else { continue }
            let k = q.map(corner), a = out.positions[Int(k[0])]
            let isFront = dotted(crossed(out.positions[Int(k[1])] - a, out.positions[Int(k[2])] - a), normal) > 0
            out.triangles += isFront ? [k[0], k[1], k[2], k[0], k[2], k[3]] : [k[0], k[2], k[1], k[0], k[3], k[2]]
        }
    }
}
