import Dispatch
import Foundation

/// Image de profondeur du LiDAR et photo prise au même instant.
public struct DepthFrame: Sendable {
    public var camera: DepthCamera, width: Int, height: Int
    /// Mètres le long de l'axe optique ; confiance d'ARKit, de 0 à 2.
    public var depth: [Float], confidence: [UInt8]
    /// Rouge, vert, bleu, ligne par ligne. Même cadrage que la profondeur, à sa propre taille.
    public var colour: [UInt8], colourWidth: Int, colourHeight: Int
    /// Part de cette image dans la moyenne : moins si le téléphone tournait vite.
    public var weight: Float = 1
    public init(camera: DepthCamera, width: Int, height: Int, depth: [Float], confidence: [UInt8], colour: [UInt8] = [], colourWidth: Int = 0, colourHeight: Int = 0) {
        self.camera = camera; self.width = width; self.height = height; self.depth = depth; self.confidence = confidence
        self.colour = colour; self.colourWidth = colourWidth; self.colourHeight = colourHeight
    }
}

/// Volume qui accumule les images : chaque petit cube retient sa distance à la surface, moyennée sur toutes les vues.
/// Seuls les blocs proches d'une surface existent. À n'utiliser que depuis une file à la fois.
public final class Volume: @unchecked Sendable {
    struct Voxel { var distance: Int16 = 0, weight: UInt16 = 0, r: UInt16 = 0, g: UInt16 = 0, b: UInt16 = 0, tint: UInt16 = 0 }
    struct Key: Hashable { var x: Int32, y: Int32, z: Int32 }
    static let side = 8, cells = 512
    /// Au-delà, les nouvelles images continuent de compter : un objet déplacé finit par disparaître.
    private static let cap: Float = 4000, scale: Float = 100

    /// Taille d'un cube, et épaisseur où une image compte de part et d'autre de la surface.
    public let voxel: Float, band: Float
    public let reach: Float
    /// Blocs au maximum : au-delà, plus rien de nouveau n'est ajouté.
    public let limit: Int
    private(set) var index: [Key: Int32] = [:], keys: [Key] = [], blocks: [UnsafeMutablePointer<Voxel>] = []
    private var changed: Set<Int32> = []
    public private(set) var frames = 0

    /// `voxel` : 1 cm pour une pièce ou un objet, 2 cm pour un logement.
    public init(voxel: Float = 0.01, reach: Float = 4.5, limit: Int = 250_000) {
        // Un objet se scanne de près, où le LiDAR hésite moins : une bande plus mince garde les parois fines.
        self.voxel = voxel; band = max(voxel < 0.008 ? 0.015 : 0.03, voxel * 3); self.reach = reach; self.limit = limit
    }
    deinit { for b in blocks { b.deallocate() } }
    public var isFull: Bool { blocks.count >= limit }
    /// Mémoire occupée, en octets.
    public var footprint: Int { blocks.count * Self.cells * MemoryLayout<Voxel>.stride }

    /// Nouveau bloc vide. Rien si la place existe déjà ou si le volume est plein.
    @discardableResult func insert(_ k: Key) -> UnsafeMutablePointer<Voxel>? {
        guard blocks.count < limit, index[k] == nil else { return nil }
        index[k] = Int32(blocks.count)
        let b = UnsafeMutablePointer<Voxel>.allocate(capacity: Self.cells)
        b.initialize(repeating: Voxel(), count: Self.cells)
        blocks.append(b); keys.append(k)
        return b
    }
    /// Volume relu d'un fichier : tout est à redessiner.
    func resume(after n: Int) { frames = n; changed = Set(blocks.indices.map { Int32($0) }) }

    // MARK: Ajout d'une image

