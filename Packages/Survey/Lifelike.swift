import Foundation

/// Visite réaliste d'un scan : des centaines de milliers de taches de couleur, calculées sur un ordinateur à partir de ses photos.
/// Fichier : « CWVI », version, nombre, identifiant du scan, puis 32 octets par tache : centre et rayons en mètres, couleur et opacité, rotation.
public struct Lifelike: Sendable {
    public static let stride = 32, most = 3_000_000
    private static let header = 28
    /// Scan dont elle vient.
    public let scan: UUID
    /// Les taches telles que la carte graphique les lit.
    public let blots: Data
    public let centres: [F3]
    public var count: Int { centres.count }

    public enum Problem: LocalizedError, Equatable {
        case unreadable, newer, missing
        public var errorDescription: String? {
            switch self {
            case .unreadable: "Ce fichier n'est pas une visite, ou il est abîmé."
            case .newer: "Cette visite demande une version plus récente de l'app."
            case .missing: "Cette visite vient d'un scan qui n'est pas sur cet iPhone."
            }
        }
    }
    public init(data d: Data) throws {
        guard d.count > Self.header, d.prefix(4).elementsEqual("CWVI".utf8) else { throw Problem.unreadable }
        func number(_ at: Int) -> Int { d.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))) } }
        guard number(4) == 1 else { throw Problem.newer }
        let n = number(8)
        guard n > 0, n <= Self.most, d.count == Self.header + n * Self.stride else { throw Problem.unreadable }
        scan = d.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(fromByteOffset: 12, as: uuid_t.self)) }
        blots = d.subdata(in: (d.startIndex + Self.header)..<d.endIndex)
        centres = blots.withUnsafeBytes { r in
            (0..<n).map { i in F3(r.loadUnaligned(fromByteOffset: i * Self.stride, as: Float.self), r.loadUnaligned(fromByteOffset: i * Self.stride + 4, as: Float.self), r.loadUnaligned(fromByteOffset: i * Self.stride + 8, as: Float.self)) }
        }
        // Une seule valeur folle ferait planter le tri.
        guard centres.allSatisfy({ abs($0.x) < 1000 && abs($0.y) < 1000 && abs($0.z) < 1000 }) else { throw Problem.unreadable }
    }

    /// Une tache ronde, opaque.
    public struct Blot: Sendable {
        public var centre: F3, radius: Float, colour: SIMD3<UInt8>
        public init(_ centre: F3, radius: Float, colour: SIMD3<UInt8>) { self.centre = centre; self.radius = radius; self.colour = colour }
    }
    public static func data(scan: UUID, _ blots: [Blot]) -> Data {
        var d = Data("CWVI".utf8)
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        put(UInt32(1).littleEndian); put(UInt32(blots.count).littleEndian); put(scan.uuid)
        for b in blots {
            for v in [b.centre.x, b.centre.y, b.centre.z, b.radius, b.radius, b.radius] { put(v) }
            d.append(contentsOf: [b.colour.x, b.colour.y, b.colour.z, 255, 255, 128, 128, 128])
        }
        return d
    }

    /// Ordre de dessin vu d'un endroit : du plus loin au plus près. Tourner la tête ne le change pas.
    public func order(from eye: F3) -> [UInt32] {
        let n = centres.count, steps = 65_536
        var keys = [UInt16](repeating: 0, count: n), starts = [Int](repeating: 0, count: steps + 1)
        var far: Float = 0.001
        for p in centres { let v = p - eye; far = max(far, dotted(v, v)) }
        let scale = Float(steps - 1) / far.squareRoot()
        return [UInt32](unsafeUninitializedCapacity: n) { out, size in
            centres.withUnsafeBufferPointer { c in keys.withUnsafeMutableBufferPointer { k in starts.withUnsafeMutableBufferPointer { s in
                for i in 0..<n {
                    let v = c[i] - eye, near = max(0, min(steps - 1, Int(dotted(v, v).squareRoot() * scale)))
                    k[i] = UInt16(steps - 1 - near)
                    s[Int(k[i]) + 1] += 1
                }
                for j in 1...steps { s[j] += s[j - 1] }
                for i in 0..<n { let j = Int(k[i]); out[s[j]] = UInt32(i); s[j] += 1 }
            } } }
            size = n
        }
    }
}

extension SurveyArchive {
    public func lifelike(_ id: UUID) -> URL { home(id).appending(path: "visite.cwvisite") }
    public func hasLifelike(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: lifelike(id).path) }
    /// Range une visite avec le scan dont elle vient, et rend ce scan. Le fichier est vérifié avant de remplacer l'ancienne.
    @discardableResult public func take(lifelike url: URL) throws -> UUID {
        let d = try Data(contentsOf: url), v = try Lifelike(data: d)
        guard FileManager.default.fileExists(atPath: home(v.scan).appending(path: "scan.json").path) else { throw Lifelike.Problem.missing }
        try write(d, to: lifelike(v.scan))
        try keepLocal(lifelike(v.scan))
        return v.scan
    }
}
