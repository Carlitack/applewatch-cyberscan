import Dispatch
import Foundation

/// Photo gardée pendant un scan : d'où elle a été prise, et une petite copie pour choisir et recaler.
public struct Photo: Sendable {
    /// Focales et centre optique, en pixels de la grande photo.
    public var camera: DepthCamera, width: Int, height: Int
    /// Copie quatre fois plus petite : rouge, vert, bleu, ligne par ligne.
    public var small: [UInt8]
    /// Netteté de chaque carré de 16 pixels, mesurée sur la grande photo.
    public var detail: [Float]
    /// Correction de lumière déjà connue, après un premier recalage.
    public var gain: Float = 1, lift: Float = 0
    static let shrink = 4, cell = 16
    public init(camera: DepthCamera, width: Int, height: Int, small: [UInt8], detail: [Float]) { self.camera = camera; self.width = width; self.height = height; self.small = small; self.detail = detail }

    /// `rgb` : la grande photo.
    public init(camera: DepthCamera, width w: Int, height h: Int, rgb: UnsafeBufferPointer<UInt8>) {
        let s = Self.shrink, a = w / s, b = h / s, cw = w / Self.cell, ch = h / Self.cell
        var small = [UInt8](repeating: 0, count: a * b * 3), detail = [Float](repeating: 0, count: cw * ch)
        for y in 0..<b { for x in 0..<a {
            var r = 0, g = 0, l = 0
            for v in 0..<s { var i = ((y * s + v) * w + x * s) * 3; for _ in 0..<s { r += Int(rgb[i]); g += Int(rgb[i + 1]); l += Int(rgb[i + 2]); i += 3 } }
            let o = (y * a + x) * 3, n = s * s
            small[o] = UInt8(r / n); small[o + 1] = UInt8(g / n); small[o + 2] = UInt8(l / n)
        } }
        for y in 0..<ch { for x in 0..<cw {
            var sum = 0
            for v in 0..<(Self.cell - 1) { var i = ((y * Self.cell + v) * w + x * Self.cell) * 3 + 1; for _ in 0..<(Self.cell - 1) { let c = Int(rgb[i]); sum += abs(Int(rgb[i + 3]) - c) + abs(Int(rgb[i + w * 3]) - c); i += 3 } }
            detail[y * cw + x] = Float(sum) / Float((Self.cell - 1) * (Self.cell - 1))
        } }
        self.init(camera: camera, width: w, height: h, small: small, detail: detail)
    }
}

/// Surface habillée de photos. Chaque page est une grande image carrée ; `pages` donne les triangles qui s'y rapportent.
public struct Painting: Sendable, Equatable {
    public var positions: [F3] = [], normals: [F3] = [], spots: [SIMD2<Float>] = [], triangles: [UInt32] = []
    public var side = 0, pages: [Range<Int>] = []
    /// Part de la surface vue sur une photo, et millimètres par pixel, en moyenne.
    public var covered = 0.0, grain = 0.0
    public init() {}
    /// Agrandit ou réduit l'habillage avec sa surface.
    public func scaled(_ k: Double) -> Painting {
        guard k != 1 else { return self }
        var out = self
        let f = Float(k)
        for i in positions.indices { out.positions[i] = positions[i] * f }
        out.grain = grain * k
        return out
    }
    /// Pour regarder de dehors : les meubles se voient aussi de dos, au lieu de disparaître. Les murs et le plafond restent ouverts vers l'extérieur, comme une maquette.
    /// Sans mur reconnu, rien ne change. `turn` : rotation du scan depuis les murs.
    public func twoSided(_ scans: [RoomScan], turn: Float = 0) -> Painting {
        let walls = scans.flatMap(\.surfaces).filter(\.isWall)
        guard !walls.isEmpty else { return self }
        func f(_ v: V3) -> F3 { F3(Float(v.x), Float(v.y), Float(v.z)) }
        let c = cosf(-turn), s = sinf(-turn), top = Float(walls.map { $0.pose.center.y + $0.height / 2 }.max() ?? 0) - 0.25
        let planes = walls.map { (s: RoomScan.Surface) -> (x: F3, y: F3, z: F3, o: F3, w: Float, h: Float) in (f(s.pose.x), f(s.pose.y), f(s.pose.z), f(s.pose.center), Float(s.width / 2) + 0.15, Float(s.height / 2) + 0.2) }
        func back(_ p: F3) -> F3 { F3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) }
        func isShell(_ i: Int) -> Bool {
            let a = back(positions[Int(triangles[i])]), b = back(positions[Int(triangles[i + 1])]), d = back(positions[Int(triangles[i + 2])])
            let m = (a + b + d) / 3, n = crossed(b - a, d - a), l = length(n)
            if m.y > top, n.y < -0.5 * l { return true }
            return planes.contains { p in
                let e = m - p.o
                return abs(dotted(e, p.z)) < 0.15 && abs(dotted(e, p.x)) < p.w && abs(dotted(e, p.y)) < p.h && abs(dotted(n, p.z)) > 0.5 * l
            }
        }
        var out = self
        out.triangles = []; out.pages = []
        out.triangles.reserveCapacity(triangles.count * 2)
        for page in pages {
            let from = out.triangles.count
            out.triangles += triangles[page]
            for i in stride(from: page.lowerBound, to: page.upperBound, by: 3) where !isShell(i) { out.triangles += [triangles[i], triangles[i + 2], triangles[i + 1]] }
            out.pages.append(from..<out.triangles.count)
        }
        return out
    }
}

/// Habille une surface avec les photos prises pendant le scan.
public final class Painter: @unchecked Sendable {
    /// Vue d'une photo, en simple précision.
    struct Eye {
        var x: F3, y: F3, z: F3, o: F3, fx: Float, fy: Float, cx: Float, cy: Float
        /// Glissement et rotation depuis la position donnée par le téléphone.
        var moved = F3.zero, turned = F3.zero
        /// Lumière ramenée à celle des autres photos : multiplier, puis ajouter.
        var gain = F3(1, 1, 1), lift = F3.zero
        init(_ c: DepthCamera) {
            func f(_ v: V3) -> F3 { F3(Float(v.x), Float(v.y), Float(v.z)) }
            x = f(c.pose.x); y = f(c.pose.y); z = f(c.pose.z); o = f(c.pose.center); fx = Float(c.fx); fy = Float(c.fy); cx = Float(c.cx); cy = Float(c.cy)
        }
        /// Colonne, ligne et distance le long de l'axe.
        @inline(__always) func see(_ p: F3) -> F3 { let r = p - o, d = -dotted(r, z); return F3(dotted(r, x) / d * fx + cx, -dotted(r, y) / d * fy + cy, d) }
    }

    private let photos: [Photo]
    private(set) var eyes: [Eye]
    private let skin: Skin
    /// Distance de la surface en chaque point d'une image trois fois plus petite que la petite copie.
    private var depths: [[Float]] = []
    static let coarse = 8

    /// En dessous, un habillage n'a pas de sens.
    public static let few = 3
    public init(_ s: Skin, photos p: [Photo]) { skin = s; photos = p; eyes = p.map { var e = Eye($0.camera); e.gain *= $0.gain; e.lift += $0.lift; return e } }

    private static func each(_ n: Int, _ body: @Sendable (Int) -> Void) { DispatchQueue.concurrentPerform(iterations: n, execute: body) }
    static func gathered<T: Sendable>(_ n: Int, _ body: @Sendable (Int) -> T) -> [T] {
        let out = UnsafeMutablePointer<T?>.allocate(capacity: max(n, 1))
        out.initialize(repeating: nil, count: max(n, 1))
        defer { out.deinitialize(count: max(n, 1)); out.deallocate() }
        nonisolated(unsafe) let o = out
        each(n) { o[$0] = body($0) }
        return (0..<n).map { out[$0]! }
    }

    // MARK: Ce que chaque photo voit