    /// Pour chaque pixel : de combien une distance le long de l'axe se réduit en distance à la surface. Nul : pixel écarté.
    static func slants(_ f: DepthFrame, reach: Float) -> [Float] {
        let w = f.width, h = f.height, fx = Float(f.camera.fx), fy = Float(f.camera.fy), cx = Float(f.camera.cx), cy = Float(f.camera.cy)
        var out = [Float](repeating: 0, count: w * h)
        guard w > 4, h > 4 else { return out }
        f.depth.withUnsafeBufferPointer { d in f.confidence.withUnsafeBufferPointer { c in
            for v in 2..<(h - 2) { for u in 2..<(w - 2) {
                let i = v * w + u, z = d[i]
                guard z > 0.15, z < reach, c[i] >= 1 else { continue }
                let l = d[i - 2], r = d[i + 2], t = d[i - 2 * w], b = d[i + 2 * w], jump = 0.12 * z
                // Au bord d'un objet, le LiDAR invente des points entre lui et le fond.
                guard abs(l - z) < jump, abs(r - z) < jump, abs(t - z) < jump, abs(b - z) < jump else { continue }
                let x = (Float(u) - cx) / fx, y = (Float(v) - cy) / fy, du = 2 / fx, dv = 2 / fy
                let across = F3((x + du) * r - (x - du) * l, y * (r - l), r - l), down = F3(x * (b - t), (y + dv) * b - (y - dv) * t, b - t)
                let n = crossed(across, down), size = length(n), ray = F3(x, y, 1)
                guard size > 1e-12 else { continue }
                let slant = abs(dotted(n, ray)) / size
                if slant > 0.15 * length(ray) { out[i] = slant }
            } }
        } }
        return out
    }

    public func add(_ f: DepthFrame) {
        guard f.depth.count == f.width * f.height, f.confidence.count == f.depth.count else { return }
        frames += 1
        let slant = Self.slants(f, reach: reach)
        func single(_ p: V3) -> F3 { F3(Float(p.x), Float(p.y), Float(p.z)) }
        let pose = f.camera.pose, X = single(pose.x), Y = single(pose.y), Z = single(pose.z), O = single(pose.center)
        let fx = Float(f.camera.fx), fy = Float(f.camera.fy), cx = Float(f.camera.cx), cy = Float(f.camera.cy), size = voxel * Float(Self.side)

        // Blocs traversés par la surface vue.
        var last = Key(x: .max, y: 0, z: 0)
        for v in stride(from: 2, to: f.height - 2, by: 2) { for u in stride(from: 2, to: f.width - 2, by: 2) {
            let i = v * f.width + u
            guard slant[i] > 0 else { continue }
            let z = f.depth[i], ray = X * ((Float(u) - cx) / fx) - Y * ((Float(v) - cy) / fy) - Z
            for s in [-band, 0, band] {
                let p = (O + ray * (z + s)) / size, k = Key(x: Int32(p.x.rounded(.down)), y: Int32(p.y.rounded(.down)), z: Int32(p.z.rounded(.down)))
                if k == last { continue }
                last = k
                if index[k] == nil { insert(k) }
            }
        } }

        // Tous les blocs dans le champ, même ceux devant la surface : ce qui a bougé s'efface.
        let half = size / 2, radius = size * 0.87, w = Float(f.width), h = Float(f.height)
        var seen: [Int32] = []
        for (i, k) in keys.enumerated() {
            let c = F3(Float(k.x), Float(k.y), Float(k.z)) * size + F3(repeating: half) - O, z = -dotted(c, Z)
            guard z > -radius, z < reach + radius else { continue }
            let near = max(z, 0.05), x = dotted(c, X) * fx / near, y = -dotted(c, Y) * fy / near, r = radius * max(fx, fy) / near
            if x + cx > -r, x + cx < w + r, y + cy > -r, y + cy < h + r { seen.append(Int32(i)) }
        }
        let job = Job(volume: self, frame: f, slant: slant, x: X, y: Y, z: Z, origin: O), n = seen.count, lot = 64
        let touched = UnsafeMutablePointer<Bool>.allocate(capacity: max(n, 1))
        touched.initialize(repeating: false, count: max(n, 1))
        defer { touched.deallocate() }
        nonisolated(unsafe) let marks = touched
        seen.withUnsafeBufferPointer { s in
            nonisolated(unsafe) let s = s
            DispatchQueue.concurrentPerform(iterations: (n + lot - 1) / lot) { part in
                for j in (part * lot)..<min(n, (part + 1) * lot) { marks[j] = job.update(self.blocks[Int(s[j])], self.keys[Int(s[j])]) }
            }
        }
        for j in 0..<n where touched[j] { changed.insert(seen[j]) }
    }

