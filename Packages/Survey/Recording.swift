import Foundation

/// Images gardées pendant le scan. Sur un long parcours, une image sur deux est oubliée et le rythme ralentit : la mémoire reste bornée.
public struct Recorder: Sendable {
    public private(set) var frames: [Keyframe] = []
    private var period = 0.19
    private let limit: Int
    public init(limit: Int = 3000) { self.limit = max(2, limit) }

    /// `time` : horloge des images d'ARKit, en secondes.
    public func wants(_ time: Double) -> Bool { frames.last.map { time - $0.time >= period } ?? true }
    public mutating func add(_ f: Keyframe) {
        frames.append(f)
        guard frames.count > limit else { return }
        frames = frames.indices.filter { $0 % 2 == 0 }.map { frames[$0] }
        period *= 2
    }
    /// Oublie une pièce recommencée.
    public mutating func forget(after time: Double) { frames.removeAll { $0.time > time } }
}

/// Relevé brut d'un bâtiment : pièces d'Apple et points du LiDAR, sans aucune photo. Permet de refaire le calcul plus tard.
public struct Recording: Sendable {
    public var scans: [RoomScan], frames: [Keyframe]
    public init(scans: [RoomScan], frames: [Keyframe]) { self.scans = scans; self.frames = frames }

    /// Plan aux murs remesurés. Sans points exploitables, celui d'Apple, avec ses marges plus larges.
    /// `bias` a été appris sur des murs remesurés : il ne dit rien des longueurs d'Apple.
    public func plan(bias: Bias = .unknown, place: Georeference? = nil) -> FloorPlan {
        guard let r = Refiner().refine(scans, frames: frames) else { return FloorPlan(scans: scans, place: place) }
        return FloorPlan(scans: r.scans, precision: r.precision, reliefs: r.reliefs, ceilings: r.ceilings, bias: bias, place: place)
    }

    // MARK: Fichier

    private static let mark = Data("CWSCAN1\n".utf8)
    public var data: Data {
        get throws {
            let head = try JSONEncoder().encode(scans)
            var d = Self.mark
            d.reserveCapacity(16 + head.count + frames.reduce(0) { $0 + 108 + $1.points.count * 9 })
            func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            func put(_ v: Double) { put(v.bitPattern) }
            put(UInt32(head.count)); d.append(head); put(UInt32(frames.count))
            for f in frames {
                put(f.time)
                for v in [f.pose.x, f.pose.y, f.pose.z, f.pose.center] { put(v.x); put(v.y); put(v.z) }
                put(UInt32(f.points.count))
                for p in f.points { put(p.x); put(p.y); put(p.z); put(p.nx); put(p.ny); put(p.nz) }
            }
            return d
        }
    }
    public enum FileError: LocalizedError { case unreadable; public var errorDescription: String? { "Relevé brut illisible." } }
    public init(data d: Data) throws {
        let bytes = [UInt8](d)
        var at = 0
        func take<T: FixedWidthInteger>(_: T.Type) throws -> T {
            let n = MemoryLayout<T>.size
            guard bytes.count - at >= n else { throw FileError.unreadable }
            defer { at += n }
            return T(littleEndian: bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: T.self) })
        }
        func number() throws -> Double {
            let v = Double(bitPattern: try take(UInt64.self))
            guard v.isFinite else { throw FileError.unreadable }
            return v
        }
        func vector() throws -> V3 { V3(try number(), try number(), try number()) }
        guard bytes.starts(with: Self.mark) else { throw FileError.unreadable }
        at = Self.mark.count
        let head = Int(try take(UInt32.self))
        guard bytes.count - at >= head else { throw FileError.unreadable }
        scans = try JSONDecoder().decode([RoomScan].self, from: Data(bytes[at..<at + head]))
        at += head; frames = []
        for _ in 0..<(try take(UInt32.self)) {
            let time = try number(), pose = Pose(x: try vector(), y: try vector(), z: try vector(), center: try vector()), n = Int(try take(UInt32.self))
            guard (bytes.count - at) / 9 >= n else { throw FileError.unreadable }
            frames.append(Keyframe(time: time, pose: pose, points: try (0..<n).map { _ in
                Keyframe.Point(x: try take(Int16.self), y: try take(Int16.self), z: try take(Int16.self), nx: try take(Int8.self), ny: try take(Int8.self), nz: try take(Int8.self))
            }))
        }
        guard at == bytes.count else { throw FileError.unreadable }
    }
}