    /// Distances vues par une photo, d'après la surface.
    private func depth(_ k: Int) -> [Float] { Self.depth(skin, eyes[k], photos[k].width / Self.coarse, photos[k].height / Self.coarse) }
    static func depth(_ skin: Skin, _ e: Eye, _ w: Int, _ h: Int) -> [Float] {
        let c = Float(coarse)
        var out = [Float](repeating: .infinity, count: w * h)
        let seen = skin.positions.map { p in let s = e.see(p); return F3(s.x / c, s.y / c, s.z) }
        out.withUnsafeMutableBufferPointer { out in seen.withUnsafeBufferPointer { s in skin.triangles.withUnsafeBufferPointer { t in
            for i in stride(from: 0, to: t.count, by: 3) {
                let a = s[Int(t[i])], b = s[Int(t[i + 1])], d = s[Int(t[i + 2])]
                guard a.z > 0.1, b.z > 0.1, d.z > 0.1 else { continue }
                let x0 = max(0, Int(min(a.x, b.x, d.x).rounded(.up))), x1 = min(w - 1, Int(min(Float(w), max(a.x, b.x, d.x)).rounded(.down)))
                let y0 = max(0, Int(min(a.y, b.y, d.y).rounded(.up))), y1 = min(h - 1, Int(min(Float(h), max(a.y, b.y, d.y)).rounded(.down)))
                guard x0 <= x1, y0 <= y1 else { continue }
                let area = (b.x - a.x) * (d.y - a.y) - (b.y - a.y) * (d.x - a.x)
                guard abs(area) > 1e-9 else { continue }
                // 1 / distance varie droit sur l'image.
                let ia = 1 / a.z, ib = 1 / b.z, id = 1 / d.z
                for y in y0...y1 { for x in x0...x1 {
                    let px = Float(x), py = Float(y), u = ((px - a.x) * (d.y - a.y) - (py - a.y) * (d.x - a.x)) / area, v = ((b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) / area
                    guard u >= 0, v >= 0, u + v <= 1 else { continue }
                    let z = 1 / (ia + (ib - ia) * u + (id - ia) * v), o = y * w + x
                    if z < out[o] { out[o] = z }
                } }
            }
        } } }
        return out
    }
    @inline(__always) private func isFramed(_ s: F3, _ p: Photo) -> Bool { s.z > 0.15 && s.x > 12 && s.y > 12 && s.x < Float(p.width - 12) && s.y < Float(p.height - 12) }
    /// Rien ne cache ce point-là, dans le cadre ; ses alentours ne sont pas regardés.
    @inline(__always) private func isClear(_ s: F3, _ k: Int, _ depth: UnsafeBufferPointer<Float>) -> Bool {
        let w = photos[k].width / Self.coarse, h = photos[k].height / Self.coarse, x = Int(s.x / Float(Self.coarse) + 0.5), y = Int(s.y / Float(Self.coarse) + 0.5)
        return x >= 0 && y >= 0 && x < w && y < h && depth[y * w + x] > s.z - 0.02 - 0.01 * s.z
    }
    /// Le point est dans le cadre, et rien ne le cache.
    @inline(__always) private func isSeen(_ s: F3, _ k: Int, _ depth: UnsafeBufferPointer<Float>) -> Bool {
        let p = photos[k], w = p.width / Self.coarse, h = p.height / Self.coarse
        guard isFramed(s, p) else { return false }
        let x = Int(s.x / Float(Self.coarse) + 0.5), y = Int(s.y / Float(Self.coarse) + 0.5), slack = 0.02 + 0.01 * s.z
        guard x >= 1, y >= 1, x < w - 1, y < h - 1 else { return false }
        // Près du bord d'un objet, un millimètre d'erreur montrerait le fond.
        for o in [y * w + x, y * w + x - 1, y * w + x + 1, (y - 1) * w + x, (y + 1) * w + x] where depth[o] < s.z - slack { return false }
        return true
    }

    // MARK: Recalage

    /// Rapproche les photos les unes des autres : chacune glisse jusqu'à montrer, sur la surface, la même chose que la moyenne.
    /// Rend l'écart moyen entre photos avant et après, sur 255.
    @discardableResult
    public func align(rounds: Int = 18) -> (before: Double, after: Double) {
        depths = Self.gathered(photos.count) { [self] in depth($0) }
        // Un point sur `step` suffit : quelques dizaines de milliers.
        // Une vitre montre le dehors et un miroir la pièce : ils ne disent rien de la place des photos.
        let gap = max(1, skin.positions.count / 80_000), points = stride(from: 0, to: skin.positions.count, by: gap).filter { skin.colours[$0].w != Skin.rebuiltMark }.map { (skin.positions[$0], skin.normals[$0]) }, n = points.count
        let seen: [[Int32]] = Self.gathered(photos.count) { [self] k in
            depths[k].withUnsafeBufferPointer { d in
                let e = eyes[k]
                return (0..<n).compactMap { i in
                    let r = e.o - points[i].0
                    return dotted(r, points[i].1) > 0.3 * length(r) && isSeen(e.see(points[i].0), k, d) ? Int32(i) : nil
                }
            }
        }
        var first = 0.0, last = 0.0
        for round in 0..<rounds {
            // De loin d'abord, puis au pixel.
            let blur = round < rounds / 3 ? 4 : round < rounds * 2 / 3 ? 2 : 1
            let greys: [[Float]] = Self.gathered(photos.count) { [self] in grey(photos[$0], blur) }
            let all = seen, now = eyes, values: [[Float]] = Self.gathered(photos.count) { [self] k in
                greys[k].withUnsafeBufferPointer { g in all[k].map { i in sample(g, k, blur, now[k].see(points[Int(i)].0)).0 * now[k].gain.x + now[k].lift.x } }
            }
            var sum = [Float](repeating: 0, count: n), weight = sum
            for k in photos.indices { for (j, i) in seen[k].enumerated() where values[k][j].isFinite { sum[Int(i)] += values[k][j]; weight[Int(i)] += 1 } }
            for i in 0..<n where weight[i] > 0 { sum[i] /= weight[i] }
            let mean = sum, votes = weight
            let results: [(Eye, Double, Double)] = Self.gathered(photos.count) { [self] k in greys[k].withUnsafeBufferPointer { step(k, now[k], all[k], points, $0, blur, mean, votes) } }
            // Sans cela, tout pourrait s'assombrir ensemble : l'écart serait nul, et l'image noire.
            let gain = results.map(\.0.gain.x).reduce(0, +) / Float(max(1, results.count)), lift = results.map(\.0.lift.x).reduce(0, +) / Float(max(1, results.count))
            for (k, r) in results.enumerated() { eyes[k] = r.0; eyes[k].gain /= gain; eyes[k].lift = (r.0.lift - F3(repeating: lift)) / gain }
            let error = (results.map(\.1).reduce(0, +) / max(1, results.map(\.2).reduce(0, +)))
            if round == 0 { first = error }
            last = error
        }
        depths = Self.gathered(photos.count) { [self] in depth($0) }
        return (first, last)
    }

    /// Clarté de la petite copie, adoucie.
    private func grey(_ p: Photo, _ blur: Int) -> [Float] {
        let w = p.width / Photo.shrink / blur, h = p.height / Photo.shrink / blur, wide = p.width / Photo.shrink
        var g = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            var s = 0
            for v in 0..<blur { for u in 0..<blur { let i = ((y * blur + v) * wide + x * blur + u) * 3; s += Int(p.small[i]) + 2 * Int(p.small[i + 1]) + Int(p.small[i + 2]) } }
            g[y * w + x] = Float(s) / Float(4 * blur * blur)
        } }
        for isAcross in [true, false] {
            let c = g, s = isAcross ? 1 : w
            for y in 1..<(h - 1) { for x in 1..<(w - 1) { let i = y * w + x; g[i] = (c[i - s] + 2 * c[i] + c[i + s]) / 4 } }
        }
        return g
    }
    /// Valeur, et pente en pixels de la grande photo.
    @inline(__always) private func sample(_ g: UnsafeBufferPointer<Float>, _ k: Int, _ blur: Int, _ s: F3) -> (Float, Float, Float) {
        let q = Float(Photo.shrink * blur), w = photos[k].width / Photo.shrink / blur, h = photos[k].height / Photo.shrink / blur
        let x = (s.x + 0.5) / q - 0.5, y = (s.y + 0.5) / q - 0.5
        guard s.z > 0.1, x >= 1, y >= 1, x < Float(w - 2), y < Float(h - 2) else { return (.nan, 0, 0) }
        let u = Int(x), v = Int(y), a = x - Float(u), b = y - Float(v), i = v * w + u
        let p = g[i], r = g[i + 1], t = g[i + w], z = g[i + w + 1]
        return ((p * (1 - a) + r * a) * (1 - b) + (t * (1 - a) + z * a) * b, ((r - p) * (1 - b) + (z - t) * b) / q, ((t - p) * (1 - a) + (z - r) * a) / q)
    }
    /// Un pas de Gauss-Newton pour une photo : trois rotations, trois déplacements, et sa lumière.
    private func step(_ k: Int, _ e: Eye, _ list: [Int32], _ points: [(F3, F3)], _ g: UnsafeBufferPointer<Float>, _ blur: Int, _ mean: [Float], _ votes: [Float]) -> (Eye, Double, Double) {
        var A = [Double](repeating: 0, count: 64), b = [Double](repeating: 0, count: 8), error = 0.0, count = 0.0
        for i in list where votes[Int(i)] >= 3 {
            let p = points[Int(i)].0, s = e.see(p), v = sample(g, k, blur, s)
            guard v.0.isFinite else { continue }
            let r = p - e.o, right = dotted(r, e.x) / s.z, up = dotted(r, e.y) / s.z
            let a = ((e.x + e.z * right) * (v.1 * e.fx / s.z) - (e.y + e.z * up) * (v.2 * e.fy / s.z)) * e.gain.x, m = crossed(r, a)
            // La moyenne contient cette photo : on la compare aux autres.
            let own = v.0 * e.gain.x + e.lift.x, n = votes[Int(i)], others = (mean[Int(i)] * n - own) / (n - 1), d = others - own
            let trust = 1 / (1 + (d / 12) * (d / 12))
            error += Double(abs(d)); count += 1
            let j = (Double(m.x), Double(m.y), Double(m.z), Double(a.x), Double(a.y), Double(a.z), Double(v.0) / 100, 1.0), w = Double(trust)
            withUnsafeBytes(of: j) { raw in
                let j = raw.bindMemory(to: Double.self)
                for x in 0..<8 { b[x] += w * j[x] * Double(d); for y in x..<8 { A[x * 8 + y] += w * j[x] * j[y] } }
            }
        }
        guard count > 300 else { return (e, error, count) }
        for x in 0..<8 { for y in 0..<x { A[x * 8 + y] = A[y * 8 + x] } }
        // Sans relief ni motif, rien ne dit où glisser : on reste près de la position du téléphone (quelques millimètres).
        for x in 0..<3 {
            A[x * 9] += count * 2e5; b[x] -= count * 2e5 * Double(e.turned[x])
            A[(x + 3) * 9] += count * 1e5; b[x + 3] -= count * 1e5 * Double(e.moved[x])
        }
        A[6 * 9] += count * 0.05; b[6] += count * 5 * Double(1 - e.gain.x); A[7 * 9] += count * 0.001
        guard let d = Self.solve(A, b) else { return (e, error, count) }
        let turn = F3(Float(d[0]), Float(d[1]), Float(d[2])), move = F3(Float(d[3]), Float(d[4]), Float(d[5]))
        guard length(turn) < 0.05, length(move) < 0.06 else { return (e, error, count) }
        var out = e
        // Les points tournent de `turn` et glissent de `move` : l'appareil fait l'inverse.
        func back(_ v: F3) -> F3 { let q = v - crossed(turn, v) + crossed(turn, crossed(turn, v)) * 0.5; return q / length(q) }
        out.x = back(e.x); out.z = back(e.z)
        out.z -= out.x * dotted(out.x, out.z); out.z = out.z / length(out.z); out.y = crossed(out.z, out.x)
        out.o = e.o - (move - crossed(turn, move)); out.moved += move; out.turned += turn
        let more = Float(d[6]) / 100
        out.gain = F3(repeating: max(0.4, min(2.5, e.gain.x + more))); out.lift = F3(repeating: max(-40, min(40, e.lift.x + Float(d[7]))))
        return (out, error, count)
    }
    /// Cholesky, pour un petit système symétrique.
    static func solve(_ m: [Double], _ b: [Double]) -> [Double]? {
        let n = b.count
        var l = m, x = b
        for i in 0..<n { for j in 0...i {
            var s = l[i * n + j]
            for k in 0..<j { s -= l[i * n + k] * l[j * n + k] }
            if i == j { guard s > 1e-12 else { return nil }; l[i * n + i] = s.squareRoot() } else { l[i * n + j] = s / l[j * n + j] }
        } }
        for i in 0..<n { for k in 0..<i { x[i] -= l[i * n + k] * x[k] }; x[i] /= l[i * n + i] }
        for i in (0..<n).reversed() { for k in (i + 1)..<n { x[i] -= l[k * n + i] * x[k] }; x[i] /= l[i * n + i] }
        return x
    }

    // MARK: Placage

    /// Une étendue d'une seule photo : son cadre dans la photo, puis sa place dans la page.
    private struct Patch { var photo: Int, faces: [Int32], x = 0, y = 0, w = 0, h = 0, page = 0, u = 0, v = 0
        /// Pixels de la photo par mètre, et réduction à la pose.
        var rate: Float = 1, scale: Float = 1
    }

    /// `body` : la surface à habiller, souvent plus légère que celle du recalage. `side` : côté d'une page en pixels.
    /// `picture` rend la grande photo, rouge, vert, bleu ; `page` reçoit chaque page finie.
    public func paint(_ body: Skin, side: Int = 4096, most: Int = 4, picture: (Int) throws -> [UInt8], page: (Int, [UInt8]) throws -> Void) rethrows -> Painting {
        if depths.isEmpty { depths = Self.gathered(photos.count) { [self] in depth($0) } }
        // Teinte d'ensemble de chaque sommet, d'après toutes les photos : les raccords disparaissent.
        let mean = tones(body), choice = choose(body, mean), n = body.positions.count
        var patches = gather(body, choice)
        // Faces qu'aucune photo ne montre bien : un petit carré chacune, à la couleur relevée pendant le scan.
        let bare = (0..<choice.count).filter { choice[$0] < 0 }, tile = 4

        // Rangement : du plus haut au plus bas, par étagères. Rend la hauteur prise dans chaque page, petits carrés compris, et leur début.
        patches.sort { ($0.h, $0.w, $1.photo) > ($1.h, $1.w, $0.photo) }
        // Une photo prise de tout près est bien plus fine qu'il ne faut, et prendrait la place des autres : elle est réduite davantage.
        let coarsest = patches.reduce(Float.infinity) { min($0, $1.rate) }, parts = patches.map { powf(coarsest / $0.rate, 0.6) }
        func box(_ i: Int, _ side: Int, _ scale: Float) -> (w: Int, h: Int) {
            let k = min(1, scale * parts[i])
            return (min(side, Int((Float(patches[i].w) * k).rounded(.up)) + 4), min(side, Int((Float(patches[i].h) * k).rounded(.up)) + 4))
        }
        func lay(_ side: Int, _ scale: Float) -> (ends: [Int], bareAt: Int) {
            var shelves: [(page: Int, v: Int, tall: Int, used: Int)] = [], ends = [0]
            let boxes = patches.indices.map { box($0, side, scale) }
            for i in patches.indices.sorted(by: { (boxes[$0].h, boxes[$0].w, $1) > (boxes[$1].h, boxes[$1].w, $0) }) {
                let (w, h) = boxes[i]
                patches[i].scale = min(1, scale * parts[i])
                var spot = shelves.firstIndex { $0.used + w <= side && $0.tall >= h }
                if spot == nil {
                    if let p = ends.firstIndex(where: { $0 + h <= side }) { shelves.append((p, ends[p], h, 0)); ends[p] += h } else { shelves.append((ends.count, 0, h, 0)); ends.append(h) }
                    spot = shelves.count - 1
                }
                let k = spot!
                patches[i].page = shelves[k].page; patches[i].u = shelves[k].used; patches[i].v = shelves[k].v
                shelves[k].used += w
            }
            // Les petits carrés prennent la fin de la dernière page.
            let row = side / tile, rows = (bare.count + row - 1) / row * tile
            if ends[ends.count - 1] + rows > side { ends.append(0) }
            let at = ends[ends.count - 1]
            ends[ends.count - 1] += rows
            return (ends, at)
        }
        // Un petit scan tient dans une image plus petite ; un grand demande de réduire les photos.
        var side = side, scale = 1 / max(parts.min() ?? 1, 1e-3)
        let widest = patches.reduce(0) { max($0, $1.w, $1.h) } + 4
        while side > 512, side % 2 == 0, side / 2 >= widest, case let l = lay(side / 2, scale), l.ends.count == 1, l.ends[0] <= side / 2 { side /= 2 }
        // Inutile d'essayer de ranger ce qui dépasse déjà la place totale.
        while scale >= 0.02, patches.indices.reduce(0, { let b = box($1, side, scale); return $0 + b.w * b.h }) > most * side * side { scale *= 0.93 }
        var laid = lay(side, scale)
        while laid.ends.count > most, scale >= 0.02 { scale *= 0.93; laid = lay(side, scale) }
        let pages = laid.ends.count, bareAt = laid.bareAt, row = side / tile

        var out = Painting(), fixes: [[F3]] = [], places: [[Int32]] = []
        out.side = side
        var lists = [[UInt32]](repeating: [], count: pages)
        var local = [Int32](repeating: -1, count: n)
        let lights = levels(body, patches, mean)
        for (z, p) in patches.enumerated() {
            var verts: [Int32] = [], corner: [UInt32] = []
            let e = eyes[p.photo], first = UInt32(out.positions.count)
            for f in p.faces { for c in 0..<3 {
                let i = Int(body.triangles[Int(f) * 3 + c])
                if local[i] < 0 {
                    local[i] = Int32(verts.count); verts.append(Int32(i))
                    let s = e.see(body.positions[i])
                    out.positions.append(body.positions[i]); out.normals.append(body.normals[i])
                    out.spots.append(SIMD2(((s.x - Float(p.x) + 0.5) * p.scale + 2 + Float(p.u)) / Float(side), ((s.y - Float(p.y) + 0.5) * p.scale + 2 + Float(p.v)) / Float(side)))
                }
                corner.append(first + UInt32(local[i]))
            } }
            for i in verts { local[Int(i)] = -1 }
            fixes.append(lights[z]); places.append(verts)
            lists[p.page] += corner
        }
        for (k, f) in bare.enumerated() { for c in 0..<3 {
            let i = Int(body.triangles[f * 3 + c]), x = (k % row) * tile, y = bareAt + (k / row) * tile
            lists[pages - 1].append(UInt32(out.positions.count))
            out.positions.append(body.positions[i]); out.normals.append(body.normals[i])
            out.spots.append(SIMD2(Float(x) + (c == 1 ? 2.5 : 0.5), Float(y) + (c == 2 ? 2.5 : 0.5)) / Float(side))
        } }
        for l in lists { let a = out.triangles.count; out.triangles += l; out.pages.append(a..<out.triangles.count) }
        measure(body, choice, patches, &out)

        // Les pixels, une photo ouverte à la fois.
        var sheets = [[UInt8]](repeating: [UInt8](repeating: 128, count: side * side * 3), count: pages), marks = [[Bool]](repeating: [Bool](repeating: false, count: side * side), count: pages)
        for (k, list) in Dictionary(grouping: patches.indices, by: { patches[$0].photo }).sorted(by: { $0.key < $1.key }) {
            let rgb = try picture(k), w = photos[k].width, h = photos[k].height
            guard rgb.count == w * h * 3 else { continue }
            for q in list { fill(&sheets[patches[q].page], &marks[patches[q].page], side, patches[q], patches[q].scale, eyes[k], rgb, w, h, body, places[q], fixes[q]) }
        }
        // Aux frontières, l'autre photo revient en transparence : de moitié au bord, puis plus rien à trois centimètres.
        for (k, list) in Dictionary(grouping: seams(body, patches, choice, places, fixes), by: \.photo).sorted(by: { $0.key < $1.key }) {
            let rgb = try picture(k), w = photos[k].width, h = photos[k].height
            guard rgb.count == w * h * 3 else { continue }
            for q in list { let p = patches[q.patch]; blend(&sheets[p.page], side, p, p.scale, eyes[p.photo], eyes[k], rgb, w, h, body, q) }
        }
        for (k, f) in bare.enumerated() {
            let c = (0..<3).map { i -> F3 in let v = Int(body.triangles[f * 3 + i]), t = mean[v], o = body.colours[v]; return t.x.isFinite ? t : F3(Float(o.x), Float(o.y), Float(o.z)) }
            let x = (k % row) * tile, y = bareAt + (k / row) * tile
            for b in 0..<tile { for a in 0..<tile {
                let u = Float(a) / 2, v = Float(b) / 2, m = c[0] * (1 - u - v) + c[1] * u + c[2] * v, o = ((y + b) * side + x + a) * 3
                for z in 0..<3 { sheets[pages - 1][o + z] = UInt8(max(0, min(255, m[z]))) }
                marks[pages - 1][o / 3] = true
            } }
        }
        for i in 0..<pages { Self.spread(&sheets[i], marks[i], side); marks[i] = []; Self.sharpen(&sheets[i], side); try page(i, sheets[i]); sheets[i] = [] }
        return out
    }

    /// Confiance dans une photo qui montre ici une autre couleur que les autres. Jamais nulle : un triangle noté zéro partout
    /// donnait une division de zéro par zéro, et toutes les photos qui le montraient étaient perdues en entier.
    static func trust(_ odd: Float) -> Float { odd < 35 ? 1 : max(0.001, exp(-(odd - 35) * (odd - 35) / 900)) }
    /// Pour chaque triangle, la photo retenue, ou -1.
    /// Peu de photos, chacune sur une grande étendue : c'est ce qui évite les raccords.
    private func choose(_ body: Skin, _ mean: [F3]) -> [Int32] {
        let count = body.triangles.count / 3
        let seen: [[(Int32, Float, Float)]] = Self.gathered(photos.count) { [self] k in
            let e = eyes[k], p = photos[k], cw = p.width / Photo.cell
            var list: [(Int32, Float, Float)] = []
            depths[k].withUnsafeBufferPointer { d in
                for f in 0..<count {
                    let a = body.positions[Int(body.triangles[f * 3])], b = body.positions[Int(body.triangles[f * 3 + 1])], c = body.positions[Int(body.triangles[f * 3 + 2])]
                    let m = (a + b + c) / 3, r = e.o - m, n = crossed(b - a, c - a), far = length(r), cos = dotted(r, n) / max(1e-12, far * length(n))
                    guard cos > 0.08, far < 6 else { continue }
                    let s = (e.see(a), e.see(b), e.see(c)), sm = e.see(m)
                    guard isFramed(s.0, p), isFramed(s.1, p), isFramed(s.2, p), isClear(sm, k, d) else { continue }
                    // Vu de biais, ou au ras d'un autre objet : seulement là où aucune photo ne fait mieux.
                    let isPlain = cos > 0.2 && isSeen(s.0, k, d) && isSeen(s.1, k, d) && isSeen(s.2, k, d) && isSeen(sm, k, d)
                    // Pixels par mètre : au-delà d'un pixel par 0,7 mm, le téléphone n'a plus rien à montrer.
                    // Un passant, un reflet, un objet mal placé : cette photo contredit toutes les autres ici.
                    let usual = mean[Int(body.triangles[f * 3])], here = tone(k, s.0), odd = usual.x.isFinite && here.x.isFinite ? length(usual - here) : 0
                    list.append((Int32(f), min(1400, e.fx / far * cos.squareRoot()) * (isPlain ? 1 : 0.1) * Self.trust(odd), p.detail[Int(sm.y) / Photo.cell * cw + Int(sm.x) / Photo.cell] * e.gain.x))
                }
            }
            return list
        }
        // Une photo bougée montre moins de détails que les autres aux mêmes endroits : elle compte moins, tout entière.
        var detail = [Float](repeating: 0, count: count), votes = detail
        for l in seen { for (f, _, d) in l { detail[Int(f)] += d; votes[Int(f)] += 1 } }
        let marks: [[(Int32, Float)]] = seen.map { l in
            var own: Float = 0, usual: Float = 0
            for (f, _, d) in l where votes[Int(f)] >= 2 { own += d; usual += detail[Int(f)] / votes[Int(f)] }
            let clear = usual > 0 ? max(0.3, min(1.6, own / usual)) : 1
            return l.map { ($0.0, $0.1 * clear) }
        }
        var best = [Float](repeating: 0, count: count)
        for l in marks { for (f, s) in l where s > best[Int(f)] { best[Int(f)] = s } }
        let size = (0..<count).map { f -> Float in let a = body.positions[Int(body.triangles[f * 3])]; return length(crossed(body.positions[Int(body.triangles[f * 3 + 1])] - a, body.positions[Int(body.triangles[f * 3 + 2])] - a)) }
        // Photos presque aussi bonnes que la meilleure, à chaque endroit.
        let top = best, fit = marks.map { l in l.filter { $0.1 >= 0.6 * top[Int($0.0)] } }
        var choice = [Int32](repeating: -1, count: count), gains = fit.map { l in l.reduce(Float(0)) { $0 + size[Int($1.0)] * $1.1 / top[Int($1.0)] } }, open = Set(photos.indices)
        while let k = open.max(by: { gains[$0] < gains[$1] }), gains[k] > 0 {
            open.remove(k)
            for (f, _) in fit[k] where choice[Int(f)] < 0 { choice[Int(f)] = Int32(k) }
            // Les gains sont recomptés pour ce qui reste à couvrir.
            let left = Array(open).sorted(), known = choice
            let again: [Float] = Self.gathered(left.count) { i in fit[left[i]].reduce(Float(0)) { known[Int($1.0)] < 0 ? $0 + size[Int($1.0)] * $1.1 / top[Int($1.0)] : $0 } }
            for (i, j) in left.enumerated() { gains[j] = again[i] }
        }
        return settled(calmed(choice, body, fit), body, marks, top, size)
    }
    /// Triangles voisins de chaque triangle, ou -1.
    static func neighbours(_ t: [UInt32]) -> [Int32] {
        var edge: [UInt64: Int32] = [:], out = [Int32](repeating: -1, count: t.count)
        edge.reserveCapacity(t.count)
        for i in t.indices {
            let a = t[i], b = t[i % 3 == 2 ? i - 2 : i + 1], key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
            if let o = edge[key] { out[i] = o / 3; out[Int(o)] = Int32(i / 3) } else { edge[key] = Int32(i) }
        }
        return out
    }
    /// Un îlot perdu au milieu d'une autre photo la rejoint, si elle montre aussi cet endroit.
    private func calmed(_ c: [Int32], _ body: Skin, _ fit: [[(Int32, Float)]]) -> [Int32] {
        var choice = c
        let near = Self.neighbours(body.triangles)
        var allowed = [Set<Int32>](repeating: [], count: c.count)
        for (k, l) in fit.enumerated() { for (f, _) in l { allowed[Int(f)].insert(Int32(k)) } }
        for _ in 0..<4 {
            var changed = 0
            for f in choice.indices where choice[f] >= 0 {
                var votes: [Int32: Int] = [:]
                for e in 0..<3 where near[f * 3 + e] >= 0 { votes[choice[Int(near[f * 3 + e])], default: 0] += 1 }
                if let (k, v) = votes.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), v >= 2, k >= 0, k != choice[f], allowed[f].contains(k) { choice[f] = k; changed += 1 }
            }
            if changed == 0 { break }
        }
        return choice
    }
    /// Un éclat minuscule d'une autre photo se voit plus qu'un peu de netteté perdue : chaque petit morceau rejoint le voisin qui le montre aussi.
    /// Puis chaque frontière glisse là où les deux photos se ressemblent le plus.
    private func settled(_ c: [Int32], _ body: Skin, _ marks: [[(Int32, Float)]], _ top: [Float], _ size: [Float]) -> [Int32] {
        var choice = c
        let near = Self.neighbours(body.triangles), t = body.triangles
        // Pour chaque triangle, les photos qui le montrent, et leur valeur face à la meilleure.
        var start = [Int32](repeating: 0, count: c.count + 1)
        for l in marks { for (f, s) in l where s >= 0.18 * top[Int(f)] { start[Int(f) + 1] += 1 } }
        for i in 0..<c.count { start[i + 1] += start[i] }
        var next = start, seen = [(photo: Int32, worth: Float)](repeating: (0, 0), count: Int(start[c.count]))
        for (k, l) in marks.enumerated() { for (f, s) in l where s >= 0.18 * top[Int(f)] { seen[Int(next[Int(f)])] = (Int32(k), s / top[Int(f)]); next[Int(f)] += 1 } }
        func worth(_ f: Int, _ k: Int32) -> Float { for i in Int(start[f])..<Int(start[f + 1]) where seen[i].photo == k { return seen[i].worth }; return 0 }
        func edge(_ i: Int) -> Float { length(body.positions[Int(t[i])] - body.positions[Int(t[i % 3 == 2 ? i - 2 : i + 1])]) }

        // Du plus petit morceau au plus grand : 6 cm de côté d'abord, puis 12, puis 20.
        for least in [Float(0.0072), 0.029, 0.08] {
            for _ in 0..<3 {
                var done = [Bool](repeating: false, count: choice.count), moved = 0
                for f in choice.indices where choice[f] >= 0 && !done[f] {
                    let own = choice[f]
                    var faces = [f], i = 0, wide: Float = 0, sides: [Int32: Float] = [:]
                    done[f] = true
                    while i < faces.count {
                        let g = faces[i]
                        i += 1; wide += size[g]
                        for e in 0..<3 {
                            let o = Int(near[g * 3 + e])
                            guard o >= 0 else { continue }
                            if choice[o] == own { if !done[o] { done[o] = true; faces.append(o) } } else if choice[o] >= 0 { sides[choice[o], default: 0] += edge(g * 3 + e) }
                        }
                    }
                    guard wide < least, !sides.isEmpty else { continue }
                    // Le voisin au plus long bord commun, s'il montre presque tout le morceau.
                    var best: (Int32, Float)?
                    for (k, l) in sides {
                        var shown: Float = 0, good: Float = 0
                        for g in faces { let w = worth(g, k); if w > 0 { shown += size[g]; good += size[g] * w } }
                        guard shown > 0.8 * wide else { continue }
                        let score = l * (0.4 + good / wide)
                        if score > (best?.1 ?? 0) || (score == best?.1 && k < best!.0) { best = (k, score) }
                    }
                    guard let (k, _) = best else { continue }
                    for g in faces where worth(g, k) > 0 { choice[g] = k }
                    moved += 1
                }
                if moved == 0 { break }
            }
        }
        // Frontières : garder sa photo a un prix, montrer un saut de couleur ou un long bord aussi.
        var tint: [UInt64: F3] = [:]
        func colour(_ k: Int32, _ v: UInt32) -> F3 {
            let key = UInt64(k) << 32 | UInt64(v)
            if let c = tint[key] { return c }
            let c = tone(Int(k), eyes[Int(k)].see(body.positions[Int(v)]))
            tint[key] = c
            return c
        }
        for _ in 0..<6 {
            var moved = 0
            for f in choice.indices where choice[f] >= 0 {
                var near3: [(Int32, Int)] = [], others: [Int32] = [choice[f]]
                for e in 0..<3 { let o = Int(near[f * 3 + e]); if o >= 0, choice[o] >= 0 { near3.append((choice[o], f * 3 + e)); if !others.contains(choice[o]) { others.append(choice[o]) } } }
                guard others.count > 1 else { continue }
                let across = size[f].squareRoot()
                var best = choice[f], least = Float.infinity
                for k in others {
                    let w = worth(f, k)
                    guard w > 0 else { continue }
                    var cost = (1 - min(1, w)) * across * 1.2
                    for (o, i) in near3 where o != k {
                        let a = t[i], b = t[i % 3 == 2 ? i - 2 : i + 1], j = (length(colour(k, a) - colour(o, a)) + length(colour(k, b) - colour(o, b))) / 2
                        cost += edge(i) * (0.35 + (j.isFinite ? min(2, j / 30) : 1))
                    }
                    if cost < least - 1e-6 { least = cost; best = k }
                }
                if best != choice[f] { choice[f] = best; moved += 1 }
            }
            if moved * 2000 < choice.count { break }
        }
        return choice
    }
    /// Triangles voisins de la même photo, réunis.
    private func gather(_ body: Skin, _ choice: [Int32]) -> [Patch] {
        let near = Self.neighbours(body.triangles)
        var done = [Bool](repeating: false, count: choice.count), out: [Patch] = []
        for f in choice.indices where choice[f] >= 0 && !done[f] {
            var faces = [Int32(f)], next = 0
            done[f] = true
            while next < faces.count {
                let g = Int(faces[next])
                next += 1
                for e in 0..<3 { let o = Int(near[g * 3 + e]); if o >= 0, !done[o], choice[o] == choice[f] { done[o] = true; faces.append(Int32(o)) } }
            }
            let e = eyes[Int(choice[f])]
            var low = SIMD2<Float>(repeating: .infinity), high = -low, far: Float = 0
            for g in faces { for c in 0..<3 { let s = e.see(body.positions[Int(body.triangles[Int(g) * 3 + c])]), q = SIMD2(s.x, s.y); far += s.z; low = pointwiseMin(low, q); high = pointwiseMax(high, q) } }
            let x = Int(low.x), y = Int(low.y)
            out.append(Patch(photo: Int(choice[f]), faces: faces, x: x, y: y, w: Int(high.x) - x + 2, h: Int(high.y) - y + 2, rate: e.fx * Float(faces.count * 3) / max(far, 0.01)))
        }
        return out
    }

    // MARK: Teintes

    /// Couleur d'une photo autour d'un point, sur quelques centimètres, à la lumière commune.
    private func tone(_ k: Int, _ s: F3) -> F3 {
        let p = photos[k], w = p.width / Photo.shrink, h = p.height / Photo.shrink, x = Int(s.x) / Photo.shrink, y = Int(s.y) / Photo.shrink, r = max(2, min(12, Int(0.025 * eyes[k].fx / max(0.2, s.z)) / Photo.shrink)), hop = max(1, r / 3)
        var sum = F3.zero, n: Float = 0
        for v in stride(from: max(0, y - r), through: min(h - 1, y + r), by: hop) { for u in stride(from: max(0, x - r), through: min(w - 1, x + r), by: hop) {
            let i = (v * w + u) * 3
            sum += F3(Float(p.small[i]), Float(p.small[i + 1]), Float(p.small[i + 2])); n += 1
        } }
        return n > 0 ? sum / n * eyes[k].gain + eyes[k].lift : F3(repeating: .nan)
    }
    private func tones(_ body: Skin) -> [F3] {
        let parts: [[(Int32, F3, Float)]] = Self.gathered(photos.count) { [self] k in
            let e = eyes[k]
            return depths[k].withUnsafeBufferPointer { d in body.positions.indices.compactMap { i in
                let r = e.o - body.positions[i], l = length(r), c = dotted(r, body.normals[i]) / l, s = e.see(body.positions[i])
                return c > 0.15 && isSeen(s, k, d) ? (Int32(i), tone(k, s), c / max(0.25, l * l)) : nil
            } }
        }
        var sum = [F3](repeating: .zero, count: body.positions.count), n = [Float](repeating: 0, count: body.positions.count)
        for l in parts { for (i, c, w) in l where c.x.isFinite { sum[Int(i)] += c * w; n[Int(i)] += w } }
        // Deux fois, en écoutant moins les photos qui contredisent la moyenne.
        for _ in 0..<2 {
            let mean = sum.indices.map { n[$0] > 0 ? sum[$0] / n[$0] : .zero }
            sum = [F3](repeating: .zero, count: sum.count); n = [Float](repeating: 0, count: n.count)
            for l in parts { for (i, c, w) in l where c.x.isFinite { let e = length(c - mean[Int(i)]) / 25, t = w / (1 + e * e); sum[Int(i)] += c * t; n[Int(i)] += t } }
        }
        return sum.indices.map { n[$0] > 0 ? sum[$0] / n[$0] : F3(repeating: .nan) }
    }
    /// Correction de lumière de chaque sommet de chaque morceau, dans l'ordre où ses triangles le citent.
    /// Aux frontières, les deux photos doivent tomber d'accord ; à l'intérieur, la correction varie doucement, pour ne pas dessiner de taches (Lempitsky et Ivanov, 2007).
    private func levels(_ body: Skin, _ patches: [Patch], _ mean: [F3]) -> [[F3]] {
        var sizes: [Int] = [], nodes: [(vertex: Int32, photo: Int32)] = [], links: [(Int32, Int32, Float)] = [], local = [Int32](repeating: -1, count: body.positions.count), ofVertex = [[Int32]](repeating: [], count: body.positions.count)
        for p in patches {
            let first = nodes.count
            for f in p.faces {
                for c in 0..<3 { let i = Int(body.triangles[Int(f) * 3 + c]); if local[i] < 0 { local[i] = Int32(nodes.count); ofVertex[i].append(Int32(nodes.count)); nodes.append((Int32(i), Int32(p.photo))) } }
                for c in 0..<3 { links.append((local[Int(body.triangles[Int(f) * 3 + c])], local[Int(body.triangles[Int(f) * 3 + (c + 1) % 3])], 1)) }
            }
            for k in first..<nodes.count { local[Int(nodes[k].vertex)] = -1 }
            sizes.append(nodes.count - first)
        }
        let all = nodes, n = all.count
        guard n > 0 else { return sizes.map { _ in [] } }
        let own: [F3] = Self.gathered(n) { [self] i in tone(Int(all[i].photo), eyes[Int(all[i].photo)].see(body.positions[Int(all[i].vertex)])) }
        // Second membre et diagonale. Un rappel faible vers la moyenne de toutes les photos garde une lumière commune.
        var b = [F3](repeating: .zero, count: n), d = [Float](repeating: 1e-4, count: n)
        for i in 0..<n { let m = mean[Int(all[i].vertex)]; if m.x.isFinite, own[i].x.isFinite { let t = m - own[i], w = 0.06 / (1 + dotted(t, t) / 900); b[i] = t * w; d[i] += w } }
        let hold = d
        for l in ofVertex where l.count > 1 { for x in 0..<(l.count - 1) { for y in (x + 1)..<l.count {
            let i = Int(l[x]), j = Int(l[y]), gap = own[j] - own[i]
            guard gap.x.isFinite else { continue }
            // Un écart énorme vient d'un objet mal placé, pas de la lumière.
            let w = 8 / (1 + dotted(gap, gap) / 1600)
            links.append((l[x], l[y], w)); b[i] += gap * w; b[j] -= gap * w
        } } }
        for (i, j, w) in links { d[Int(i)] += w; d[Int(j)] += w }
        // Gradient conjugué, les trois couleurs à la fois.
        func product(_ x: [F3]) -> [F3] {
            var y = [F3](repeating: .zero, count: n)
            for i in 0..<n { y[i] = x[i] * hold[i] }
            for (i, j, w) in links { let t = (x[Int(i)] - x[Int(j)]) * w; y[Int(i)] += t; y[Int(j)] -= t }
            return y
        }
        func pair(_ x: [F3], _ y: [F3]) -> F3 { var s = V3.zero; for i in 0..<n { let t = x[i] * y[i]; s += V3(Double(t.x), Double(t.y), Double(t.z)) }; return F3(Float(s.x), Float(s.y), Float(s.z)) }
        func share(_ a: F3, _ b: F3) -> F3 { F3(b.x > 0 ? a.x / b.x : 0, b.y > 0 ? a.y / b.y : 0, b.z > 0 ? a.z / b.z : 0) }
        var x = [F3](repeating: .zero, count: n), r = b, z = r
        for i in 0..<n { z[i] = r[i] / d[i] }
        var q = z, rz = pair(r, z)
        let goal = rz * 1e-5
        for _ in 0..<150 where rz.x > goal.x || rz.y > goal.y || rz.z > goal.z {
            let a = product(q), k = share(rz, pair(q, a))
            for i in 0..<n { x[i] += q[i] * k; r[i] -= a[i] * k; z[i] = r[i] / d[i] }
            let next = pair(r, z), m = share(next, rz)
            for i in 0..<n { q[i] = z[i] + q[i] * m }
            rz = next
        }
        var out: [[F3]] = [], at = 0
        for s in sizes { out.append(x[at..<(at + s)].map { F3(max(-70, min(70, $0.x)), max(-70, min(70, $0.y)), max(-70, min(70, $0.z))) }); at += s }
        return out
    }

    // MARK: Pixels

    /// Les vides entre deux morceaux prennent la couleur voisine : vue de loin, une image réduite mélange les pixels proches, et du gris ferait des liserés.
    static func spread(_ sheet: inout [UInt8], _ marks: [Bool], _ side: Int) {
        var sizes = [side]
        while let s = sizes.last, s > 1, s % 2 == 0 { sizes.append(s / 2) }
        var colours: [[UInt8]] = [[]], known: [[Bool]] = [marks]
        for k in sizes.indices.dropFirst() {
            let s = sizes[k], t = sizes[k - 1]
            var c = [UInt8](repeating: 128, count: s * s * 3), m = [Bool](repeating: false, count: s * s)
            (k == 1 ? sheet : colours[k - 1]).withUnsafeBufferPointer { from in known[k - 1].withUnsafeBufferPointer { has in
                for y in 0..<s { for x in 0..<s {
                    var r = 0, g = 0, b = 0, n = 0
                    for i in [(2 * y) * t + 2 * x, (2 * y) * t + 2 * x + 1, (2 * y + 1) * t + 2 * x, (2 * y + 1) * t + 2 * x + 1] where has[i] { r += Int(from[i * 3]); g += Int(from[i * 3 + 1]); b += Int(from[i * 3 + 2]); n += 1 }
                    guard n > 0 else { continue }
                    let o = y * s + x
                    c[o * 3] = UInt8(r / n); c[o * 3 + 1] = UInt8(g / n); c[o * 3 + 2] = UInt8(b / n); m[o] = true
                } }
            } }
            colours.append(c); known.append(m)
        }
        for k in sizes.indices.dropFirst().reversed() {
            let s = sizes[k], t = sizes[k - 1], from = colours[k]
            func give(_ out: inout [UInt8]) {
                out.withUnsafeMutableBufferPointer { out in from.withUnsafeBufferPointer { from in known[k - 1].withUnsafeBufferPointer { has in
                    for y in 0..<t { for x in 0..<t where !has[y * t + x] { let o = (y * t + x) * 3, i = ((y / 2) * s + x / 2) * 3; out[o] = from[i]; out[o + 1] = from[i + 1]; out[o + 2] = from[i + 2] } }
                } } }
            }
            if k == 1 { give(&sheet) } else { give(&colours[k - 1]) }
        }
    }

    private func fill(_ sheet: inout [UInt8], _ marks: inout [Bool], _ side: Int, _ p: Patch, _ scale: Float, _ e: Eye, _ rgb: [UInt8], _ w: Int, _ h: Int, _ body: Skin, _ verts: [Int32], _ fix: [F3]) {
        var local: [Int32: Int] = [:]
        for (i, v) in verts.enumerated() { local[v] = i }
        let at = verts.map { v -> SIMD2<Float> in let s = e.see(body.positions[Int(v)]); return SIMD2((s.x - Float(p.x) + 0.5) * scale + 2, (s.y - Float(p.y) + 0.5) * scale + 2) }
        sheet.withUnsafeMutableBufferPointer { out in marks.withUnsafeMutableBufferPointer { marks in rgb.withUnsafeBufferPointer { rgb in
            for f in p.faces {
                let i = (0..<3).map { local[Int32(bitPattern: body.triangles[Int(f) * 3 + $0])]! }, a = at[i[0]], b = at[i[1]], c = at[i[2]]
                let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                guard abs(area) > 1e-6 else { continue }
                // Un peu plus large que le triangle : le lissage de l'écran déborde toujours.
                let x0 = max(0, Int(min(a.x, b.x, c.x) - 2)), x1 = min(side - 1 - p.u, Int(max(a.x, b.x, c.x) + 2)), y0 = max(0, Int(min(a.y, b.y, c.y) - 2)), y1 = min(side - 1 - p.v, Int(max(a.y, b.y, c.y) + 2))
                guard x0 <= x1, y0 <= y1 else { continue }
                let reach = abs(area), mu = 1.6 * length(F3(c.x - a.x, c.y - a.y, 0)) / reach, mv = 1.6 * length(F3(b.x - a.x, b.y - a.y, 0)) / reach, mw = 1.6 * length(F3(c.x - b.x, c.y - b.y, 0)) / reach
                for y in y0...y1 { for x in x0...x1 {
                    let px = Float(x) + 0.5, py = Float(y) + 0.5, u = ((px - a.x) * (c.y - a.y) - (py - a.y) * (c.x - a.x)) / area, v = ((b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) / area
                    guard u >= -mu, v >= -mv, u + v <= 1 + mw else { continue }
                    let q = max(0, min(1, u)), r = max(0, min(1 - q, v)), d = fix[i[0]] * (1 - q - r) + fix[i[1]] * q + fix[i[2]] * r
                    // Pixel de la photo, lissé entre ses quatre voisins.
                    let sx = max(0, min(Float(w) - 1.01, (px - 2) / scale + Float(p.x) - 0.5)), sy = max(0, min(Float(h) - 1.01, (py - 2) / scale + Float(p.y) - 0.5))
                    let ix = Int(sx), iy = Int(sy), fx = sx - Float(ix), fy = sy - Float(iy), s = (iy * w + ix) * 3, o = ((p.v + y) * side + p.u + x) * 3
                    for z in 0..<3 {
                        let top = Float(rgb[s + z]) * (1 - fx) + Float(rgb[s + 3 + z]) * fx, low = Float(rgb[s + w * 3 + z]) * (1 - fx) + Float(rgb[s + w * 3 + 3 + z]) * fx
                        out[o + z] = UInt8(max(0, min(255, (top * (1 - fy) + low * fy) * e.gain[z] + e.lift[z] + d[z] + 0.5)))
                    }
                    marks[o / 3] = true
                } }
            }
        } } }
    }

    /// Triangles d'un morceau proches d'une autre photo : leurs coins, la correction de teinte de cette photo, et les bords communs.
    private struct Seam { var patch: Int, photo: Int, faces: [(face: Int32, edges: [Edge])] }
    /// Un bord commun, et la correction de l'autre photo à ses deux bouts.
    private struct Edge { var a: F3, b: F3, fixA: F3, fixB: F3 }
    private static let fade: Float = 0.03
    private func seams(_ body: Skin, _ patches: [Patch], _ choice: [Int32], _ places: [[Int32]], _ fixes: [[F3]]) -> [Seam] {
        let near = Self.neighbours(body.triangles), t = body.triangles
        var home = [Int32](repeating: -1, count: choice.count)
        for (i, p) in patches.enumerated() { for f in p.faces { home[Int(f)] = Int32(i) } }
        let found = home, fix: [[Int32: F3]] = Self.gathered(patches.count) { i in Dictionary(uniqueKeysWithValues: zip(places[i], fixes[i])) }
        return Self.gathered(patches.count) { [self] i -> [Seam] in
            var close: [Int32: [Int32: [Edge]]] = [:]
            for f in patches[i].faces { for e in 0..<3 {
                let o = Int(near[Int(f) * 3 + e])
                guard o >= 0, choice[o] >= 0, choice[o] != choice[Int(f)] else { continue }
                let ia = Int32(t[Int(f) * 3 + e]), ib = Int32(t[Int(f) * 3 + (e + 1) % 3]), other = fix[Int(found[o])]
                guard let fa = other[ia], let fb = other[ib] else { continue }
                let a = body.positions[Int(ia)], b = body.positions[Int(ib)], edge = Edge(a: a, b: b, fixA: fa, fixB: fb)
                // De proche en proche, tant que le bord est à moins de trois centimètres.
                var list = [f], next = 0
                while next < list.count, list.count < 200 {
                    let g = list[next]
                    next += 1
                    close[choice[o], default: [:]][g, default: []].append(edge)
                    for c in 0..<3 {
                        let q = near[Int(g) * 3 + c]
                        guard q >= 0, found[Int(q)] == Int32(i), !list.contains(q) else { continue }
                        let v = (0..<3).map { body.positions[Int(t[Int(q) * 3 + $0])] }
                        if Self.distance(v[0], a, b) < Self.fade || Self.distance(v[1], a, b) < Self.fade || Self.distance(v[2], a, b) < Self.fade || Self.distance((a + b) / 2, v[0], v[1]) < Self.fade || Self.distance((a + b) / 2, v[1], v[2]) < Self.fade || Self.distance((a + b) / 2, v[2], v[0]) < Self.fade { list.append(q) }
                    }
                }
            } }
            return close.sorted { $0.key < $1.key }.compactMap { k, list in
                let k = Int(k), e = eyes[k]
                let faces = depths[k].withUnsafeBufferPointer { d in
                    list.sorted { $0.key < $1.key }.compactMap { f, edges -> (face: Int32, edges: [Edge])? in
                        let v = (0..<3).map { Int(t[Int(f) * 3 + $0]) }, s = v.map { e.see(body.positions[$0]) }
                        guard s.allSatisfy({ isFramed($0, photos[k]) && isClear($0, k, d) }) else { return nil }
                        return (f, edges)
                    }
                }
                return faces.isEmpty ? nil : Seam(patch: i, photo: k, faces: faces)
            }
        }.flatMap { $0 }
    }
    @inline(__always) private static func distance(_ p: F3, _ a: F3, _ b: F3) -> Float {
        let d = b - a, l = dotted(d, d), k = l > 0 ? max(0, min(1, dotted(p - a, d) / l)) : 0
        return length(p - a - d * k)
    }
    /// `e` : l'appareil du morceau ; `o` : celui de la photo qui se fond dedans.
    private func blend(_ sheet: inout [UInt8], _ side: Int, _ p: Patch, _ scale: Float, _ e: Eye, _ o: Eye, _ rgb: [UInt8], _ w: Int, _ h: Int, _ body: Skin, _ seam: Seam) {
        sheet.withUnsafeMutableBufferPointer { out in rgb.withUnsafeBufferPointer { rgb in
            for f in seam.faces {
                let v = (0..<3).map { body.positions[Int(body.triangles[Int(f.face) * 3 + $0])] }, s = v.map { e.see($0) }
                let q = s.map { SIMD2<Float>(($0.x - Float(p.x) + 0.5) * scale + 2, ($0.y - Float(p.y) + 0.5) * scale + 2) }, a = q[0], b = q[1], c = q[2]
                let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                guard abs(area) > 1e-6 else { continue }
                let x0 = max(0, Int(min(a.x, b.x, c.x))), x1 = min(side - 1 - p.u, Int(max(a.x, b.x, c.x))), y0 = max(0, Int(min(a.y, b.y, c.y))), y1 = min(side - 1 - p.v, Int(max(a.y, b.y, c.y)))
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 { for x in x0...x1 {
                    let px = Float(x) + 0.5, py = Float(y) + 0.5, u = ((px - a.x) * (c.y - a.y) - (py - a.y) * (c.x - a.x)) / area, r = ((b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) / area
                    guard u >= 0, r >= 0, u + r < 1 else { continue }
                    // Le point de la surface sous ce pixel : une photo oblique avance moins vite au loin.
                    let k0 = (1 - u - r) / s[0].z, k1 = u / s[1].z, k2 = r / s[2].z, all = k0 + k1 + k2, m = (v[0] * k0 + v[1] * k1 + v[2] * k2) / all
                    var gap = Float.infinity, fix = F3.zero
                    for g in f.edges {
                        let along = g.b - g.a, l = dotted(along, along), at = l > 0 ? max(0, min(1, dotted(m - g.a, along) / l)) : 0, far = length(m - g.a - along * at)
                        if far < gap { gap = far; fix = g.fixA * (1 - at) + g.fixB * at }
                    }
                    guard gap < Self.fade else { continue }
                    let z = 1 - gap / Self.fade, part = 0.5 * z * z * (3 - 2 * z), t = o.see(m)
                    let sx = max(0, min(Float(w) - 1.01, t.x)), sy = max(0, min(Float(h) - 1.01, t.y)), ix = Int(sx), iy = Int(sy), fx = sx - Float(ix), fy = sy - Float(iy), i = (iy * w + ix) * 3, n = ((p.v + y) * side + p.u + x) * 3
                    for c in 0..<3 {
                        let top = Float(rgb[i + c]) * (1 - fx) + Float(rgb[i + 3 + c]) * fx, low = Float(rgb[i + w * 3 + c]) * (1 - fx) + Float(rgb[i + w * 3 + 3 + c]) * fx
                        let new = (top * (1 - fy) + low * fy) * o.gain[c] + o.lift[c] + fix[c], old = Float(out[n + c])
                        out[n + c] = UInt8(max(0, min(255, old + (new - old) * part + 0.5)))
                    }
                } }
            }
        } }
    }

    private func measure(_ body: Skin, _ choice: [Int32], _ patches: [Patch], _ out: inout Painting) {
        var scales = [Float](repeating: 1, count: choice.count)
        for p in patches { for f in p.faces { scales[Int(f)] = p.scale } }
        var all = 0.0, seen = 0.0, grain = 0.0
        for f in choice.indices {
            let a = body.positions[Int(body.triangles[f * 3])], b = body.positions[Int(body.triangles[f * 3 + 1])], c = body.positions[Int(body.triangles[f * 3 + 2])], s = Double(length(crossed(b - a, c - a)))
            all += s
            if choice[f] >= 0 { let e = eyes[Int(choice[f])]; seen += s; grain += s * Double(length(e.o - (a + b + c) / 3) / e.fx / scales[f]) * 1000 }
        }
        out.covered = all > 0 ? seen / all : 0; out.grain = seen > 0 ? grain / seen : 0
    }
}
