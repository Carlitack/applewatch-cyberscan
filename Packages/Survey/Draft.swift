import Dispatch
import Foundation

// Un scan qui se protège et se reprend : le volume s'écrit pendant la capture, puis se relit pour continuer au même endroit.

extension Volume {
    public enum FileError: LocalizedError { case unreadable; public var errorDescription: String? { "Le brouillon de ce scan est illisible." } }
    private static let mark: [UInt8] = Array("CWVOL1\n\0".utf8), last: [UInt8] = Array("FIN\n".utf8)
    /// En-tête : marque, taille d'un cube, portée, images, blocs.
    private static let header = 24, corner = 12, mask = 64

    /// Écrit le volume morceau par morceau, sans le doubler en mémoire. Le fichier précédent n'est remplacé que par un fichier entier.
    public func write(to url: URL) throws {
        let fresh = url.appendingPathExtension("neuf")
        guard FileManager.default.createFile(atPath: fresh.path, contents: nil, attributes: Self.protection) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let file = try FileHandle(forWritingTo: fresh)
            defer { try? file.close() }
            var head = Data(Self.mark)
            for v in [voxel.bitPattern, reach.bitPattern, UInt32(frames), UInt32(blocks.count)] { withUnsafeBytes(of: v.littleEndian) { head.append(contentsOf: $0) } }
            try file.write(contentsOf: head)
            let lot = 256, turn = 32
            for start in stride(from: 0, to: blocks.count, by: lot * turn) {
                let n = min(turn, (blocks.count - start + lot - 1) / lot), parts = UnsafeMutablePointer<Data>.allocate(capacity: n)
                parts.initialize(repeating: Data(), count: n)
                defer { parts.deinitialize(count: n); parts.deallocate() }
                nonisolated(unsafe) let slots = parts
                DispatchQueue.concurrentPerform(iterations: n) { slots[$0] = self.packed(from: start + $0 * lot, to: min(self.blocks.count, start + ($0 + 1) * lot)) }
                for i in 0..<n { try file.write(contentsOf: parts[i]) }
            }
            try file.write(contentsOf: Data(Self.last))
        } catch { try? FileManager.default.removeItem(at: fresh); throw error }
        // Remplacement en une fois : une coupure laisse l'ancien ou le nouveau, jamais un mélange.
        guard rename(fresh.path, url.path) == 0 else { try? FileManager.default.removeItem(at: fresh); throw CocoaError(.fileWriteUnknown) }
    }
    private static var protection: [FileAttributeKey: Any]? {
        #if canImport(Darwin)
        [.protectionKey: FileProtectionType.complete]
        #else
        nil
        #endif
    }

    /// Un bloc : sa place, quels cubes sont connus et lesquels ont une couleur, puis distance et poids, puis couleur sur huit bits.
    private func packed(from a: Int, to b: Int) -> Data {
        var out = [UInt8]()
        out.reserveCapacity((b - a) * 2600)
        for i in a..<b {
            withUnsafeBytes(of: keys[i]) { out.append(contentsOf: $0) }
            let at = out.count, e = blocks[i]
            out.append(contentsOf: repeatElement(0, count: Self.mask * 2))
            for c in 0..<Self.cells where e[c].weight > 0 {
                out[at + c >> 3] |= 1 << UInt8(c & 7)
                if e[c].tint > 0 { out[at + Self.mask + c >> 3] |= 1 << UInt8(c & 7) }
                let d = UInt16(bitPattern: e[c].distance), w = e[c].weight
                out.append(UInt8(truncatingIfNeeded: d)); out.append(UInt8(truncatingIfNeeded: d >> 8)); out.append(UInt8(truncatingIfNeeded: w)); out.append(UInt8(truncatingIfNeeded: w >> 8))
            }
            for c in 0..<Self.cells where e[c].weight > 0 && e[c].tint > 0 {
                func byte(_ v: UInt16) -> UInt8 { UInt8((Int(v) + 128) / 257) }
                out.append(byte(e[c].r)); out.append(byte(e[c].g)); out.append(byte(e[c].b)); out.append(UInt8(max(1, min(255, (Int(e[c].tint) + 8) / 16))))
            }
        }
        return Data(out)
    }

    /// Relit un volume pour le continuer. Toute sa surface compte comme nouvelle pour l'aperçu.
    public convenience init(contentsOf url: URL) throws {
        let d = try Data(contentsOf: url, options: .mappedIfSafe), start = d.startIndex
        guard d.count >= Self.header + Self.last.count, d.prefix(8).elementsEqual(Self.mark), d.suffix(4).elementsEqual(Self.last) else { throw FileError.unreadable }
        func word(_ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(d[start + i + $1]) << UInt32(8 * $1) } }
        let size = Float(bitPattern: word(8)), far = Float(bitPattern: word(12)), count = Int(word(20))
        guard size > 0.001, size < 1, far > 0.1, far < 100, count <= 2_000_000 else { throw FileError.unreadable }
        self.init(voxel: size, reach: far)
        try d.withUnsafeBytes { try restore($0, count: count, frames: Int(word(16))) }
    }
    private func restore(_ raw: UnsafeRawBufferPointer, count: Int, frames n: Int) throws {
        var at = Self.header
        let end = raw.count - Self.last.count
        for _ in 0..<count {
            guard end - at >= Self.corner + Self.mask * 2 else { throw FileError.unreadable }
            let k = raw.loadUnaligned(fromByteOffset: at, as: Key.self), known = at + Self.corner, tinted = known + Self.mask
            at = tinted + Self.mask
            func isOn(_ m: Int, _ c: Int) -> Bool { raw[m + c >> 3] >> UInt8(c & 7) & 1 == 1 }
            let seen = (0..<Self.mask).reduce(0) { $0 + raw[known + $1].nonzeroBitCount }, coloured = (0..<Self.mask).reduce(0) { $0 + raw[tinted + $1].nonzeroBitCount }
            guard end - at >= (seen + coloured) * 4, let b = insert(k) else { throw FileError.unreadable }
            for c in 0..<Self.cells where isOn(known, c) {
                b[c].distance = raw.loadUnaligned(fromByteOffset: at, as: Int16.self); b[c].weight = raw.loadUnaligned(fromByteOffset: at + 2, as: UInt16.self)
                at += 4
            }
            for c in 0..<Self.cells where isOn(tinted, c) {
                b[c].r = UInt16(raw[at]) * 257; b[c].g = UInt16(raw[at + 1]) * 257; b[c].b = UInt16(raw[at + 2]) * 257; b[c].tint = UInt16(raw[at + 3]) * 16
                at += 4
            }
        }
        guard at == end else { throw FileError.unreadable }
        resume(after: n)
    }
}

