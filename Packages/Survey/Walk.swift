import Foundation

/// Où l'on peut marcher dans un scan ou un plan : sols, obstacles et plafonds, rangés par petits cubes de 10 cm.
public struct Ground: Sendable {
    static let cell: Float = 0.1
    let origin: F3, size: SIMD3<Int>
    /// Un cube : 1, on y pose le pied ; 2, on s'y cogne ; 4, un plafond.
    private(set) var cubes: [UInt8]
    /// Altitude exacte du sol dans les cubes où l'on pose le pied.
    private(set) var feet: [Int32: Float] = [:]
    /// Étage principal : le niveau où il y a le plus de sol.
    private(set) var level: Float = 0

    /// Vide s'il y a moins d'un mètre carré de sol.
    public init?(_ s: Skin) {
        guard !s.isEmpty else { return nil }
        let b = s.bounds, span = (b.max - b.min) / Self.cell
        origin = b.min - F3(repeating: Self.cell)
        size = SIMD3(Int(span.x) + 4, Int(span.y) + 4, Int(span.z) + 4)
        guard size.x < 2000, size.y < 400, size.z < 2000 else { return nil }
        cubes = [UInt8](repeating: 0, count: size.x * size.y * size.z)
        var up: [Int32: (sum: Float, n: Float)] = [:], side: [Int32: Float] = [:]
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let a = s.positions[Int(s.triangles[i])], u = s.positions[Int(s.triangles[i + 1])] - a, v = s.positions[Int(s.triangles[i + 2])] - a, n = crossed(u, v), l = length(n)
            guard l > 1e-9 else { continue }
            // Un grand triangle compte pour tous les cubes qu'il traverse.
            let parts = max(1, Int((max(length(u), length(v), length(u - v)) / 0.05).rounded(.up))), area = l / 2 / Float(parts * parts), tilt = n.y / l
            for j in 0..<parts { for k in 0..<(parts - j) {
                for turned in 0..<(j + k < parts - 1 ? 2 : 1) {
                    let shift: Float = turned == 0 ? 1.0 / 3 : 2.0 / 3, p = a + u * ((Float(j) + shift) / Float(parts)) + v * ((Float(k) + shift) / Float(parts))
                    guard let c = index(p) else { continue }
                    if tilt > 0.7 { let o = up[Int32(c)] ?? (0, 0); up[Int32(c)] = (o.sum + p.y * area, o.n + area) }
                    else if tilt < -0.7 { cubes[c] |= 4 }
                    else { side[Int32(c), default: 0] += area }
                }
            } }
        }
        for (c, a) in side where a > 0.002 { cubes[Int(c)] |= 2 }
        var levels: [Int: Float] = [:]
        for (c, v) in up where v.n > 0.002 {
            cubes[Int(c)] |= 1; feet[c] = v.sum / v.n
            levels[Int((v.sum / v.n / 0.1).rounded(.down)), default: 0] += v.n
        }
        // Le niveau le plus étendu, à 10 cm près ; à surface voisine, le plus bas.
        guard let most = levels.keys.map({ k in (k, (levels[k] ?? 0) + (levels[k + 1] ?? 0)) }).max(by: { ($0.1, -$0.0) < ($1.1, -$1.0) }), most.1 >= 1 else { return nil }
        let near = feet.values.filter { $0 >= Float(most.0) * 0.1 - 0.01 && $0 <= Float(most.0 + 2) * 0.1 + 0.01 }.sorted()
        guard !near.isEmpty else { return nil }
        level = near[near.count / 2]
    }

    private func index(_ p: F3) -> Int? {
        let g = (p - origin) / Self.cell, x = Int(g.x.rounded(.down)), y = Int(g.y.rounded(.down)), z = Int(g.z.rounded(.down))
        return x >= 0 && y >= 0 && z >= 0 && x < size.x && y < size.y && z < size.z ? (z * size.y + y) * size.x + x : nil
    }
    /// Sol sous un pied posé à `height` : une marche de 30 cm au plus vers le haut, 50 cm vers le bas. Vide : rien n'a été vu là.
    func floor(_ x: Float, _ z: Float, near height: Float) -> Float? {
        var y = height + 0.3
        while y > height - 0.5 {
            if let c = index(F3(x, y, z)), cubes[c] & 1 != 0 { return feet[Int32(c)] }
            y -= Self.cell
        }
        return nil
    }
    /// Un meuble ou un mur, entre 50 cm et 1,50 m au-dessus des pieds.
    func isBlocked(_ x: Float, _ z: Float, feet height: Float) -> Bool {
        var y = height + 0.5
        while y < height + 1.5 {
            if let c = index(F3(x, y, z)), cubes[c] & 3 != 0 { return true }
            y += Self.cell
        }
        return false
    }
    func ceiling(_ x: Float, _ z: Float, feet height: Float) -> Float? {
        var y = height + 1
        while y < height + 2 {
            if let c = index(F3(x, y, z)), cubes[c] & 4 != 0 { return y }
            y += Self.cell
        }
        return nil
    }
}

