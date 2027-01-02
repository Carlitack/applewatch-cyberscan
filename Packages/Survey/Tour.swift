import Foundation

/// Endroit d'où l'on regarde tout autour de soi, et les photos qui s'y assemblent.
public struct Station: Codable, Sendable, Equatable {
    public var center: V3, photos: [Int]
    /// Part de la sphère photographiée, de 0 à 1. Le reste est flou.
    public var share: Double
    /// Première direction à montrer, comme `Walk.yaw`.
    public var yaw: Float
    public init(center: V3, photos: [Int], share: Double, yaw: Float) { self.center = center; self.photos = photos; self.share = share; self.yaw = yaw }
}

/// Visite en photos à 360° : de vraies photos, assemblées autour de quelques endroits. Rien n'y est inventé.
public struct Tour: Codable, Sendable, Equatable {
    static let current = 2
    public var version = Tour.current
    /// Hauteur du sol, et empreinte des photos : si l'une bouge ou s'ajoute, la visite est à refaire.
    public var floor: Double, mark: Double, stations: [Station]
    public init(floor: Double, mark: Double, stations: [Station]) { self.floor = floor; self.mark = mark; self.stations = stations }
    public static func mark(_ v: [Viewpoint]) -> Double {
        v.reduce(Double(v.count)) { s, w in
            let c = w.camera.pose.center, z = w.camera.pose.z
            return s + c.x + 2 * c.y + 3 * c.z + z.x + 2 * z.y + 3 * z.z
        }
    }
    /// Station la plus proche d'une direction horizontale, à moins de 50° et de 8 m.
    public func next(from i: Int, towards d: V3) -> Int? {
        let a = atan2(d.x, d.z), here = stations[i].center
        var best: (index: Int, cost: Double)?
        for (j, s) in stations.enumerated() where j != i {
            let w = s.center - here, far = (w.x * w.x + w.z * w.z).squareRoot(), off = abs((atan2(w.x, w.z) - a).remainder(dividingBy: 2 * .pi))
            guard far < 8, off < 50 * Double.pi / 180 else { continue }
            let cost = far * (1 + 2 * off)
            if cost < best?.cost ?? .infinity { best = (j, cost) }
        }
        return best?.index
    }
}

/// Photo 360° guidée : des points à viser sans bouger de place, du sol au plafond.
public struct Ring: Sendable, Equatable {
    public enum Advice: Sendable, Equatable { case aim, steady, back }
    public static let reach = 0.35
    public let center: V3
    /// Directions à viser, unitaires.
    public let targets: [V3]
    public private(set) var done: Set<Int> = []
    public private(set) var advice = Advice.aim
    private var last: (time: Double, pose: Pose)?
    public static func == (a: Ring, b: Ring) -> Bool { a.center == b.center && a.done == b.done && a.advice == b.advice }

    /// Le premier point est droit devant.
    public init(at p: Pose) {
        center = p.center
        let start = atan2(-p.z.x, -p.z.z)
        func turn(_ n: Int, _ tilt: Double) -> [V3] {
            (0..<n).map { i in
                let a = start + Double(i) * 2 * .pi / Double(n), t = tilt * .pi / 180
                return V3(sin(a) * cos(t), sin(t), cos(a) * cos(t))
            }
        }
        targets = turn(10, 0) + turn(8, 50) + [V3(0, 1, 0)] + turn(8, -50)
    }
    public var isComplete: Bool { done.count == targets.count }
    /// Point à viser : le plus proche, en finissant d'abord le tour commencé.
    public func next(from p: Pose) -> Int? {
        let look = -p.z
        func cost(_ i: Int) -> Double { acos(max(-1, min(1, dot(look, targets[i])))) + (i < 10 ? 0 : i < 19 ? 1.5 : 3) }
        return targets.indices.filter { !done.contains($0) }.min { cost($0) < cost($1) }
    }
    /// À chaque image. Vrai s'il faut prendre la photo maintenant.
    public mutating func wants(_ p: Pose, at t: Double) -> Bool {
        defer { last = (t, p) }
        guard norm(p.center - center) < Self.reach else { advice = .back; return false }
        advice = .aim
        guard let last, t > last.time, t - last.time < 0.5 else { return false }
        func angle(_ a: V3, _ b: V3) -> Double { acos(max(-1, min(1, dot(a, b)))) }
        let look = -p.z
        guard let i = targets.indices.filter({ !done.contains($0) }).min(by: { angle(look, targets[$0]) < angle(look, targets[$1]) }), angle(look, targets[i]) < 5 * .pi / 180 else { return false }
        let speed = max(angle(p.z, last.pose.z), angle(p.x, last.pose.x)) / (t - last.time)
        guard speed < 0.14 else { advice = .steady; return false }
        done.insert(i)
        return true
    }
}

