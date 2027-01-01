import Foundation

/// Images de profondeur gardées le temps d'un scan : son trajet ne peut être redressé qu'une fois entier. Effacées ensuite.
public struct Footage: Sendable {
    /// Cinq images par seconde pendant dix minutes, environ 900 Mo.
    public static let most = 3000, pace = 0.2
    fileprivate static let mark = Array("CWIM0001".utf8), head = 16, card = 76

    fileprivate struct Shape: Equatable {
        var width: Int, height: Int, isColoured: Bool
        var pixels: Int { width * height }
        var record: Int { Footage.card + pixels * (isColoured ? 6 : 3) }
        var data: Data { var d = Data(Footage.mark); for v in [width, height, isColoured ? 1 : 0, 0] { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }; return d }
        init(_ f: DepthFrame) { width = f.width; height = f.height; isColoured = !f.colour.isEmpty }
        init?(_ d: Data) {
            guard d.count >= Footage.head, d.prefix(8).elementsEqual(Footage.mark) else { return nil }
            let v = d.withUnsafeBytes { (r: UnsafeRawBufferPointer) in (0..<3).map { Int(UInt16(littleEndian: r.loadUnaligned(fromByteOffset: 8 + $0 * 2, as: UInt16.self))) } }
            guard v[0] > 0, v[1] > 0, v[0] * v[1] <= 1 << 20 else { return nil }
            width = v[0]; height = v[1]; isColoured = v[2] == 1
        }
    }
    private let data: Data, shape: Shape
    public let count: Int

    /// Une image coupée en cours d'écriture est ignorée.
    public init?(contentsOf url: URL) {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), let s = Shape(d) else { return nil }
        data = d; shape = s; count = min(Self.most, (d.count - Self.head) / s.record)
    }
    /// Vrai si le trajet a été interrompu juste avant : l'iPhone s'est repéré à nouveau, à quelques centimètres près.
    public func isFresh(_ i: Int) -> Bool { data[data.startIndex + Self.head + i * shape.record + 72] == 1 }
    public func frame(_ i: Int) -> DepthFrame {
        data.withUnsafeBytes { (r: UnsafeRawBufferPointer) in
            let o = Self.head + i * shape.record, n = shape.pixels, d = o + Self.card, c = d + n * 2
            func g(_ k: Int) -> Double { Double(Float(bitPattern: UInt32(littleEndian: r.loadUnaligned(fromByteOffset: o + 8 + k * 4, as: UInt32.self)))) }
            let pose = Pose(x: V3(g(4), g(5), g(6)), y: V3(g(7), g(8), g(9)), z: V3(g(10), g(11), g(12)), center: V3(g(13), g(14), g(15)))
            return DepthFrame(camera: DepthCamera(fx: g(0), fy: g(1), cx: g(2), cy: g(3), pose: pose), width: shape.width, height: shape.height,
                              depth: (0..<n).map { Float(UInt16(littleEndian: r.loadUnaligned(fromByteOffset: d + $0 * 2, as: UInt16.self))) / 1000 }, confidence: Array(r[c..<(c + n)]),
                              colour: shape.isColoured ? Array(r[(c + n)..<(c + n * 4)]) : [], colourWidth: shape.isColoured ? shape.width : 0, colourHeight: shape.isColoured ? shape.height : 0)
        }
    }

    /// Le scan refait avec un trajet redressé, et la correction de chaque image. Vide si le trajet est trop court ou si rien ne s'améliore.
    /// S'arrête avec la tâche qui l'a lancé.
    /// `scans` : murs reconnus, pour retirer les reflets.
    public func straightened(voxel: Float, reach: Float, scans: [RoomScan] = []) throws -> (skin: Skin, nudges: [Nudge])? {
        let frames = try (0..<count).map { i in try Task.checkCancellation(); return Keyframe(frame(i), time: Double(i) * Self.pace) }
        guard let r = Straightener(frames, fresh: Set((1..<max(count, 1)).filter(isFresh)))?.solve(), r.after < r.before else { return nil }
        let v = Volume(voxel: voxel, reach: reach)
        for i in 0..<count { try Task.checkCancellation(); var f = frame(i); f.camera.pose = r.nudges[i].applied(to: f.camera.pose); v.add(f) }
        let s = v.skin().finished(voxel: voxel).cleared(scans, footage: self, nudges: r.nudges).rebuilt(voxel: voxel, footage: self, nudges: r.nudges)
        guard !scans.isEmpty else { return (s, r.nudges) }
        try Task.checkCancellation()
        let eyes = stride(from: 0, to: count, by: max(1, count / 200)).map { i -> DepthCamera in var c = frame(i).camera; c.pose = r.nudges[i].applied(to: c.pose); return c }
        return (s.completed(voxel: voxel, volume: v, scans: scans, eyes: eyes), r.nudges)
    }
}

