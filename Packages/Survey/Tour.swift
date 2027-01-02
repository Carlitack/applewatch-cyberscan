import Foundation

/// Endroit d'où l'on regarde tout autour de soi, et les photos qui s'y assemblent.
public struct Station: Codable, Sendable, Equatable {
    public var center: V3, photos: [Int]
    /// Autres photos prises tout près : elles ne servent qu'à boucher les petits trous.
    public var spare: [Int]
    /// Part de la sphère photographiée, de 0 à 1. Le reste est flou.
    public var share: Double
    /// Première direction à montrer, comme `Walk.yaw`.
    public var yaw: Float
    public init(center: V3, photos: [Int], spare: [Int] = [], share: Double, yaw: Float) { self.center = center; self.photos = photos; self.spare = spare; self.share = share; self.yaw = yaw }
}

/// Visite en photos à 360° : de vraies photos, assemblées autour de quelques endroits. Rien n'y est inventé.
public struct Tour: Codable, Sendable, Equatable {
    static let current = 1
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

/// Assemble les photos prises autour d'un endroit en une image de toute la sphère.
/// Largeur : un tour complet ; le milieu regarde vers -Z, et la droite vers +X.
public enum Panorama {
    /// Photos prises en compte autour d'un endroit, en mètres.
    private static let near = 0.7

    private static func each(_ n: Int, _ body: @Sendable (Int) -> Void) { DispatchQueue.concurrentPerform(iterations: n, execute: body) }

    // MARK: Choix des endroits

    private struct Cells {
        static let high = 24
        var way: [V3] = [], weight: [Double] = [], total = 0.0
        init() {
            for y in 0..<Self.high {
                let la = (0.5 - (Double(y) + 0.5) / Double(Self.high)) * Double.pi
                for x in 0..<(Self.high * 2) {
                    let lo = ((Double(x) + 0.5) / Double(Self.high * 2) - 0.5) * 2 * Double.pi
                    way.append(V3(sin(lo) * cos(la), sin(la), -cos(lo) * cos(la))); weight.append(cos(la)); total += cos(la)
                }
            }
        }
        /// Les photos utiles, la plus parlante d'abord, et la part de la sphère qu'elles montrent.
        func pick(_ m: V3, _ views: [Viewpoint], within r: Double) -> (photos: [Int], share: Double) {
            var left: [(index: Int, far: Double, seen: [Int])] = []
            for (i, v) in views.enumerated() {
                let far = norm(v.camera.pose.center - m)
                guard far < r else { continue }
                let c = v.camera, o = m - c.pose.center, w = Double(v.width), h = Double(v.height)
                var seen: [Int] = []
                for (k, d) in way.enumerated() {
                    let q = o + d * 2.5, z = -dot(q, c.pose.z)
                    guard z > 0.1 else { continue }
                    let a = (c.fx * dot(q, c.pose.x) / z + c.cx) / w, b = (c.cy - c.fy * dot(q, c.pose.y) / z) / h
                    if a > 0.02, a < 0.98, b > 0.02, b < 0.98 { seen.append(k) }
                }
                left.append((i, far, seen))
            }
            var done = [Bool](repeating: false, count: way.count), sum = 0.0, out: [Int] = []
            while !left.isEmpty, out.count < 40 {
                var best = (at: -1, new: 0.0, gain: 0.0)
                for (j, p) in left.enumerated() {
                    let new = p.seen.reduce(0.0) { done[$1] ? $0 : $0 + weight[$1] }, gain = new / (0.12 + p.far)
                    if gain > best.gain { best = (j, new, gain) }
                }
                guard best.at >= 0, best.new > total * 0.006 else { break }
                let p = left.remove(at: best.at)
                for k in p.seen { done[k] = true }
                sum += best.new; out.append(p.index)
            }
            return (out, sum / total)
        }
    }