/// Assemble les photos d'un scan en une image de toute la sphère, vue d'un endroit choisi.
/// Largeur : un tour complet ; le milieu regarde vers -Z, et la droite vers +X.
public enum Panorama {
    fileprivate static func each(_ n: Int, _ body: @Sendable (Int) -> Void) { DispatchQueue.concurrentPerform(iterations: n, execute: body) }
    /// Tableau rempli par morceaux, en parallèle : chaque morceau n'écrit que ses propres cases.
    fileprivate static func made<T: Sendable>(_ count: Int, _ zero: T, by parts: Int, _ body: @Sendable (UnsafeMutablePointer<T>, Int) -> Void) -> [T] {
        var a = [T](repeating: zero, count: count)
        a.withUnsafeMutableBufferPointer { b in
            guard let p = b.baseAddress else { return }
            nonisolated(unsafe) let out = p
            each(parts) { body(out, $0) }
        }
        return a
    }
    /// Une photo : d'où elle regarde, et où tombe un point sur elle, de 0 à 1.
    fileprivate struct Eye: Sendable {
        let c: F3, x: F3, y: F3, z: F3, fx: Float, fy: Float, cx: Float, cy: Float
        init(_ v: Viewpoint) {
            func f(_ a: V3) -> F3 { F3(Float(a.x), Float(a.y), Float(a.z)) }
            let k = v.camera, w = Double(max(1, v.width)), h = Double(max(1, v.height))
            c = f(k.pose.center); x = f(k.pose.x); y = f(k.pose.y); z = f(k.pose.z)
            fx = Float(k.fx / w); fy = Float(k.fy / h); cx = Float((k.cx + 0.5) / w); cy = Float((k.cy + 0.5) / h)
        }
        @inline(__always) func see(_ p: F3) -> (u: Float, v: Float, deep: Float)? {
            let q = p - c, d = -dotted(q, z)
            guard d > 0.1 else { return nil }
            let u = fx * dotted(q, x) / d + cx, v = cy - fy * dotted(q, y) / d
            return u > 0 && u < 1 && v > 0 && v < 1 ? (u, v, d) : nil
        }
    }
    /// Les photos d'un scan, et la distance de ce que chacune a devant elle.
    public struct Sights: Sendable {
        static let w = 160, h = 120
        let views: [Viewpoint], skin: Skin, spacing: Float
        fileprivate let eyes: [Eye]
        let deep: [Float]
        public init(_ views: [Viewpoint], skin: Skin) {
            self.views = views; self.skin = skin
            let eyes = views.map(Eye.init), at = skin.positions, step = max(1, at.count / 1_200_000), w = Self.w, h = Self.h
            var sum: Float = 0, n: Float = 0
            for i in stride(from: 0, to: skin.triangles.count - 2, by: max(3, skin.triangles.count / 3000 * 3)) {
                let a = at[Int(skin.triangles[i])], b = at[Int(skin.triangles[i + 1])], c = at[Int(skin.triangles[i + 2])]
                sum += max(length(a - b), length(b - c), length(c - a)); n += 1
            }
            let gap: Float = n > 0 ? sum / n : 0.01, wide = gap * Float(step).squareRoot()
            self.eyes = eyes; spacing = gap
            deep = Panorama.made(views.count * w * h, Float.infinity, by: views.count) { out, i in
                let e = eyes[i], own = out + i * w * h
                for k in stride(from: 0, to: at.count, by: step) {
                    guard let s = e.see(at[k]) else { continue }
                    let u = s.u * Float(w), v = s.v * Float(h), r = min(6, wide * e.fx * Float(w) / s.deep / 2)
                    for b in max(0, Int(v - r))...min(h - 1, Int(v + r)) { for a in max(0, Int(u - r))...min(w - 1, Int(u + r)) where s.deep < own[b * w + a] { own[b * w + a] = s.deep } }
                }
            }
        }
        /// Vrai si autre chose passe devant le point.
        @inline(__always) func hides(_ i: Int, _ s: (u: Float, v: Float, deep: Float)) -> Bool {
            let k = min(Self.h - 1, Int(s.v * Float(Self.h))) * Self.w + min(Self.w - 1, Int(s.u * Float(Self.w)))
            return s.deep > deep[i * Self.w * Self.h + k] * 1.06 + 0.06
        }
    }

    // MARK: Ce qui entoure un endroit

    /// Distances autour d'un endroit. `soft` est adoucie : elle sert aux photos prises tout près, qui n'ont presque pas à être déformées.
    fileprivate struct Around: Sendable {
        let w: Int, h: Int, sharp: [Float], soft: Sheet, spread: [Float]
        init(_ s: Sights, from m: F3, width w: Int) {
            let h = w / 2, cell = 2 * Float.pi / Float(w)
            // En petit, une partie des points suffit : chacun couvre alors un peu plus.
            let at = s.skin.positions, step = w < 512 ? max(1, at.count / 300_000) : 1, gap = s.spacing * Float(step).squareRoot()
            var d = Sheet(w, h, 1)
            for n in stride(from: 0, to: at.count, by: step) {
                let q = at[n] - m, far = length(q)
                guard far > 0.05 else { continue }
                let a = (atan2(q.x, -q.z) / (2 * Float.pi) + 0.5) * Float(w), up = max(-1, min(1, q.y / far)), b = (0.5 - asin(up) / Float.pi) * Float(h)
                let r = min(8, gap / far / cell / 2), rx = min(24, r / max(0.1, (1 - up * up).squareRoot()))
                for j in max(0, Int(b - r))...min(h - 1, Int(b + r)) { for i in Int((a - rx).rounded(.down))...Int((a + rx).rounded(.down)) {
                    let k = j * w + (i + w) % w
                    if d.known[k] == 0 || far < d.v[k] { d.v[k] = far; d.known[k] = 1 }
                } }
            }
            if !d.known.contains(1) { d.v = [Float](repeating: 2.5, count: d.v.count); d.known = [Float](repeating: 1, count: d.known.count) }
            let sharp = Self.middle(d.filled().v, w, h, 2, least: 0.3)
            // Le même, quatre fois plus petit et flou.
            let lw = max(8, w / 4), lh = lw / 2, k = w / lw
            let low = Self.middle(Panorama.made(lw * lh, Float(0), by: lh) { out, y in for x in 0..<lw { out[y * lw + x] = log(sharp[(y * k + k / 2) * w + x * k + k / 2]) } }, lw, lh, 2, least: -2)
            var soft = Sheet(lw, lh, 1)
            soft.v = Panorama.blurred(low, lw, lh, 1).map { exp($0) }
            spread = Panorama.made(w * h, Float(0), by: h) { out, y in
                for x in 0..<w {
                    var a = Float.infinity, b: Float = 0
                    for j in stride(from: max(0, y - 3), through: min(h - 1, y + 3), by: 1) { for i in -3...3 { let r = sharp[j * w + (x + i + w) % w]; a = min(a, r); b = max(b, r) } }
                    out[y * w + x] = 1 / a - 1 / b
                }
            }
            self.w = w; self.h = h; self.sharp = sharp; self.soft = soft
        }
        private static func middle(_ from: [Float], _ w: Int, _ h: Int, _ r: Int, least: Float) -> [Float] {
            Panorama.made(w * h, Float(0), by: h) { out, y in
                var near: [Float] = []
                for x in 0..<w {
                    near.removeAll(keepingCapacity: true)
                    for j in max(0, y - r)...min(h - 1, y + r) { for i in -r...r { near.append(from[j * w + (x + i + w) % w]) } }
                    near.sort()
                    out[y * w + x] = max(least, near[near.count / 2])
                }
            }
        }
        @inline(__always) func cell(_ x: Float, _ y: Float) -> Int { min(h - 1, Int(y * Float(h))) * w + min(w - 1, Int(x * Float(w))) }
        /// Distance dans une direction. Au bord d'un objet, l'un ou l'autre côté, jamais un entre-deux.
        @inline(__always) func far(_ x: Float, _ y: Float) -> Float {
            let a = x * Float(w) - 0.5, b = min(max(y * Float(h) - 0.5, 0), Float(h - 1)), fa = a.rounded(.down), fb = b.rounded(.down)
            let i = (Int(fa) + w) % w, j = Int(fb), i2 = (i + 1) % w, j2 = min(j + 1, h - 1), s = a - fa, t = b - fb
            let p = sharp[j * w + i], q = sharp[j * w + i2], r = sharp[j2 * w + i], o = sharp[j2 * w + i2]
            if max(p, q, r, o) > min(p, q, r, o) * 1.1 { return t < 0.5 ? (s < 0.5 ? p : q) : (s < 0.5 ? r : o) }
            let up = p * (1 - s) + q * s, down = r * (1 - s) + o * s
            return up * (1 - t) + down * t
        }
        /// `mix` : 1 pour les vraies distances, 0 pour les adoucies.
        @inline(__always) func far(_ x: Float, _ y: Float, mix: Float) -> Float {
            let r = far(x, y)
            return mix >= 1 ? r : pow(r, mix) * pow(soft.at(x, y, 0), 1 - mix)
        }
    }
    @inline(__always) private static func mix(_ apart: Float) -> Float { max(0, min(1, (apart - 0.15) / 0.25)) }