// MARK: Recalage

/// Rotation puis déplacement qui ramènent les nouvelles images sur la surface déjà relevée.
public struct Nudge: Codable, Sendable, Equatable {
    public var x = V3(1, 0, 0), y = V3(0, 1, 0), z = V3(0, 0, 1), move = V3.zero
    public init() {}
    func turn(_ p: V3) -> V3 { x * p.x + y * p.y + z * p.z }
    public func applied(to p: Pose) -> Pose { Pose(x: turn(p.x), y: turn(p.y), z: turn(p.z), center: turn(p.center) + move) }
    public var isNone: Bool { self == Nudge() }
    /// Place d'un point du scan dans le repère du téléphone : le chemin inverse.
    public func undone(_ p: V3) -> V3 { let q = p - move; return V3(dot(x, q), dot(y, q), dot(z, q)) }
    /// Les deux à la suite : celui-ci après `first`.
    public func after(_ first: Nudge) -> Nudge {
        var n = Nudge()
        n.x = turn(first.x); n.y = turn(first.y); n.z = turn(first.z); n.move = turn(first.move) + move
        return n
    }
    /// Ajoute une petite rotation autour de `c`, puis un petit déplacement.
    mutating func add(turn w: V3, move t: V3, around c: V3) {
        let a = norm(w)
        func spin(_ p: V3) -> V3 {
            guard a > 1e-12 else { return p }
            let k = w / a
            return p * cos(a) + cross(k, p) * sin(a) + k * (dot(k, p) * (1 - cos(a)))
        }
        x = spin(x); y = spin(y); x /= norm(x); y -= x * dot(x, y); y /= norm(y); z = cross(x, y)
        move = spin(move - c) + c + t
    }
}