    /// Les meilleurs endroits d'où regarder, du plus complet au moins complet, à un mètre au moins les uns des autres.
    public static func stations(_ views: [Viewpoint], skin: Skin? = nil, most: Int = 10) -> [Station] {
        guard !views.isEmpty else { return [] }
        let cells = Cells(), step = max(1, views.count / 150), tries = Array(stride(from: 0, to: views.count, by: step))
        let some: [V3] = skin.map { s in stride(from: 0, to: s.positions.count, by: max(1, s.positions.count / 40_000)).map { V3(Double(s.positions[$0].x), Double(s.positions[$0].y), Double(s.positions[$0].z)) } } ?? []
        var shares = [Double](repeating: 0, count: tries.count)
        shares.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            each(tries.count) { j in
                let m = views[tries[j]].camera.pose.center
                var s = cells.pick(m, views, within: 0.6).share
                // Collé à un meuble, tout se déforme.
                if some.contains(where: { let d = $0 - m; return dot(d, d) < 0.16 }) { s *= 0.6 }
                p[j] = s
            }
        }
        var out: [Station] = []
        let top = shares.max() ?? 0
        for j in tries.indices.sorted(by: { shares[$0] > shares[$1] }) where out.count < most {
            let c = views[tries[j]].camera.pose
            let apart = out.map { norm($0.center - c.center) }.min() ?? .infinity
            // Un endroit à moitié flou n'apporte rien à côté d'un bon ; loin de tout, il vaut mieux que rien.
            guard shares[j] >= max(0.2, top * 0.75) ? apart >= 1 : shares[j] >= 0.4 && apart >= 2.5 else { continue }
            let p = cells.pick(c.center, views, within: near)
            guard let first = p.photos.first else { continue }
            let z = views[first].camera.pose.z
            let used = Set(p.photos), far = views.map { norm($0.camera.pose.center - c.center) }
            let spare = views.indices.filter { !used.contains($0) && far[$0] < near }.sorted { far[$0] < far[$1] }
            out.append(Station(center: c.center, photos: p.photos, spare: Array(spare.prefix(30)), share: p.share, yaw: Float(atan2(z.x, z.z))))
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
    /// Distance de ce qui nous entoure, adoucie : des contours trop francs déchireraient les photos.
    static func distances(_ s: Skin, from m: F3) -> Sheet {
        var d = Sheet(256, 128, 1)
        for p in s.positions {
            guard let (k, far) = spot(p - m, d.w, d.h) else { continue }
            if d.known[k] == 0 || far < d.v[k] { d.v[k] = far; d.known[k] = 1 }
        }
        guard d.known.contains(1) else { d.v = [Float](repeating: 2.5, count: d.v.count); return d }
        d = d.filled()
        var mid = d
        let w = d.w, h = d.h, from = d.v
        mid.v.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            each(h) { y in
                var near: [Float] = []
                for x in 0..<w {
                    near.removeAll(keepingCapacity: true)
                    for j in max(0, y - 4)...min(h - 1, y + 4) { for i in -4...4 { near.append(from[j * w + (x + i + w) % w]) } }
                    near.sort()
                    out[y * w + x] = max(0.5, near[near.count / 2])
                }
            }
        }
        for _ in 0..<2 {
            let a = mid.v
            for y in 0..<h { for x in 0..<w {
                var sum: Float = 0
                for j in -1...1 { for i in -1...1 { sum += a[min(h - 1, max(0, y + j)) * w + (x + i + w) % w] } }
                mid.v[y * w + x] = sum / 9
            } }
        }
        return mid
    }

    // MARK: Assemblage