    /// Ce que vaut une photo dans une direction : plus c'est petit, moins elle est déformée. Rien si elle ne voit pas l'endroit.
    @inline(__always) private static func cost(_ i: Int, _ s: Sights, from m: F3, towards d: F3, far r: Float, spread: Float, apart: Float) -> Float? {
        let p = m + d * r, e = s.eyes[i]
        guard let q = e.see(p) else { return nil }
        let edge = min(min(q.u, 1 - q.u), min(q.v, 1 - q.v))
        guard edge > 0.01, apart < 0.225 || !s.hides(i, q) else { return nil }
        let w = p - e.c, far = length(w), turn = acos(max(-1, min(1, dotted(w, d) / max(far, 1e-6))))
        guard turn < 1.35 else { return nil }
        let bent: Float = turn / 0.35 + 12 * min(apart * spread, 0.25)
        let coarse: Float = 0.8 * max(0, log2(far / r)) + 0.3 * max(0, 1 - edge / 0.12)
        return bent + coarse + 0.25 * apart
    }

    // MARK: Choix des endroits

    private static let high = 64, unseen: Float = 8
    /// Ce que vaut chaque photo dans chaque direction, en petit.
    private static func costs(_ s: Sights, _ a: Around, from m: F3, among list: [Int]) -> [Float] {
        let h = high, w = h * 2, turn = circle(w), tilt = arc(h)
        return made(list.count * w * h, unseen, by: list.count) { out, n in
            let i = list[n], apart = length(s.eyes[i].c - m), k = mix(apart)
            for y in 0..<h { for x in 0..<w {
                let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(h)
                if let c = cost(i, s, from: m, towards: way(turn[x], tilt[y]), far: a.far(u, v, mix: k), spread: a.spread[a.cell(u, v)], apart: apart) { out[(n * h + y) * w + x] = min(unseen, c) }
            } }
        }
    }
    /// Poids d'une ligne de la petite grille : le plafond et le sol sous les pieds comptent moins.
    private static func weight(_ y: Int) -> Float {
        let la: Float = (0.5 - (Float(y) + 0.5) / Float(high)) * Float.pi
        return cos(la) * (abs(la) > 0.9 ? 0.4 : 1)
    }
    /// Les photos qui servent vraiment à cet endroit, la plus utile d'abord.
    private static func pick(_ c: [Float], of list: [Int], most: Int = 48) -> [Int] {
        let w = high * 2, n = w * high, total = (0..<high).reduce(Float(0)) { $0 + weight($1) } * Float(w)
        var now = [Float](repeating: unseen, count: n), out: [Int] = [], left = Array(list.indices)
        while out.count < most, !left.isEmpty {
            let known = now, open = left
            let gains = made(open.count, Float(0), by: open.count) { g, j in
                var sum: Float = 0
                for y in 0..<high {
                    var line: Float = 0
                    for x in 0..<w { line += max(0, known[y * w + x] - c[open[j] * n + y * w + x]) }
                    sum += line * weight(y)
                }
                g[j] = sum
            }
            guard let j = gains.indices.max(by: { gains[$0] < gains[$1] }), gains[j] > total * 0.0025 else { break }
            let b = left.remove(at: j)
            for k in 0..<n { now[k] = min(now[k], c[b * n + k]) }
            out.append(list[b])
        }
        return out
    }
    private static func point(_ a: V3) -> F3 { F3(Float(a.x), Float(a.y), Float(a.z)) }