extension Volume {
    /// Distance signée à la surface et sa direction, entre huit cubes déjà mesurés.
    private func field(_ p: F3) -> (d: Float, n: F3)? {
        let q = p / voxel - F3(repeating: 0.5), b = SIMD3<Int32>(Int32(q.x.rounded(.down)), Int32(q.y.rounded(.down)), Int32(q.z.rounded(.down))), f = q - F3(Float(b.x), Float(b.y), Float(b.z))
        var v = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0)), isKnown = true
        let side = Int32(Self.side)
        withUnsafeMutableBytes(of: &v) { raw in
            let v = raw.bindMemory(to: Float.self)
            var last = Key(x: .max, y: 0, z: 0), block: UnsafeMutablePointer<Voxel>?
            for c in 0..<8 {
                let x = b.x + Int32(c & 1), y = b.y + Int32(c >> 1 & 1), z = b.z + Int32(c >> 2), k = Key(x: x >> 3, y: y >> 3, z: z >> 3)
                if k != last { last = k; block = index[k].map { blocks[Int($0)] } }
                guard let e = block?[Int((((z & (side - 1)) * side) + (y & (side - 1))) * side + (x & (side - 1)))], e.weight >= 40 else { isKnown = false; return }
                v[c] = Float(e.distance)
            }
        }
        guard isKnown else { return nil }
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        let y0 = mix(mix(v.0, v.1, f.x), mix(v.2, v.3, f.x), f.y), y1 = mix(mix(v.4, v.5, f.x), mix(v.6, v.7, f.x), f.y), d = mix(y0, y1, f.z)
        guard abs(d) < 31_000 else { return nil }
        let gx = mix(mix(v.1 - v.0, v.3 - v.2, f.y), mix(v.5 - v.4, v.7 - v.6, f.y), f.z)
        let gy = mix(mix(v.2 - v.0, v.3 - v.1, f.x), mix(v.6 - v.4, v.7 - v.5, f.x), f.z)
        let g = F3(gx, gy, y1 - y0), l = length(g)
        // Un mur mince vu des deux côtés, ou une arête : la direction n'a pas de sens.
        guard l > 0.4 * 32_000 * voxel / band else { return nil }
        return (d / 32_000 * band, g / l)
    }

    /// Recale des images prises à la reprise sur la surface déjà relevée. Vide si elles ne la montrent pas assez pour en être sûr.
    /// `gap` : écart médian restant, en mètres ; `share` : part des points retrouvés.
    public func settle(_ frames: [DepthFrame]) -> (nudge: Nudge, gap: Double, share: Double)? {
        // Des points sûrs, répartis sur toutes les images.
        var points: [V3] = []
        for f in frames where f.depth.count == f.width * f.height && f.confidence.count == f.depth.count {
            let slant = Self.slants(f, reach: min(reach, 3.5))
            for v in stride(from: 4, to: f.height - 4, by: 6) { for u in stride(from: 4, to: f.width - 4, by: 6) {
                let i = v * f.width + u
                if slant[i] > 0.3, f.confidence[i] >= 2 { points.append(f.camera.point(u: Double(u), v: Double(v), depth: Double(f.depth[i]))) }
            } }
        }
        guard points.count > 400 else { return nil }
        func thin(_ n: Int) -> [V3] { stride(from: 0, to: points.count, by: max(1, points.count / n)).map { points[$0] } }
        let centre = points.reduce(V3.zero, +) / Double(points.count), few = thin(1500), coarse = thin(400)
        func score(_ n: Nudge, _ p: [V3]) -> Double { p.reduce(0) { s, q in let r = n.turn(q) + n.move; return s + (field(F3(Float(r.x), Float(r.y), Float(r.z))).map { max(0, 1 - Double(abs($0.d) / band)) } ?? 0) } }
        // La surface n'est connue qu'à quelques centimètres près d'elle-même : on part de plusieurs endroits et orientations voisins.
        // L'iPhone connaît la verticale : seul le cap peut être franchement faux.
        let step = Double(band) * 1.2, steps = -2...2
        var starts: [(nudge: Nudge, score: Double)] = []
        for x in steps { for y in steps { for z in steps { for yaw in [-0.035, 0, 0.035] {
            var n = Nudge()
            n.add(turn: V3(0, yaw, 0), move: V3(Double(x), Double(y), Double(z)) * step, around: centre)
            starts.append((n, score(n, coarse)))
        } } } }
        starts.sort { $0.score > $1.score }
        let ends = starts.prefix(10).compactMap { refined($0.nudge, few, centre, rounds: 12) }.map { (nudge: $0, score: score($0, few)) }.sorted { $0.score > $1.score }
        guard let best = ends.first else { return nil }
        // Deux places différentes conviennent presque autant : impossible de choisir.
        func apart(_ a: Nudge, _ b: Nudge) -> Double { norm(a.turn(centre) + a.move - b.turn(centre) - b.move) + norm(a.x - b.x) + norm(a.z - b.z) }
        if ends.contains(where: { $0.score > best.score * 0.95 && apart($0.nudge, best.nudge) > 0.02 }) { return nil }
        guard let n = refined(best.nudge, points, centre, rounds: 8), isHeld(n, points, centre) else { return nil }
        let gaps = points.compactMap { p in let q = n.turn(p) + n.move; return field(F3(Float(q.x), Float(q.y), Float(q.z))).map { Double(abs($0.d)) } }.sorted()
        guard !gaps.isEmpty else { return nil }
        let share = Double(gaps.count) / Double(points.count), gap = gaps[gaps.count / 2]
        // Au-delà, ce n'est pas un petit écart de repérage : ce n'est pas le même endroit.
        guard share > 0.35, gap < Double(band) * 0.35, norm(n.turn(centre) + n.move - centre) < 0.25 else { return nil }
        return (n, gap, share)
    }
    private func refined(_ start: Nudge, _ points: [V3], _ centre: V3, rounds: Int) -> Nudge? {
        var n = start
        for _ in 0..<rounds {
            var A = [Double](repeating: 0, count: 36), b = [Double](repeating: 0, count: 6), found = 0
            let c = n.turn(centre) + n.move
            for p in points {
                let q = n.turn(p) + n.move
                guard let s = field(F3(Float(q.x), Float(q.y), Float(q.z))) else { continue }
                found += 1
                let d = Double(s.d), g = V3(Double(s.n.x), Double(s.n.y), Double(s.n.z)), m = cross(q - c, g), k = min(1, 0.006 / max(abs(d), 1e-9)), j = [m.x, m.y, m.z, g.x, g.y, g.z]
                for x in 0..<6 { b[x] -= k * j[x] * d; for y in x..<6 { A[x * 6 + y] += k * j[x] * j[y] } }
            }
            guard found > 120, found * 5 > points.count else { return nil }
            for x in 0..<6 { for y in x..<6 { A[y * 6 + x] = A[x * 6 + y] }; A[x * 7] += Double(found) * 1e-4 }
            guard let d = Painter.solve(A, b) else { return nil }
            let turn = V3(d[0], d[1], d[2]), move = V3(d[3], d[4], d[5])
            guard norm(turn) < 0.2, norm(move) < 0.2 else { return nil }
            n.add(turn: turn, move: move, around: c)
            if norm(turn) < 1e-5, norm(move) < 1e-5 { break }
        }
        return n
    }
    /// Vrai si ce qui est vu retient la position. Faux devant un mur nu, le long duquel l'image glisserait sans qu'on le voie.
    private func isHeld(_ n: Nudge, _ points: [V3], _ centre: V3) -> Bool {
        var A = [Double](repeating: 0, count: 36), found = 0.0
        let c = n.turn(centre) + n.move
        for p in points {
            let q = n.turn(p) + n.move
            guard let s = field(F3(Float(q.x), Float(q.y), Float(q.z))) else { continue }
            found += 1
            let g = V3(Double(s.n.x), Double(s.n.y), Double(s.n.z)), m = cross(q - c, g), j = [m.x, m.y, m.z, g.x, g.y, g.z]
            for x in 0..<6 { for y in 0..<6 { A[x * 6 + y] += j[x] * j[y] } }
        }
        for x in 0..<6 { A[x * 7] += found * 1e-5 }
        // 1 quand trois directions sont vues à parts égales. Sur de vraies pièces : 1 à 4 ; devant un mur nu : 7 et plus, 35 en rotation.
        return (0..<6).allSatisfy { i in
            var e = [Double](repeating: 0, count: 6)
            e[i] = 1
            return Painter.solve(A, e).map { ($0[i] * found / 3).squareRoot() < 5 } ?? false
        }
    }
}