/// Écrit les images à la suite. Un fichier déjà commencé est continué. À n'utiliser que depuis une file à la fois.
public final class FootageWriter {
    private let url: URL
    private var file: FileHandle?, shape: Footage.Shape?
    public private(set) var count = 0

    public init(_ url: URL) {
        self.url = url
        guard let old = Footage(contentsOf: url), let f = try? FileHandle(forUpdating: url), let head = try? f.read(upToCount: Footage.head), let s = Footage.Shape(head) else { return }
        // Une image coupée par la fermeture de l'app est effacée.
        guard (try? f.truncate(atOffset: UInt64(Footage.head + old.count * s.record))) != nil, (try? f.seekToEnd()) != nil else { return }
        file = f; shape = s; count = old.count
    }
    deinit { try? file?.close() }
    /// Des images incomplètes donneraient un scan incomplet : mieux vaut n'en garder aucune.
    public func discard() { try? file?.close(); file = nil; try? FileManager.default.removeItem(at: url) }

    /// Faux si l'image n'est pas gardée : fichier plein, ou autre format.
    public func append(_ f: DepthFrame, isFresh: Bool) throws -> Bool {
        let s = Footage.Shape(f)
        if shape == nil {
            #if canImport(Darwin)
            try s.data.write(to: url, options: [.completeFileProtection])
            #else
            try s.data.write(to: url)
            #endif
            let h = try FileHandle(forUpdating: url)
            try h.seekToEnd()
            file = h; shape = s
        }
        guard s == shape, count < Footage.most, f.depth.count == s.pixels, f.confidence.count == s.pixels, let file else { return false }
        var d = Data(capacity: s.record)
        func put(_ v: Double) { withUnsafeBytes(of: Float(v).bitPattern.littleEndian) { d.append(contentsOf: $0) } }
        withUnsafeBytes(of: (Double(count) * Footage.pace).bitPattern.littleEndian) { d.append(contentsOf: $0) }
        let c = f.camera, p = c.pose
        for v in [c.fx, c.fy, c.cx, c.cy] { put(v) }
        for v in [p.x, p.y, p.z, p.center] { put(v.x); put(v.y); put(v.z) }
        d.append(contentsOf: [isFresh ? 1 : 0, 0, 0, 0])
        f.depth.map { UInt16($0.isFinite ? max(0, min(65, $0)) * 1000 + 0.5 : 0).littleEndian }.withUnsafeBytes { d.append(contentsOf: $0) }
        d.append(contentsOf: f.confidence)
        if s.isColoured { d.append(contentsOf: Self.small(f, s.width, s.height)) }
        try file.write(contentsOf: d)
        count += 1
        return true
    }
    /// Couleurs ramenées à la taille de la profondeur : moyenne des pixels voisins.
    private static func small(_ f: DepthFrame, _ w: Int, _ h: Int) -> [UInt8] {
        let W = f.colourWidth, k = max(1, W / w)
        guard W == w * k, f.colourHeight == h * k, f.colour.count == W * f.colourHeight * 3 else { return [UInt8](repeating: 0, count: w * h * 3) }
        if k == 1 { return f.colour }
        return [UInt8](unsafeUninitializedCapacity: w * h * 3) { out, n in
            f.colour.withUnsafeBufferPointer { c in
                for y in 0..<h { for x in 0..<w { for q in 0..<3 {
                    var sum = 0
                    for v in 0..<k { for u in 0..<k { sum += Int(c[((y * k + v) * W + x * k + u) * 3 + q]) } }
                    out[(y * w + x) * 3 + q] = UInt8(sum / (k * k))
                } } }
            }
            n = w * h * 3
        }
    }
}