    /// Les meilleurs endroits d'où regarder, du plus beau au moins beau : là où l'image sera la plus complète et la moins déformée.
    public static func stations(_ s: Sights, most: Int = 10) -> [Station] {
        guard !s.views.isEmpty else { return [] }
        let tries = Array(stride(from: 0, to: s.views.count, by: max(1, s.views.count / 120))), w = high * 2, n = w * high
        var marks: [(at: Int, cost: Float, share: Double)] = []
        for j in tries {
            let m = s.eyes[j].c, near = s.eyes.indices.filter { length(s.eyes[$0].c - m) < 3.5 }
            let c = costs(s, Around(s, from: m, width: 256), from: m, among: near)
            var sum: Float = 0, all: Float = 0, seen: Double = 0, whole: Double = 0
            for y in 0..<high {
                let k = weight(y), la = (0.5 - (Double(y) + 0.5) / Double(high)) * Double.pi
                for x in 0..<w {
                    var best = unseen
                    for i in near.indices { best = min(best, c[i * n + y * w + x]) }
                    sum += min(5, best) * k; all += k
                    whole += cos(la)
                    if best < unseen { seen += cos(la) }
                }
            }
            marks.append((j, sum / all, seen / whole))
        }
        marks.sort { $0.cost < $1.cost }
        var out: [Station] = []
        let top = marks[0].cost
        for k in marks where out.count < most {
            let c = s.views[k.at].camera.pose.center, apart = out.map { norm($0.center - c) }.min() ?? .infinity
            // Un endroit abîmé n'apporte rien à côté d'un bon ; loin de tout, il vaut mieux que rien.
            let isGood = k.cost <= max(top * 1.7, 2.2) && apart >= 1.1, isFar = k.cost <= 3.2 && k.share >= 0.5 && apart >= 2.5
            guard out.isEmpty || isGood || isFar else { continue }
            let m = point(c), list = Array(s.eyes.indices), photos = pick(costs(s, Around(s, from: m, width: 512), from: m, among: list), of: list)
            guard let first = photos.first(where: { abs(s.eyes[$0].z.y) < 0.4 }) ?? photos.first else { continue }
            let z = s.eyes[first].z
            out.append(Station(center: c, photos: photos, share: k.share, yaw: atan2(z.x, z.z)))
        }
        return out
    }
    /// Hauteur du sol : presque tout le relevé est au-dessus.
    public static func floor(_ s: Skin) -> Double {
        let y = stride(from: 0, to: s.positions.count, by: max(1, s.positions.count / 20_000)).map { s.positions[$0].y }.sorted()
        return y.isEmpty ? 0 : Double(y[y.count / 50])
    }

    // MARK: Grilles

    /// Grille qui fait le tour de la sphère. `known` : 0 là où l'on ne sait rien.
    struct Sheet: Sendable {
        var w: Int, h: Int, n: Int, v: [Float], known: [Float]
        init(_ w: Int, _ h: Int, _ n: Int) { self.w = w; self.h = h; self.n = n; v = [Float](repeating: 0, count: w * h * n); known = [Float](repeating: 0, count: w * h) }
        /// Valeur entre les cases, en position continue de 0 à 1.
        func at(_ x: Float, _ y: Float, _ c: Int) -> Float {
            let a = x * Float(w) - 0.5, b = min(max(y * Float(h) - 0.5, 0), Float(h - 1)), fa = a.rounded(.down), fb = b.rounded(.down)
            let i = (Int(fa) + w) % w, j = Int(fb), i2 = (i + 1) % w, j2 = min(j + 1, h - 1), s = a - fa, t = b - fb
            let up = v[(j * w + i) * n + c] * (1 - s) + v[(j * w + i2) * n + c] * s
            let down = v[(j2 * w + i) * n + c] * (1 - s) + v[(j2 * w + i2) * n + c] * s
            return up * (1 - t) + down * t
        }
        /// Comble les trous avec ce qui les entoure, de plus en plus large.
        func filled() -> Sheet {
            guard w > 2, h > 2, known.contains(0) else {
                guard known.contains(0) else { return self }
                var out = self
                let sum = known.reduce(0, +)
                for c in 0..<n {
                    var s: Float = 0
                    for i in known.indices { s += v[i * n + c] * known[i] }
                    for i in known.indices where known[i] == 0 { out.v[i * n + c] = sum > 0 ? s / sum : 0 }
                }
                return out
            }
            var half = Sheet((w + 1) / 2, (h + 1) / 2, n)
            for y in 0..<h { for x in 0..<w {
                let i = y * w + x, k = (y / 2) * half.w + x / 2, m = known[i]
                guard m > 0 else { continue }
                half.known[k] += m
                for c in 0..<n { half.v[k * n + c] += v[i * n + c] * m }
            } }
            for k in half.known.indices where half.known[k] > 0 {
                for c in 0..<n { half.v[k * n + c] /= half.known[k] }
                half.known[k] = 1
            }
            let low = half.filled()
            var out = self
            for y in 0..<h { for x in 0..<w where known[y * w + x] == 0 {
                for c in 0..<n { out.v[(y * w + x) * n + c] = low.at((Float(x) + 0.5) / Float(w), (Float(y) + 0.5) / Float(h), c) }
            } }
            return out
        }
    }
    private static func spot(_ q: F3, _ w: Int, _ h: Int) -> (cell: Int, far: Float)? {
        let far = length(q)
        guard far > 0.05 else { return nil }
        let a: Float = atan2(q.x, -q.z) / (2 * Float.pi) + 0.5, b: Float = 0.5 - asin(max(-1, min(1, q.y / far))) / Float.pi
        return (min(h - 1, Int(b * Float(h))) * w + Int(a * Float(w)) % w, far)
    }
    /// Flou qui fait le tour de la sphère : trois moyennes glissantes de suite.
    fileprivate static func blurred(_ a: [Float], _ w: Int, _ h: Int, _ sigma: Float) -> [Float] {
        let r = min(w / 2 - 1, max(1, Int(((4 * sigma * sigma + 1).squareRoot() - 1) / 2 + 0.5))), k = 1 / Float(2 * r + 1)
        var a = a, b = [Float](repeating: 0, count: a.count), line = [Float](repeating: 0, count: w)
        for _ in 0..<3 {
            for y in 0..<h {
                let o = y * w
                var sum: Float = 0
                for i in -r...r { sum += a[o + (i + w) % w] }
                for x in 0..<w {
                    b[o + x] = sum * k
                    sum += a[o + (x + r + 1) % w] - a[o + (x - r + w) % w]
                }
            }
            for x in 0..<w { line[x] = 0 }
            for j in -r...r { let o = min(h - 1, max(0, j)) * w; for x in 0..<w { line[x] += b[o + x] } }
            for y in 0..<h {
                let o = y * w, plus = min(h - 1, y + r + 1) * w, less = max(0, y - r) * w
                for x in 0..<w { a[o + x] = line[x] * k; line[x] += b[plus + x] - b[less + x] }
            }
        }
        return a
    }