    /// Une photo, et sa lumière d'ensemble en très petit.
    private struct Picture: Sendable {
        let rgb: [UInt8], w: Int, h: Int, x: F3, y: F3, z: F3, o: F3, fx: Float, fy: Float, cx: Float, cy: Float, near: Float
        static let across = 32
        var low: [Float] = [], lw = 0, lh = 0
        init?(_ v: Viewpoint, _ p: (rgb: [UInt8], width: Int, height: Int), from m: F3, weight: Float) {
            guard p.width >= 2, p.height >= 2, p.rgb.count >= p.width * p.height * 3, v.width > 0 else { return nil }
            func f(_ a: V3) -> F3 { F3(Float(a.x), Float(a.y), Float(a.z)) }
            let c = v.camera, k = Double(p.width) / Double(v.width)
            rgb = p.rgb; w = p.width; h = p.height
            x = f(c.pose.x); y = f(c.pose.y); z = f(c.pose.z); o = m - f(c.pose.center)
            fx = Float(c.fx * k); fy = Float(c.fy * k); cx = Float((c.cx + 0.5) * k - 0.5); cy = Float((c.cy + 0.5) * k - 0.5)
            near = weight / (0.1 + length(o))
            lw = min(w, Self.across); lh = max(1, min(h, h * lw / w))
            low = [Float](repeating: 0, count: lw * lh * 3)
            var n = [Float](repeating: 0, count: lw * lh)
            for b in 0..<h { for a in 0..<w {
                let i = (b * lh / h) * lw + a * lw / w, j = (b * w + a) * 3
                n[i] += 1
                for c in 0..<3 { low[i * 3 + c] += Float(rgb[j + c]) }
            } }
            for i in n.indices { for c in 0..<3 { low[i * 3 + c] /= max(1, n[i]) } }
        }
        /// Où tombe un point, vu de l'endroit choisi, et combien cette photo y est bonne.
        @inline(__always) func place(_ p: F3) -> (u: Float, v: Float, good: Float)? {
            let q = p + o, d = -dotted(q, z)
            guard d > 0.1 else { return nil }
            let u = fx * dotted(q, x) / d + cx, v = cy - fy * dotted(q, y) / d
            let e = min(min(u, Float(w - 1) - u) / Float(w), min(v, Float(h - 1) - v) / Float(h)) * 2
            return e > 0 ? (u, v, min(e, 0.35) * near) : nil
        }
        @inline(__always) func colour(_ u: Float, _ v: Float) -> F3 {
            let i = min(w - 2, Int(u)), j = min(h - 2, Int(v)), s = u - Float(i), t = v - Float(j), k = (j * w + i) * 3, l = k + w * 3
            func c(_ k: Int) -> F3 { F3(Float(rgb[k]), Float(rgb[k + 1]), Float(rgb[k + 2])) }
            let up = c(k) * (1 - s) + c(k + 3) * s, down = c(l) * (1 - s) + c(l + 3) * s
            return up * (1 - t) + down * t
        }
        @inline(__always) func light(_ u: Float, _ v: Float) -> F3 {
            let a = min(max((u + 0.5) / Float(w) * Float(lw) - 0.5, 0), Float(lw - 1)), b = min(max((v + 0.5) / Float(h) * Float(lh) - 0.5, 0), Float(lh - 1))
            let i = Int(a), j = Int(b), i2 = min(i + 1, lw - 1), j2 = min(j + 1, lh - 1), s = a - Float(i), t = b - Float(j)
            func c(_ i: Int, _ j: Int) -> F3 { let k = (j * lw + i) * 3; return F3(low[k], low[k + 1], low[k + 2]) }
            let up = c(i, j) * (1 - s) + c(i2, j) * s, down = c(i, j2) * (1 - s) + c(i2, j2) * s
            return up * (1 - t) + down * t
        }
    }