    private struct Job: @unchecked Sendable {
        let volume: Volume, frame: DepthFrame, slant: [Float], x: F3, y: F3, z: F3, origin: F3

        /// Vrai si la surface de ce bloc a pu changer.
        func update(_ block: UnsafeMutablePointer<Voxel>, _ k: Key) -> Bool {
            let s = volume.voxel, band = volume.band, side = Volume.side, w = frame.width, h = frame.height
            let fx = Float(frame.camera.fx), fy = Float(frame.camera.fy), cx = Float(frame.camera.cx), cy = Float(frame.camera.cy)
            let first = (F3(Float(k.x), Float(k.y), Float(k.z)) * Float(side) + F3(repeating: 0.5)) * s - origin
            // Repère de l'appareil : droite, bas, devant.
            func turned(_ p: F3) -> F3 { F3(dotted(p, x), -dotted(p, y), -dotted(p, z)) }
            let a = turned(first), dx = turned(F3(s, 0, 0)), dy = turned(F3(0, s, 0)), dz = turned(F3(0, 0, s))
            let hasColour = frame.colour.count == frame.colourWidth * frame.colourHeight * 3 && !frame.colour.isEmpty
            let tx = Float(frame.colourWidth) / Float(w), ty = Float(frame.colourHeight) / Float(h)
            var isTouched = false
            frame.depth.withUnsafeBufferPointer { depth in frame.confidence.withUnsafeBufferPointer { trust in slant.withUnsafeBufferPointer { slant in frame.colour.withUnsafeBufferPointer { colour in
                var i = 0
                for iz in 0..<side { for iy in 0..<side {
                    var p = a + dz * Float(iz) + dy * Float(iy)
                    for _ in 0..<side {
                        defer { p += dx; i += 1 }
                        guard p.z > 0.1 else { continue }
                        let u = p.x / p.z * fx + cx, v = p.y / p.z * fy + cy
                        guard u >= 1, v >= 1, u < Float(w - 2), v < Float(h - 2) else { continue }
                        let nu = Int(u + 0.5), nv = Int(v + 0.5), n = nv * w + nu, tilt = slant[n]
                        guard tilt > 0 else { continue }
                        var d = depth[n]
                        // Entre quatre pixels de la même surface : la valeur exacte à cet endroit.
                        let u0 = Int(u), v0 = Int(v), m = v0 * w + u0, q = (depth[m], depth[m + 1], depth[m + w], depth[m + w + 1])
                        if max(abs(q.0 - d), abs(q.1 - d), abs(q.2 - d), abs(q.3 - d)) < 0.03 * d {
                            let fu = u - Float(u0), fv = v - Float(v0)
                            d = (q.0 * (1 - fu) + q.1 * fu) * (1 - fv) + (q.2 * (1 - fu) + q.3 * fu) * fv
                        }
                        let gap = (d - p.z) * tilt
                        guard gap > -band else { continue }
                        let e = block + i
                        // Devant la surface : rien à créer, mais ce qui s'y trouvait à tort s'efface.
                        if gap > band, e.pointee.weight == 0 { continue }
                        // De près, de face et sûr : compte plus. Derrière la surface : de moins en moins.
                        var weight = frame.weight * min(tilt, 1) * (trust[n] >= 2 ? 1 : 0.2) / max(d * d, 0.25)
                        if gap < 0 { weight *= 1 + gap / band }
                        if gap > band { weight *= 0.5 }
                        let add = weight * Volume.scale, old = Float(e.pointee.weight), t = min(1, max(-1, gap / band)) * 32_000
                        guard add >= 0.5 else { continue }
                        let total = old + add
                        e.pointee.distance = Int16((Float(e.pointee.distance) * (old / total) + t * (add / total)).rounded())
                        e.pointee.weight = UInt16(min(total, Volume.cap))
                        isTouched = true
                        guard hasColour, abs(gap) < s * 1.8 else { continue }
                        let c = (min(frame.colourHeight - 1, Int((v + 0.5) * ty)) * frame.colourWidth + min(frame.colourWidth - 1, Int((u + 0.5) * tx))) * 3
                        let known = Float(e.pointee.tint), share = add / (known + add)
                        func mix(_ o: UInt16, _ k: Int) -> UInt16 { UInt16(max(0, min(65_535, (Float(o) + (Float(colour[c + k]) * 257 - Float(o)) * share).rounded()))) }
                        e.pointee.r = mix(e.pointee.r, 0); e.pointee.g = mix(e.pointee.g, 1); e.pointee.b = mix(e.pointee.b, 2)
                        e.pointee.tint = UInt16(min(known + add, Volume.cap))
                    }
                } }
            } } } }
            return isTouched
        }
    }