    // MARK: Assemblage

    /// Une photo réduite, pour comparer et accorder les lumières.
    private static func small(_ p: (rgb: [UInt8], width: Int, height: Int)) -> (v: [Float], w: Int, h: Int) {
        let w = min(p.width, 120), h = max(2, min(p.height, p.height * w / p.width))
        var v = [Float](repeating: 0, count: w * h * 3), n = [Float](repeating: 0, count: w * h)
        for b in 0..<p.height { for a in 0..<p.width {
            let i = (b * h / p.height) * w + a * w / p.width, j = (b * p.width + a) * 3
            n[i] += 1
            for c in 0..<3 { v[i * 3 + c] += Float(p.rgb[j + c]) }
        } }
        for i in n.indices { for c in 0..<3 { v[i * 3 + c] /= max(1, n[i]) } }
        return (v, w, h)
    }
    /// Couleur entre les cases, `u` et `v` de 0 à 1.
    @inline(__always) private static func read(_ u: Float, _ v: Float, _ w: Int, _ h: Int, _ at: (Int) -> Float) -> F3 {
        let a = min(max(u * Float(w) - 0.5, 0), Float(w) - 1.001), b = min(max(v * Float(h) - 0.5, 0), Float(h) - 1.001)
        let i = Int(a), j = Int(b), s = a - Float(i), t = b - Float(j), k = (j * w + i) * 3, l = k + w * 3
        let p = F3(at(k), at(k + 1), at(k + 2)), q = F3(at(k + 3), at(k + 4), at(k + 5)), r = F3(at(l), at(l + 1), at(l + 2)), o = F3(at(l + 3), at(l + 4), at(l + 5))
        let up = p * (1 - s) + q * s, down = r * (1 - s) + o * s
        return up * (1 - t) + down * t
    }