/// Visite à hauteur d'yeux : on glisse pour regarder autour de soi, on touche le sol pour y aller.
public struct Walk: Sendable, Equatable {
    /// Yeux au-dessus du sol, en mètres.
    public static let height: Float = 1.6
    /// Sous les pieds.
    public private(set) var feet: F3
    /// Tour vers la gauche depuis −z, et levée du regard, en radians.
    public private(set) var yaw: Float = 0, pitch: Float = 0
    public private(set) var eye: F3

    /// Au milieu du plus grand espace libre de l'étage principal, ou au plus près d'un endroit choisi ; tourné vers le point le plus éloigné.
    public init(on g: Ground, near place: F3? = nil) {
        let columns = g.size.x, rows = g.size.z, level = place?.y ?? g.level
        func at(_ c: Int, _ r: Int) -> (x: Float, z: Float) { (g.origin.x + (Float(c) + 0.5) * Ground.cell, g.origin.z + (Float(r) + 0.5) * Ground.cell) }
        // Distance au premier obstacle ou au bord du sol, en carreaux : deux passages suffisent.
        var far = (0..<(columns * rows)).map { k -> Int in
            let p = at(k % columns, k / columns)
            return g.floor(p.x, p.z, near: level) != nil && !g.isBlocked(p.x, p.z, feet: level) ? 1000 : 0
        }
        for r in 0..<rows { for c in 0..<columns where far[r * columns + c] > 0 {
            far[r * columns + c] = min(far[r * columns + c], (c > 0 ? far[r * columns + c - 1] : 0) + 1, (r > 0 ? far[(r - 1) * columns + c] : 0) + 1)
        } }
        for r in (0..<rows).reversed() { for c in (0..<columns).reversed() where far[r * columns + c] > 0 {
            far[r * columns + c] = min(far[r * columns + c], (c < columns - 1 ? far[r * columns + c + 1] : 0) + 1, (r < rows - 1 ? far[(r + 1) * columns + c] : 0) + 1)
        } }
        var best = far.indices.max { far[$0] < far[$1] } ?? 0
        if let place {
            func gap(_ k: Int) -> Float { let p = at(k % columns, k / columns), x = p.x - place.x, z = p.z - place.z; return x * x + z * z }
            // Assez de place pour se tenir : 30 cm autour.
            best = far.indices.filter { far[$0] >= min(3, far[best]) }.min { gap($0) < gap($1) } ?? best
        }
        let p = at(best % columns, best / columns)
        self.init(feet: F3(p.x, g.floor(p.x, p.z, near: level) ?? level, p.z), on: g)
        let ways = (0..<16).map { Float($0) * .pi / 8 }
        yaw = ways.max { reach($0, g) < reach($1, g) } ?? 0
    }
    init(feet p: F3, on g: Ground) { feet = p; eye = p; stand(on: g) }
    /// Longueur libre dans une direction.
    private func reach(_ angle: Float, _ g: Ground) -> Float {
        var d: Float = 0
        while d < 12, !g.isBlocked(feet.x - sin(angle) * d, feet.z - cos(angle) * d, feet: feet.y) { d += 0.1 }
        // Un trou dans le scan ne fait pas un beau point de vue.
        return d >= 12 ? 0 : d
    }
    private mutating func stand(on g: Ground) {
        let top = g.ceiling(feet.x, feet.z, feet: feet.y).map { $0 - 0.15 } ?? .infinity
        eye = F3(feet.x, max(feet.y + 0.8, min(feet.y + Self.height, top)), feet.z)
    }