    /// Les détails viennent de la meilleure photo, la lumière d'un mélange de toutes : les raccords ne se voient presque pas.
    /// `width` : multiple de 16. L'image fait la moitié en hauteur.
    public static func assemble(_ s: Station, _ views: [Viewpoint], skin: Skin, width W: Int, picture: (Int) -> (rgb: [UInt8], width: Int, height: Int)?) -> [UInt8]? {
        let H = W / 2, m = F3(Float(s.center.x), Float(s.center.y), Float(s.center.z)), far = distances(skin, from: m)
        let gw = W / 8, gh = H / 8
        var light = Sheet(gw, gh, 3), sum = [Float](repeating: 0, count: gw * gh * 3), mass = [Float](repeating: 0, count: gw * gh), best = [Float](repeating: 0, count: W * H), fine = [Int16](repeating: 0, count: W * H * 3), count = 0
        let turnF = circle(W), tiltF = arc(H), turnG = circle(gw), tiltG = arc(gh)
        for (i, weight) in s.photos.map({ ($0, Float(1)) }) + s.spare.map({ ($0, Float(0.001)) }) where views.indices.contains(i) {
            guard let raw = picture(i), let p = Picture(views[i], raw, from: m, weight: weight) else { continue }
            count += 1
            sum.withUnsafeMutableBufferPointer { v in mass.withUnsafeMutableBufferPointer { known in
                nonisolated(unsafe) let v = v, known = known
                each(gh) { y in for x in 0..<gw {
                    let r = far.at((Float(x) + 0.5) / Float(gw), (Float(y) + 0.5) / Float(gh), 0), k = y * gw + x
                    guard let a = p.place(way(turnG[x], tiltG[y]) * r) else { continue }
                    let c = p.light(a.u, a.v), g = a.good * a.good
                    known[k] += g
                    for j in 0..<3 { v[k * 3 + j] += c[j] * g }
                } }
            } }
            best.withUnsafeMutableBufferPointer { best in fine.withUnsafeMutableBufferPointer { fine in
                nonisolated(unsafe) let best = best, fine = fine
                each(H) { y in for x in 0..<W {
                    let r = far.at((Float(x) + 0.5) / Float(W), (Float(y) + 0.5) / Float(H), 0), k = y * W + x
                    guard let a = p.place(way(turnF[x], tiltF[y]) * r), a.good > best[k] else { continue }
                    best[k] = a.good
                    let d = p.colour(a.u, a.v) - p.light(a.u, a.v)
                    for j in 0..<3 { fine[k * 3 + j] = Int16(d[j].rounded()) }
                } }
            } }
        }
        guard count > 0 else { return nil }
        for k in mass.indices where mass[k] > 0 {
            for j in 0..<3 { light.v[k * 3 + j] = sum[k * 3 + j] / mass[k] }
            light.known[k] = 1
        }
        cover(&light, with: skin, from: m)
        let base = light.filled()
        var out = [UInt8](repeating: 0, count: W * H * 3)
        out.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            let fine = fine
            each(H) { y in for x in 0..<W {
                let k = (y * W + x) * 3, a = (Float(x) + 0.5) / Float(W), b = (Float(y) + 0.5) / Float(H)
                for j in 0..<3 { out[k + j] = UInt8(max(0, min(255, base.at(a, b, j) + Float(fine[k + j])))) }
            } }
        }
        return out
    }
    /// Là où aucune photo n'a regardé : les couleurs du relevé, s'il a vraiment vu l'endroit. Une vitre comblée n'en a pas.
    private static func cover(_ l: inout Sheet, with s: Skin, from m: F3) {
        guard s.colours.count == s.positions.count else { return }
        var near = [Float](repeating: .infinity, count: l.w * l.h)
        for (i, p) in s.positions.enumerated() {
            guard let (k, far) = spot(p - m, l.w, l.h), far < near[k] else { continue }
            let isFree = l.known[k] == 0 || near[k] < .infinity
            guard isFree else { continue }
            near[k] = far
            let c = s.colours[i]
            l.known[k] = c.w >= 20 ? 1 : 0
            l.v[k * 3] = Float(c.x); l.v[k * 3 + 1] = Float(c.y); l.v[k * 3 + 2] = Float(c.z)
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