    /// Chaque direction vient d'une seule photo, la moins déformée, et les raccords passent là où les photos se ressemblent.
    /// La lumière est ensuite fondue largement d'une photo à l'autre. `picture` est demandée deux fois par photo.
    /// `width` : 512 ou un multiple, ou moins. L'image fait la moitié en hauteur.
    public static func assemble(_ s: Station, _ sights: Sights, width W: Int, picture: (Int) -> (rgb: [UInt8], width: Int, height: Int)?) -> [UInt8]? {
        let m = point(s.center), around = Around(sights, from: m, width: 1024), w = min(512, W), h = w / 2, n = w * h
        let turn = circle(w), tilt = arc(h)
        // Ce que montre chaque photo, sur une petite grille.
        var used: [Int] = [], fits: [[Float]] = [], looks: [[UInt8]] = [], logs: [[Float]] = []
        for i in s.photos where sights.views.indices.contains(i) {
            guard let raw = picture(i), raw.width >= 2, raw.height >= 2, raw.rgb.count >= raw.width * raw.height * 3 else { continue }
            let low = small(raw), e = sights.eyes[i], apart = length(e.c - m), k = mix(apart)
            let fit = made(n, Float(-1), by: h) { out, y in
                for x in 0..<w {
                    let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(h)
                    if let c = cost(i, sights, from: m, towards: way(turn[x], tilt[y]), far: around.far(u, v, mix: k), spread: around.spread[around.cell(u, v)], apart: apart) { out[y * w + x] = c }
                }
            }
            let look = made(n * 3, UInt8(0), by: h) { out, y in
                for x in 0..<w where fit[y * w + x] >= 0 {
                    let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(h)
                    guard let q = e.see(m + way(turn[x], tilt[y]) * around.far(u, v, mix: k)) else { continue }
                    let c = read(q.u, q.v, low.w, low.h) { low.v[$0] }
                    for j in 0..<3 { out[(y * w + x) * 3 + j] = UInt8(max(0, min(255, c[j] + 0.5))) }
                }
            }
            // Clarté, une case sur quatre, là où elle n'est ni brûlée ni bouchée.
            var l: [Float] = []
            for y in stride(from: 0, to: h, by: 4) { for x in stride(from: 0, to: w, by: 4) {
                let a = y * w + x, c = tint(look, a)
                l.append(fit[a] >= 0 && c.max() < 245 && c.min() > 6 ? log(c.x * c.y * c.z) / 3 : .nan)
            } }
            used.append(i); fits.append(fit); looks.append(look); logs.append(l)
        }
        guard !used.isEmpty else { return nil }
        let gains = level(logs)
        let tuned = looks.indices.map { i in
            let g = gains[i], from = looks[i]
            return made(n * 3, UInt8(0), by: h) { out, y in for k in (y * w * 3)..<((y + 1) * w * 3) { out[k] = UInt8(max(0, min(255, Float(from[k]) * g + 0.5))) } }
        }
        looks = []; logs = []
        let choice = choose(fits, tuned, w, h)
        var base = blend(choice, fits, tuned, w, h)
        cover(&base, with: sights.skin, from: m)
        let isSeen = choice.map { $0 >= 0 }, full = base.filled().v
        let soft = (0..<3).map { c in blurred((0..<n).map { full[$0 * 3 + c] }, w, h, 2.5) }
        var fill = Sheet(w, h, 3)
        for k in 0..<n { for c in 0..<3 { fill.v[k * 3 + c] = isSeen[k] ? full[k * 3 + c] : soft[c][k] } }

        // Chaque photo en grand, là où elle est choisie, corrigée de l'écart avec le fondu.
        let H = W / 2, scale = W / w, big = Float(W), tall = Float(H), turnF = circle(W), tiltF = arc(H)
        var sum = [UInt16](repeating: 0, count: W * H * 3), mass = [UInt8](repeating: 0, count: W * H)
        for (j, i) in used.enumerated() {
            let mine = Int32(j)
            guard choice.contains(mine), let raw = picture(i) else { continue }
            let fit = fits[j], look = tuned[j], e = sights.eyes[i], k = mix(length(e.c - m)), gain = gains[j]
            let isIn = fit.map { Float($0 >= 0 ? 1 : 0) }, near = blurred(isIn, w, h, 2)
            var gap = Sheet(w, h, 3)
            for c in 0..<3 {
                let d = (0..<n).map { fit[$0] >= 0 ? fill.v[$0 * 3 + c] - Float(look[$0 * 3 + c]) : 0 }, wide = blurred(d, w, h, 2)
                for a in 0..<n { gap.v[a * 3 + c] = fit[a] >= 0 ? d[a] : wide[a] / max(near[a], 1e-3) }
            }
            let off = gap
            sum.withUnsafeMutableBufferPointer { sum in mass.withUnsafeMutableBufferPointer { mass in
                nonisolated(unsafe) let sum = sum, mass = mass
                each(h + 1) { row in
                    let y0 = row - 1, up = max(0, y0) * w, down = min(h - 1, y0 + 1) * w
                    let from = max(0, start(y0, scale)), to = min(H, start(y0 + 1, scale))
                    guard from < to else { return }
                    for x0 in 0..<w {
                        let x1 = (x0 + 1) % w, a: Float = choice[up + x0] == mine ? 1 : 0, b: Float = choice[up + x1] == mine ? 1 : 0, c: Float = choice[down + x0] == mine ? 1 : 0, d: Float = choice[down + x1] == mine ? 1 : 0
                        guard a + b + c + d > 0 else { continue }
                        for Y in from..<to {
                            let v = (Float(Y) + 0.5) / tall, t = v * Float(h) - 0.5 - Float(y0)
                            for X0 in start(x0, scale)..<start(x0 + 1, scale) {
                                let t2 = (Float(X0) + 0.5) / Float(scale) - 0.5 - Float(x0), X = X0 % W
                                let top = a * (1 - t2) + b * t2, low = c * (1 - t2) + d * t2, part = ((top * (1 - t) + low * t) - 0.25) * 2
                                guard part > 0 else { continue }
                                let u = (Float(X) + 0.5) / big
                                guard let q = e.see(m + way(turnF[X], tiltF[Y]) * around.far(u, v, mix: k)) else { continue }
                                let much = UInt16(max(1, min(200, min(1, part) * min(1, part) * 200))), at = Y * W + X
                                let seen = read(q.u, q.v, raw.width, raw.height) { Float(raw.rgb[$0]) } * gain + F3(off.at(u, v, 0), off.at(u, v, 1), off.at(u, v, 2))
                                for z in 0..<3 { sum[at * 3 + z] += UInt16(max(0, min(255, seen[z]))) * much }
                                mass[at] += UInt8(much)
                            }
                        }
                    }
                }
            } }
        }
        let total = sum, weights = mass, back = fill
        sum = []; mass = []
        return made(W * H * 3, UInt8(0), by: H) { out, Y in
            for X in 0..<W {
                let k = Y * W + X, u = (Float(X) + 0.5) / big, v = (Float(Y) + 0.5) / tall, lack = 200 - min(200, Float(weights[k]))
                // Au bord d'un trou, le fondu prend le relais en douceur ; entre deux photos, elles se partagent la place.
                let hole: Float = isSeen[min(h - 1, Int(v * Float(h))) * w + min(w - 1, Int(u * Float(w)))] && weights[k] > 0 ? 0 : max(1, lack)
                for c in 0..<3 {
                    let own = Float(total[k * 3 + c]) + (hole > 0 ? back.at(u, v, c) * hole : 0)
                    out[k * 3 + c] = UInt8(max(0, min(255, own / (Float(weights[k]) + hole) + 0.5)))
                }
            }
        }
    }
    /// Première colonne de l'image qui suit le milieu d'une case.
    @inline(__always) private static func start(_ cell: Int, _ scale: Int) -> Int { cell * scale + scale / 2 }

    /// Un réglage de clarté par photo, pour que les photos qui se recouvrent se ressemblent. `logs` : clartés, ou rien.
    static func level(_ logs: [[Float]]) -> [Float] {
        let n = logs.count
        var a = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for i in 0..<n {
            a[i][i] = Double(logs[i].reduce(0) { $1.isNaN ? $0 : $0 + 1 }) * 0.1 + 5
            for j in 0..<i {
                var d: [Float] = []
                for k in logs[i].indices { let x = logs[i][k] - logs[j][k]; if !x.isNaN { d.append(x) } }
                guard d.count >= 30 else { continue }
                d.sort()
                let m = Double(min(1500, d.count)), q = Double(d[d.count / 2])
                a[i][i] += m; a[j][j] += m; a[i][j] -= m; a[j][i] -= m; a[i][n] -= m * q; a[j][n] += m * q
            }
        }
        // Système symétrique et bien posé : élimination simple.
        for i in 0..<n { for j in (i + 1)..<max(i + 1, n) {
            let f = a[j][i] / a[i][i]
            if f != 0 { for k in i...n { a[j][k] -= f * a[i][k] } }
        } }
        var x = [Double](repeating: 0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var r = a[i][n]
            for j in (i + 1)..<max(i + 1, n) { r -= a[i][j] * x[j] }
            x[i] = r / a[i][i]
        }
        let mid = x.sorted()[n / 2]
        return x.map { Float(exp(max(-0.45, min(0.45, $0 - mid)))) }
    }