// MARK: Brouillon

/// Scan en cours, gardé au fur et à mesure.
public struct Draft: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID, startedAt: Date, fineness: String, elapsed: TimeInterval, area: Double, views: [Viewpoint]
    /// Scan déjà gardé que ce brouillon complète.
    public var source: UUID?
    /// Écart entre le repère du téléphone, celui des repères visuels gardés, et celui du volume.
    public var nudge: Nudge?
    /// Endroit de la Terre, dans le repère du volume.
    public var place: Georeference?
    /// Notes prises depuis la montre, dans le repère du volume.
    public var pins: [Pin]?
    public init(id: UUID = UUID(), startedAt: Date = Date(), fineness: String, elapsed: TimeInterval = 0, area: Double = 0, views: [Viewpoint] = [], source: UUID? = nil) {
        self.id = id; self.startedAt = startedAt; self.fineness = fineness; self.elapsed = elapsed; self.area = area; self.views = views; self.source = source
    }
}

extension SurveyArchive {
    /// Un seul brouillon à la fois.
    public var draftFolder: URL { directory.appending(path: "Brouillon") }
    private var card: URL { draftFolder.appending(path: "brouillon.json") }
    public var draftVolume: URL { draftFolder.appending(path: "volume.cwvol") }
    /// Repères d'ARKit, pour retrouver l'endroit.
    public var draftMap: URL { draftFolder.appending(path: "reperes.bin") }
    /// Images de profondeur, pour redresser le trajet une fois le scan terminé.
    public var draftFootage: URL { draftFolder.appending(path: "images.cwim") }
    public func save(draftMap d: Data) throws { try write(d, to: draftMap) }
    public func draftPhoto(_ i: Int) -> URL { draftFolder.appending(path: "photo-\(Self.number(i)).jpg") }