    /// Direction du regard.
    public var gaze: F3 { F3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)) }
    public mutating func look(left: Float, up: Float) {
        yaw = (yaw + left).remainder(dividingBy: 2 * .pi)
        pitch = max(-1.4, min(1.4, pitch + up))
    }
    /// Va tout droit vers un point touché, en montant les marches, et s'arrête à 30 cm des murs et des meubles. Rend la distance parcourue.
    @discardableResult public mutating func go(to p: F3, on g: Ground) -> Float {
        let way = F3(p.x - feet.x, 0, p.z - feet.z), distance = length(way)
        guard distance > 0.05 else { return 0 }
        let d = way / distance, side = F3(-d.z, 0, d.x) * 0.15
        // Un trou dans le sol relevé se traverse si le sol reprend derrière ; sinon on sortirait par un mur pas vu.
        var done: Float = 0, known = (feet: feet, done: Float(0))
        while done < distance, done - known.done < 1.5 {
            let step = min(0.05, distance - done), next = feet + d * step
            if [F3.zero, side, -side].contains(where: { let q = next + d * 0.3 + $0; return g.isBlocked(q.x, q.z, feet: feet.y) }) { break }
            feet = next
            done += step
            if let y = g.floor(next.x, next.z, near: feet.y) { feet.y = y; known = (feet, done) }
        }
        if done - known.done > 0.15 { (feet, done) = known }
        stand(on: g)
        return done
    }
    /// Va à un endroit que l'on voit : tout droit si rien ne gêne, sinon en contournant les meubles. Une table n'est pas un endroit où aller.
    @discardableResult public mutating func visit(_ p: F3, on g: Ground) -> Float {
        let start = self, done = go(to: p, on: g)
        func gap(_ a: F3) -> Float { let x = a.x - p.x, z = a.z - p.z; return (x * x + z * z).squareRoot() }
        let near = gap(feet)
        guard near > 0.35 else { return done }
        // De proche en proche sur le sol, par pas de 10 cm.
        var seen: Set<SIMD2<Int32>> = [.zero], queue = [(SIMD2<Int32>.zero, start.feet.y)], next = 0, best = (gap: near - 0.3, feet: feet)
        while next < queue.count, queue.count < 60_000 {
            let (k, y) = queue[next]
            next += 1
            for step in [SIMD2<Int32>(1, 0), SIMD2(-1, 0), SIMD2(0, 1), SIMD2(0, -1)] {
                let n = k &+ step, x = start.feet.x + Float(n.x) * Ground.cell, z = start.feet.z + Float(n.y) * Ground.cell
                guard !seen.contains(n) else { continue }
                seen.insert(n)
                guard let h = g.floor(x, z, near: y), ![F3(0.2, 0, 0), F3(-0.2, 0, 0), F3(0, 0, 0.2), F3(0, 0, -0.2)].contains(where: { g.isBlocked(x + $0.x, z + $0.z, feet: h) }) else { continue }
                queue.append((n, h))
                let at = F3(x, h, z), d = gap(at) + abs(h - p.y)
                if d < best.gap { best = (d, at) }
            }
        }
        guard best.feet != feet else { return done }
        feet = best.feet
        stand(on: g)
        return length(feet - start.feet)
    }
}

extension FloorPlan {
    /// Centre d'une pièce, au sol.
    public func middle(of room: Room) -> F3 { let c = Polygon.centroid(room.outline); return F3(Float(c.x), Float(room.base), Float(c.y)) }
    /// Pièce où l'on se trouve.
    public func room(at p: F3) -> Room? { rooms.first { abs($0.base - Double(p.y)) < 0.6 && Polygon.contains($0.outline, V2(Double(p.x), Double(p.z))) } }
}

extension Skin {
    /// Plan en volume, pour s'y promener : on passe les portes, pas les murs ni les meubles.
    public init(walking plan: FloorPlan) {
        let mesh = Mesh(plan, through: true)
        for (part, t) in mesh.triangles.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where part != .doors {
            for i in stride(from: 0, to: t.count, by: 3) {
                var p = [t[i], t[i + 1], t[i + 2]].map { F3(Float($0.x), Float($0.y), Float($0.z)) }, n = crossed(p[1] - p[0], p[2] - p[0])
                // Un sol se voit du dessus.
                if part == .floors, n.y < 0 { p.swapAt(1, 2); n = -n }
                for face in part == .walls || part == .windows ? [p, [p[0], p[2], p[1]]] : [p] {
                    let m = crossed(face[1] - face[0], face[2] - face[0]), l = max(length(m), 1e-9)
                    for q in face { triangles.append(UInt32(positions.count)); positions.append(q); normals.append(m / l); colours.append(SIMD4(200, 200, 200, 255)) }
                }
            }
        }
        for (k, q) in plan.ceilingTriangles.enumerated() {
            if k % 3 == 0 { triangles += [0, 1, 2].map { UInt32(positions.count + $0) } }
            positions.append(F3(Float(q.x), Float(q.y), Float(q.z))); normals.append(F3(0, -1, 0)); colours.append(SIMD4(230, 230, 230, 255))
        }
    }
}