    @inline(__always) private static func tint(_ a: [UInt8], _ k: Int) -> F3 { F3(Float(a[k * 3]), Float(a[k * 3 + 1]), Float(a[k * 3 + 2])) }
    /// Écart moyen entre deux couleurs.
    @inline(__always) private static func apart(_ a: F3, _ b: F3) -> Float { let d = a - b; return (abs(d.x) + abs(d.y) + abs(d.z)) / 3 }

    /// La photo à prendre dans chaque case, ou -1. Les voisines se mettent d'accord de proche en proche.
    private static func choose(_ fits: [[Float]], _ looks: [[UInt8]], _ w: Int, _ h: Int) -> [Int32] {
        let n = w * h, count = fits.count, K = min(6, count)
        // Une photo qui contredit toutes les autres montre un reflet, ou un objet qui a bougé.
        let fair = made(n * 3, Float(0), by: h) { out, y in
            for k in (y * w)..<((y + 1) * w) {
                var sum = F3.zero, mass: Float = 0
                for i in 0..<count where fits[i][k] >= 0 {
                    let g = exp(-1.5 * fits[i][k])
                    sum += tint(looks[i], k) * g; mass += g
                }
                for c in 0..<3 { out[k * 3 + c] = sum[c] / max(mass, 1e-9) }
            }
        }
        @Sendable func own(_ i: Int, _ k: Int) -> Float {
            let d = apart(tint(looks[i], k), F3(fair[k * 3], fair[k * 3 + 1], fair[k * 3 + 2]))
            return fits[i][k] + min(1, d / 60) * 0.6
        }
        let wide = (0..<count).map { i in blurred(fits[i].map { $0 < 0 ? 14 : $0 }, w, h, 2) }
        let picks = made(n * K, Int32(0), by: h) { out, y in
            var all = [(Float, Int32)](repeating: (0, 0), count: count)
            for k in (y * w)..<((y + 1) * w) {
                for i in 0..<count { all[i] = (wide[i][k] + (fits[i][k] < 0 ? 40 : own(i, k)), Int32(i)) }
                all.sort { $0.0 < $1.0 }
                for a in 0..<K { out[k * K + a] = all[a].1 }
            }
        }
        let alone = made(n * K, Float(0), by: h) { out, y in
            for k in (y * w * K)..<((y + 1) * w * K) { let i = Int(picks[k]), c = k / K; out[k] = fits[i][c] < 0 ? 60 : own(i, c) }
        }
        // Ce que coûte un raccord entre une case et sa voisine de droite, ou d'en dessous.
        @Sendable func gap(_ a: Int, _ b: Int, _ k: Int) -> Float { apart(tint(looks[a], k), tint(looks[b], k)) }
        func seams(down: Bool) -> [Float] {
            made(n * K * K, Float(0), by: h) { out, y in
                for x in 0..<w {
                    let k = y * w + x, l = down ? min(h - 1, y + 1) * w + x : y * w + (x + 1) % w
                    for a in 0..<K { for b in 0..<K {
                        let i = Int(picks[k * K + a]), j = Int(picks[l * K + b])
                        if i != j { out[(k * K + a) * K + b] = 2 * (0.25 + min(80, gap(i, j, k) + gap(i, j, l)) / 25) }
                    } }
                }
            }
        }
        let right = seams(down: false), below = seams(down: true), zero = [Float](repeating: 0, count: n * K)
        // Messages reçus de la gauche, de la droite, du haut et du bas.
        var got = [zero, zero, zero, zero], sum = alone
        for _ in 0..<30 {
            let old = got, all = sum
            got = (0..<4).map { side in
                let back = old[side ^ 1], mine = old[side]
                return made(n * K, Float(0), by: h) { out, y in
                    for x in 0..<w {
                        let k = y * w + x, l: Int
                        switch side {
                        case 0: l = y * w + (x + w - 1) % w
                        case 1: l = y * w + (x + 1) % w
                        case 2: l = k - w
                        default: l = k + w
                        }
                        guard l >= 0, l < n else { continue }
                        var least = Float.infinity
                        for b in 0..<K {
                            var best = Float.infinity
                            for a in 0..<K {
                                let seam = side == 0 ? right[(l * K + a) * K + b] : side == 1 ? right[(k * K + b) * K + a] : side == 2 ? below[(l * K + a) * K + b] : below[(k * K + b) * K + a]
                                best = min(best, all[l * K + a] - back[l * K + a] + seam)
                            }
                            out[k * K + b] = best; least = min(least, best)
                        }
                        for b in 0..<K { out[k * K + b] = (out[k * K + b] - least + mine[k * K + b]) / 2 }
                    }
                }
            }
            let now = got
            sum = made(n * K, Float(0), by: h) { out, y in for k in (y * w * K)..<((y + 1) * w * K) { out[k] = alone[k] + now[0][k] + now[1][k] + now[2][k] + now[3][k] } }
        }
        return (0..<n).map { k in
            var best = 0
            for a in 1..<max(1, K) where sum[k * K + a] < sum[k * K + best] { best = a }
            let i = picks[k * K + best]
            return fits[Int(i)][k] < 0 ? -1 : i
        }
    }