    /// Prépare un dossier vide, absent des sauvegardes iCloud.
    public func startDraft() throws {
        try deleteDraft()
        try FileManager.default.createDirectory(at: draftFolder, withIntermediateDirectories: true)
        try keepLocal(draftFolder)
    }
    /// Le volume d'abord : la fiche n'annonce que ce qui est déjà écrit.
    public func save(_ d: Draft) throws { try write(JSONEncoder().encode(d), to: card) }
    /// Vide s'il n'y a rien à reprendre.
    public func draft() -> Draft? {
        guard FileManager.default.fileExists(atPath: draftVolume.path), var d = try? JSONDecoder().decode(Draft.self, from: Data(contentsOf: card)) else { return nil }
        // Une photo manquante arrête la liste : les suivantes n'auraient plus la bonne position.
        d.views = Array(d.views.enumerated().prefix { FileManager.default.fileExists(atPath: draftPhoto($0.offset).path) }.map(\.element))
        return d
    }
    public func deleteDraft() throws { if FileManager.default.fileExists(atPath: draftFolder.path) { try FileManager.default.removeItem(at: draftFolder) } }

    // Volume gardé avec un scan fini, pour le compléter un autre jour.

    private func keptVolume(_ id: UUID) -> URL { skin(id).deletingLastPathComponent().appending(path: "volume.cwvol") }
    private func keptMap(_ id: UUID) -> URL { skin(id).deletingLastPathComponent().appending(path: "reperes.bin") }
    public func canExtend(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: keptVolume(id).path) && FileManager.default.fileExists(atPath: keptMap(id).path) }
    /// Range le volume du brouillon avec le scan, puis efface le brouillon.
    public func closeDraft(into id: UUID) throws {
        for (a, b) in [(draftVolume, keptVolume(id)), (draftMap, keptMap(id)), (draftRooms, keptRooms(id))] where FileManager.default.fileExists(atPath: a.path) {
            if FileManager.default.fileExists(atPath: b.path) { try FileManager.default.removeItem(at: b) }
            try FileManager.default.moveItem(at: a, to: b); try keepLocal(b)
        }
        try keepFootage(for: id)
        try deleteDraft()
    }
    /// Rouvre un scan fini comme brouillon. Le scan lui-même n'est pas touché.
    public func extend(_ c: Capture, fineness: String) throws -> Draft {
        guard canExtend(c.id) else { throw Volume.FileError.unreadable }
        try startDraft()
        try FileManager.default.copyItem(at: keptVolume(c.id), to: draftVolume); try FileManager.default.copyItem(at: keptMap(c.id), to: draftMap)
        if FileManager.default.fileExists(atPath: keptRooms(c.id).path) { try FileManager.default.copyItem(at: keptRooms(c.id), to: draftRooms) }
        // Les positions suivent la surface rangée, tournée sur ses murs ; le volume est resté comme au scan.
        let back = viewpoints(c.id).map { v -> Viewpoint in var w = v.turned(-(c.turn ?? 0)); w.gain = 1; w.lift = 0; return w }
        for i in back.indices { try FileManager.default.copyItem(at: photo(c.id, i), to: draftPhoto(i)) }
        var d = Draft(fineness: fineness, area: c.area, views: back, source: c.id)
        d.place = c.place?.turned(-Double(c.turn ?? 0))
        try save(d)
        return d
    }
}

// MARK: Trajet redressé