    // MARK: Surface

    /// Surface de tout le volume.
    public func skin() -> Skin { skin(Array(keys.indices)) }
    /// `least` : poids à partir duquel un endroit compte comme vu. Plus bas que d'habitude, la surface à peine entrevue apparaît aussi.
    func skin(least: UInt16) -> Skin { skin(Array(keys.indices), least: least) }

    /// Un sommet par petite cellule que la surface traverse, au milieu des points où elle coupe ses arêtes ; un carré par arête coupée.
    func skin(_ parts: [Int], least minimum: UInt16 = 40) -> Skin {
        let side = Self.side
        var out = Skin(), place: [Key: Int32] = [:]
        place.reserveCapacity(parts.count * 64)
        // Échantillons d'un bloc et de ses voisins, de -1 à 8 dans chaque sens.
        let wide = side + 2, count = wide * wide * wide
        var grid = [Voxel](repeating: Voxel(), count: count), table = [Int32](repeating: -1, count: 27)
        func at(_ x: Int, _ y: Int, _ z: Int) -> Int { ((z + 1) * wide + y + 1) * wide + x + 1 }

        for part in parts {
            let k = keys[part]
            for z in 0..<3 { for y in 0..<3 { for x in 0..<3 { table[(z * 3 + y) * 3 + x] = index[Key(x: k.x + Int32(x) - 1, y: k.y + Int32(y) - 1, z: k.z + Int32(z) - 1)] ?? -1 } } }
            for z in -1...side { for y in -1...side { for x in -1...side {
                let b = ((z < 0 ? 0 : z < side ? 1 : 2) * 3 + (y < 0 ? 0 : y < side ? 1 : 2)) * 3 + (x < 0 ? 0 : x < side ? 1 : 2), i = table[b]
                grid[at(x, y, z)] = i < 0 ? Voxel() : blocks[Int(i)][(((z + side) % side) * side + (y + side) % side) * side + (x + side) % side]
            } } }
            /// Sommet de la cellule dont le premier coin est ici, ou -1 si un de ses coins n'a jamais été vu.
            func vertex(_ x: Int, _ y: Int, _ z: Int) -> Int32 {
                let key = Key(x: k.x * Int32(side) + Int32(x), y: k.y * Int32(side) + Int32(y), z: k.z * Int32(side) + Int32(z))
                if let i = place[key] { return i }
                var d = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0)), colour = F3.zero, sum: Float = 0, weight: Float = 0
                var isSeen = true
                withUnsafeMutableBytes(of: &d) { raw in
                    let d = raw.bindMemory(to: Float.self)
                    for c in 0..<8 {
                        let v = grid[at(x + (c & 1), y + (c >> 1 & 1), z + (c >> 2))]
                        guard v.weight >= minimum else { isSeen = false; return }
                        d[c] = Float(v.distance); weight += Float(v.weight) / 8
                        // Le coin le plus proche de la surface a la couleur la plus juste.
                        if v.tint > 0 { let near = 1 / (abs(d[c]) + 500); colour += F3(Float(v.r), Float(v.g), Float(v.b)) * near; sum += near }
                    }
                }
                guard isSeen else { place[key] = -1; return -1 }
                var p = F3.zero, n: Float = 0, g = F3.zero
                withUnsafeBytes(of: &d) { raw in
                    let d = raw.bindMemory(to: Float.self)
                    for c in 0..<8 { for axis in 0..<3 where c >> axis & 1 == 0 {
                        let a = d[c], b = d[c | 1 << axis]
                        g[axis] += b - a
                        guard (a < 0) != (b < 0) else { continue }
                        var q = F3(Float(c & 1), Float(c >> 1 & 1), Float(c >> 2))
                        q[axis] = a / (a - b)
                        p += q; n += 1
                    } }
                }
                guard n > 0 else { place[key] = -1; return -1 }
                let i = Int32(out.positions.count), l = length(g)
                out.positions.append((F3(Float(key.x), Float(key.y), Float(key.z)) + p / n + F3(repeating: 0.5)) * voxel)
                out.normals.append(l > 0 ? g / l : F3(0, 1, 0))
                func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(255, (v / 257).rounded()))) }
                let quality = byte((weight - 40) / 360 * 65_535)
                out.colours.append(sum > 0 ? SIMD4(byte(colour.x / sum), byte(colour.y / sum), byte(colour.z / sum), quality) : SIMD4(150, 150, 150, quality))
                place[key] = i
                return i
            }
            for z in 0..<side { for y in 0..<side { for x in 0..<side {
                let a = grid[at(x, y, z)]
                guard a.weight >= minimum else { continue }
                for axis in 0..<3 {
                    let b = grid[at(x + (axis == 0 ? 1 : 0), y + (axis == 1 ? 1 : 0), z + (axis == 2 ? 1 : 0))]
                    guard b.weight >= minimum, (a.distance < 0) != (b.distance < 0) else { continue }
                    let q: (Int32, Int32, Int32, Int32) = switch axis {
                    case 0: (vertex(x, y - 1, z - 1), vertex(x, y, z - 1), vertex(x, y, z), vertex(x, y - 1, z))
                    case 1: (vertex(x - 1, y, z - 1), vertex(x - 1, y, z), vertex(x, y, z), vertex(x, y, z - 1))
                    default: (vertex(x - 1, y - 1, z), vertex(x, y - 1, z), vertex(x, y, z), vertex(x - 1, y, z))
                    }
                    guard min(q.0, q.1, q.2, q.3) >= 0 else { continue }
                    // La face visible tourne le dos à la matière.
                    let t = a.distance < 0 ? [q.0, q.1, q.2, q.0, q.2, q.3] : [q.0, q.2, q.1, q.0, q.3, q.2]
                    out.triangles.append(contentsOf: t.map { UInt32($0) })
                }
            } } }
        }
        return out
    }

    // MARK: Aperçu en direct

    /// Morceaux de surface qui ont changé depuis le dernier appel, par région de 4 blocs de côté.
    public func updates() -> [(region: SIMD3<Int32>, skin: Skin)] {
        func region(_ k: Key) -> SIMD3<Int32> { SIMD3(k.x >> 2, k.y >> 2, k.z >> 2) }
        let regions = Set(changed.map { region(keys[Int($0)]) })
        changed = []
        guard !regions.isEmpty else { return [] }
        var parts: [SIMD3<Int32>: [Int]] = [:]
        for r in regions { for z in 0..<4 { for y in 0..<4 { for x in 0..<4 {
            if let i = index[Key(x: r.x * 4 + Int32(x), y: r.y * 4 + Int32(y), z: r.z * 4 + Int32(z))] { parts[r, default: []].append(Int(i)) }
        } } } }
        let list = Array(parts), n = list.count
        // Régions indépendantes : autant de cœurs que possible.
        let out = UnsafeMutablePointer<Skin>.allocate(capacity: n)
        out.initialize(repeating: Skin(), count: n)
        defer { out.deinitialize(count: n); out.deallocate() }
        nonisolated(unsafe) let slots = out
        DispatchQueue.concurrentPerform(iterations: n) { slots[$0] = self.skin(list[$0].value) }
        return (0..<n).map { (list[$0].key, out[$0]) }
    }
}