    /// Le mélange en petit : les détails changent vite d'une photo à l'autre, la lumière très doucement.
    private static func blend(_ choice: [Int32], _ fits: [[Float]], _ looks: [[UInt8]], _ w: Int, _ h: Int) -> Sheet {
        let n = w * h, sigmas: [Float] = [0, 1.5, 5, 14, 36], bands = sigmas.count, lock = NSLock()
        var sum = [Float](repeating: 0, count: bands * n * 3), mass = [Float](repeating: 0, count: bands * n)
        sum.withUnsafeMutableBufferPointer { sum in mass.withUnsafeMutableBufferPointer { mass in
            nonisolated(unsafe) let sum = sum, mass = mass
            each(fits.count) { i in
                guard choice.contains(Int32(i)) else { return }
                let isIn = fits[i].map { Float($0 >= 0 ? 1 : 0) }, mine = choice.map { Float($0 == Int32(i) ? 1 : 0) }, look = looks[i]
                let flat = (0..<3).map { c in (0..<n).map { Float(look[$0 * 3 + c]) * isIn[$0] } }
                var now = flat
                for b in 0..<bands {
                    var part = b == 0 ? mine : blurred(mine, w, h, sigmas[b]), next = [[Float]](repeating: [], count: 3)
                    if b + 1 < bands {
                        let near = blurred(isIn, w, h, sigmas[b + 1])
                        for c in 0..<3 { let f = blurred(flat[c], w, h, sigmas[b + 1]); next[c] = (0..<n).map { f[$0] / max(near[$0], 1e-4) } }
                        for k in 0..<n { part[k] *= isIn[k] }
                    } else {
                        let near = blurred(isIn, w, h, sigmas[b])
                        for k in 0..<n { part[k] *= near[k] + 1e-4 }
                    }
                    lock.withLock {
                        for k in 0..<n where part[k] > 0 {
                            mass[b * n + k] += part[k]
                            for c in 0..<3 { sum[(b * n + k) * 3 + c] += (now[c][k] - (b + 1 < bands ? next[c][k] : 0)) * part[k] }
                        }
                    }
                    now = next
                }
            }
        } }
        var out = Sheet(w, h, 3)
        for k in 0..<n where choice[k] >= 0 {
            out.known[k] = 1
            for b in 0..<bands { for c in 0..<3 { out.v[k * 3 + c] += sum[(b * n + k) * 3 + c] / max(mass[b * n + k], 1e-5) } }
        }
        return out
    }
    /// Là où aucune photo n'a regardé : les couleurs du relevé, s'il a vraiment vu l'endroit, ramenées à la lumière des photos.
    private static func cover(_ l: inout Sheet, with s: Skin, from m: F3) {
        guard s.colours.count == s.positions.count else { return }
        let w = l.w, h = l.h, n = w * h
        var near = [Float](repeating: .infinity, count: n), c = [F3](repeating: .zero, count: n), count = [Float](repeating: 0, count: n)
        for p in s.positions { if let (k, far) = spot(p - m, w, h) { near[k] = min(near[k], far) } }
        for (i, p) in s.positions.enumerated() where s.colours[i].w >= 20 {
            guard let (k, far) = spot(p - m, w, h), far < near[k] * 1.05 else { continue }
            c[k] += F3(Float(s.colours[i].x), Float(s.colours[i].y), Float(s.colours[i].z)); count[k] += 1
        }
        // Quelques points épars feraient des taches : il en faut partout autour.
        let dense = blurred(count.map { $0 > 0 ? 1 : 0 }, w, h, 2), both = (0..<n).map { Float(l.known[$0] > 0 && count[$0] > 0 ? 1 : 0) }, close = blurred(both, w, h, 12)
        let off = (0..<3).map { z in blurred((0..<n).map { both[$0] > 0 ? l.v[$0 * 3 + z] - c[$0][z] / count[$0] : 0 }, w, h, 12) }
        for k in 0..<n where l.known[k] == 0 && count[k] > 0 && dense[k] > 0.6 {
            l.known[k] = 1
            for z in 0..<3 { l.v[k * 3 + z] = max(0, min(255, c[k][z] / count[k] + off[z][k] / max(close[k], 1e-2))) }
        }
    }
    private static func circle(_ n: Int) -> [SIMD2<Float>] { (0..<n).map { let a = ((Float($0) + 0.5) / Float(n) - 0.5) * 2 * Float.pi; return SIMD2(sin(a), cos(a)) } }
    private static func arc(_ n: Int) -> [SIMD2<Float>] { (0..<n).map { let a = (0.5 - (Float($0) + 0.5) / Float(n)) * Float.pi; return SIMD2(sin(a), cos(a)) } }
    @inline(__always) private static func way(_ t: SIMD2<Float>, _ a: SIMD2<Float>) -> F3 { F3(t.x * a.y, a.x, -t.y * a.y) }
}

extension SurveyArchive {
    private func sheet(_ id: UUID, _ s: Capture.Shape) -> URL { home(id, s).appending(path: "visite.json") }
    public func panorama(_ id: UUID, _ s: Capture.Shape = .scanned, _ i: Int) -> URL { home(id, s).appending(path: "visite-\(i).jpg") }
    /// La visite gardée, si elle est entière et encore fidèle aux photos.
    public func tour(_ id: UUID, _ s: Capture.Shape = .scanned) -> Tour? {
        guard let d = try? Data(contentsOf: sheet(id, s)), let t = try? JSONDecoder().decode(Tour.self, from: d), t.version == Tour.current, !t.stations.isEmpty, t.mark == Tour.mark(viewpoints(id, s)),
              t.stations.indices.allSatisfy({ FileManager.default.fileExists(atPath: panorama(id, s, $0).path) }) else { return nil }
        return t
    }
    /// Les images d'abord : la fiche n'existe que si la visite est entière.
    public func save(panorama d: Data, _ id: UUID, _ s: Capture.Shape, _ i: Int) throws { try write(d, to: panorama(id, s, i)); try keepLocal(panorama(id, s, i)) }
    public func save(_ t: Tour, for id: UUID, _ s: Capture.Shape) throws { try write(JSONEncoder().encode(t), to: sheet(id, s)) }
    /// Une photo a changé, un visage flouté par exemple : l'ancienne visite la montrerait encore.
    public func forgetTour(_ id: UUID) throws {
        for s in [Capture.Shape.scanned, .straight] {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: home(id, s).path)) ?? [] where n == "visite.json" || (n.hasPrefix("visite-") && n.hasSuffix(".jpg")) { try FileManager.default.removeItem(at: home(id, s).appending(path: n)) }
        }
    }
}