/// À la fin d'un scan, une seconde version est préparée, au trajet redressé. Elle ne remplace l'original qu'avec une longueur prise au mètre ruban :
/// contre un laser, l'une sans l'autre n'améliore pas l'écart médian.
extension SurveyArchive {
    private func footage(_ id: UUID) -> URL { home(id, .straight).appending(path: "images.cwim") }
    /// Positions des photos avant tout recalage.
    private func before(_ id: UUID) -> URL { home(id, .straight).appending(path: "avant.json") }
    func keepFootage(for id: UUID) throws {
        guard FileManager.default.fileExists(atPath: draftFootage.path) else { return }
        let h = home(id, .straight)
        if FileManager.default.fileExists(atPath: h.path) { try FileManager.default.removeItem(at: h) }
        try FileManager.default.createDirectory(at: h, withIntermediateDirectories: true)
        try write(JSONEncoder().encode(viewpoints(id)), to: before(id))
        try FileManager.default.moveItem(at: draftFootage, to: footage(id)); try keepLocal(footage(id))
    }
    /// Images gardées, calcul pas encore fait ou interrompu.
    public func awaitsStraight(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: footage(id).path) }
    public func hasStraight(_ id: UUID) -> Bool { !awaitsStraight(id) && FileManager.default.fileExists(atPath: skin(id, .straight).path) }

    /// Prépare le scan au trajet redressé, puis efface les images. Long : à lancer hors de l'écran. Faux si rien ne s'améliore.
    @discardableResult
    public func straighten(_ c: Capture, reach: Float) throws -> Bool {
        let id = c.id, tries = home(id, .straight).appending(path: "essais")
        guard awaitsStraight(id) else { return hasStraight(id) }
        // Un calcul que l'iPhone a arrêté deux fois ne sera pas plus léger la troisième.
        let n = (try? Data(contentsOf: tries).count) ?? 0, turn = c.turn ?? 0
        try write(Data(count: n + 1), to: tries)
        do {
            guard n < 2, let f = Footage(contentsOf: footage(id)), let r = try f.straightened(voxel: Float(c.voxel), reach: reach, scans: loadKeptRooms(id)), r.skin.triangles.count >= 900 else {
                try FileManager.default.removeItem(at: home(id, .straight))
                return false
            }
            try keep(r.skin, r.nudges, for: id, turn: turn)
        } catch let e as CancellationError { try? FileManager.default.removeItem(at: tries); throw e }
        try? FileManager.default.removeItem(at: tries)
        return true
    }
    private func keep(_ skin: Skin, _ nudges: [Nudge], for id: UUID, turn: Float) throws {
        // Une photo suit la dernière image gardée avant elle.
        let views = Self.views(before(id)).map { v -> Viewpoint in
            var w = v.turned(-turn)
            w.camera.pose = nudges[max(0, min(nudges.count - 1, v.moment ?? 0))].applied(to: w.camera.pose)
            return w.turned(turn)
        }
        try save(views, for: id, .straight)
        try write(skin.turned(turn).data(.ply), to: self.skin(id, .straight))
        // Les images en dernier : tant qu'elles sont là, le calcul est à refaire.
        try? FileManager.default.removeItem(at: before(id))
        try FileManager.default.removeItem(at: footage(id))
    }

    /// Règle un scan sur une longueur prise au mètre ruban entre deux points du scan montré, et passe au trajet redressé s'il existe.
    public func ruled(_ c: Capture, measured: Double, _ points: [V3], _ kind: MeasureKind) throws -> Capture {
        guard points.count >= 2 else { throw Capture.RulerError.short }
        func length(_ s: Skin, _ a: V3, _ b: V3) -> Double { s.span(a, b) ?? (kind == .height ? abs(b.y - a.y) : norm(b - a)) }
        let shown = try loadSkin(c.id, c.shape).scaled(c.factor)
        if c.shape == .scanned, hasStraight(c.id) {
            let raw = try loadSkin(c.id, .straight), s = raw.scaled(c.factor)
            if let a = s.counterpart(of: points[0], on: shown), let b = s.counterpart(of: points[1], on: shown) {
                var out = try c.ruled(measured: measured, seen: length(s, a, b))
                out.isStraight = true
                out.describe(raw)
                return out
            }
        }
        return try c.ruled(measured: measured, seen: length(shown, points[0], points[1]))
    }
    /// Revient au scan tel que l'iPhone l'a relevé.
    public func unruled(_ c: Capture) throws -> Capture {
        var out = c
        out.scale = nil
        if c.isStraight == true { out.isStraight = nil; out.describe(try loadSkin(c.id)) }
        return out
    }
}
