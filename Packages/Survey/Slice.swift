import Foundation

/// Coupe d'un scan par un plan droit : le trait que la surface laisse sur ce plan, en mètres.
public struct Slice: Sendable {
    /// `level` : à plat, à cette hauteur, vue du dessus. `front` : debout, vue de face. `side` : debout, vue de droite.
    public enum Plane: Sendable, Equatable { case level(Double), front(Double), side(Double) }
    public struct Line: Sendable, Equatable {
        public var points: [V2], isClosed: Bool
        public init(points: [V2], isClosed: Bool) { self.points = points; self.isClosed = isClosed }
        public var length: Double { zip(points, points.dropFirst()).reduce(0) { $0 + norm($1.1 - $1.0) } + (isClosed ? norm(points[0] - points[points.count - 1]) : 0) }
    }
    public let plane: Plane
    /// Vers la droite, puis vers le bas : comme sur une feuille.
    public private(set) var lines: [Line] = []

    /// `grain` : plus petit défaut du scan. Un trait plus court que dix grains est du bruit, et le trait est redressé d'autant.
    public init(_ s: Skin, _ plane: Plane, grain: Double = 0.01) {
        self.plane = plane
        let axis: Int, at: Float
        switch plane { case .level(let v): axis = 1; at = Float(v); case .front(let v): axis = 2; at = Float(v); case .side(let v): axis = 0; at = Float(v) }
        // Un sommet exactement sur le plan compte d'un côté : le trait ne se coupe jamais en deux.
        let above = s.positions.map { $0[axis] > at }
        var links: [UInt64: [UInt64]] = [:]
        func key(_ a: UInt32, _ b: UInt32) -> UInt64 { a < b ? UInt64(a) << 32 | UInt64(b) : UInt64(b) << 32 | UInt64(a) }
        for t in stride(from: 0, to: s.triangles.count - 2, by: 3) {
            let a = s.triangles[t], b = s.triangles[t + 1], c = s.triangles[t + 2]
            guard above[Int(a)] != above[Int(b)] || above[Int(b)] != above[Int(c)] else { continue }
            let cut = [(a, b), (b, c), (c, a)].filter { above[Int($0.0)] != above[Int($0.1)] }.map { key($0.0, $0.1) }
            links[cut[0], default: []].append(cut[1]); links[cut[1], default: []].append(cut[0])
        }
        func spot(_ e: UInt64) -> V2 {
            let p = s.positions[Int(e >> 32)], q = s.positions[Int(e & 0xffff_ffff)], k = (at - p[axis]) / (q[axis] - p[axis]), m = p + (q - p) * k
            switch axis { case 1: return V2(Double(m.x), Double(m.z)); case 2: return V2(Double(m.x), Double(-m.y)); default: return V2(Double(-m.z), Double(-m.y)) }
        }
        var used: Set<UInt64> = [], pieces: [Line] = []
        // Les traits ouverts d'abord, par un bout ; ensuite ceux qui se referment. Dans l'ordre des sommets : deux calculs donnent le même dessin.
        let keys = links.keys.sorted()
        for start in keys.filter({ links[$0]?.count == 1 }) + keys where !used.contains(start) {
            var chain = [start], here = start
            used.insert(start)
            while let next = links[here]?.first(where: { !used.contains($0) }) { chain.append(next); used.insert(next); here = next }
            let isClosed = chain.count > 2 && links[here]?.contains(start) == true, p = Self.straight(chain.map(spot), grain * 0.6)
            if p.count > 1 { pieces.append(Line(points: p, isClosed: isClosed)) }
        }
        lines = Self.joined(pieces, grain * 3).map { Line(points: Self.straight($0.points, grain * 0.6), isClosed: $0.isClosed) }.filter { $0.length > grain * 10 }
    }
    /// Recoud les bouts qui se touchent presque : une fente d'un ou deux grains n'est pas un vrai passage.
    private static func joined(_ all: [Line], _ gap: Double) -> [Line] {
        var out = all.filter(\.isClosed), open = all.filter { !$0.isClosed }.map(\.points)
        while var line = open.popLast() {
            while true {
                var best: (at: Int, isFront: Bool, isTurned: Bool)?, least = gap
                for (i, o) in open.enumerated() {
                    for (d, isFront, isTurned) in [(norm(o[0] - line[line.count - 1]), false, false), (norm(o[o.count - 1] - line[line.count - 1]), false, true), (norm(o[o.count - 1] - line[0]), true, false), (norm(o[0] - line[0]), true, true)] where d < least { least = d; best = (i, isFront, isTurned) }
                }
                guard let b = best else { break }
                let o = open.remove(at: b.at), piece = b.isTurned ? o.reversed() : o
                line = b.isFront ? piece + line : line + piece
            }
            out.append(Line(points: line, isClosed: line.count > 2 && norm(line[0] - line[line.count - 1]) < gap))
        }
        return out
    }
    /// Garde les points qui s'écartent de la corde de plus de `gap` (Ramer, Douglas et Peucker).
    static func straight(_ p: [V2], _ gap: Double) -> [V2] {
        guard p.count > 2 else { return p }
        var keep = [Bool](repeating: false, count: p.count), jobs = [(0, p.count - 1)]
        keep[0] = true; keep[p.count - 1] = true
        while let (a, b) = jobs.popLast() {
            guard b - a > 1 else { continue }
            let d = p[b] - p[a], l = norm(d)
            var most = 0.0, at = a
            for i in a + 1..<b { let e = p[i] - p[a], g = l < 1e-9 ? norm(e) : abs(cross(d, e)) / l; if g > most { most = g; at = i } }
            if most > gap { keep[at] = true; jobs.append((a, at)); jobs.append((at, b)) }
        }
        return p.indices.filter { keep[$0] }.map { p[$0] }
    }

    public var bounds: (low: V2, high: V2)? {
        let p = lines.flatMap(\.points)
        guard let f = p.first else { return nil }
        return p.reduce((f, f)) { (pointwiseMin($0.0, $1), pointwiseMax($0.1, $1)) }
    }
    /// Dessin en mètres, pour AutoCAD, LibreCAD ou QGIS.
    public var dxf: String {
        func n(_ v: Double) -> String { String(format: "%.4f", v) }
        var out = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n0\nENDSEC\n0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n70\n1\n0\nLAYER\n2\nCOUPE\n70\n0\n62\n7\n6\nCONTINUOUS\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        for l in lines {
            out += "0\nPOLYLINE\n8\nCOUPE\n66\n1\n10\n0.0\n20\n0.0\n30\n0.0\n70\n\(l.isClosed ? 1 : 0)\n"
            for p in l.points { out += "0\nVERTEX\n8\nCOUPE\n10\n\(n(p.x))\n20\n\(n(-p.y))\n30\n0.0\n" }
            out += "0\nSEQEND\n8\nCOUPE\n"
        }
        return out + "0\nENDSEC\n0\nEOF\n"
    }
}

/// Feuille où un dessin tient à l'échelle.
public struct Paper: Sendable, Equatable {
    /// Un sur combien, et côtés de la feuille, en millimètres.
    public var scale: Double, width: Double, height: Double, name: String
    public static let scales = [5.0, 10, 20, 50, 100, 200, 500]
    /// Place gardée autour du dessin, et en bas pour le titre et la barre d'échelle, en millimètres.
    public static let margin = 10.0, foot = 22.0
    private static let formats = [("A4", 210.0, 297.0), ("A3", 297, 420), ("A2", 420, 594), ("A1", 594, 841), ("A0", 841, 1189)]
    /// La plus petite feuille où `size`, en mètres, tient à cette échelle. Vide si même un A0 est trop petit.
    public init?(_ size: V2, scale n: Double) {
        let w = size.x * 1000 / n + Self.margin * 2, h = size.y * 1000 / n + Self.margin * 2 + Self.foot
        for (name, short, long) in Self.formats {
            for (x, y) in [(short, long), (long, short)] where w <= x && h <= y { self.scale = n; width = x; height = y; self.name = name; return }
        }
        return nil
    }
    /// L'échelle la plus grande qui tient sur une feuille A4 ou A3, que l'on imprime chez soi.
    public static func best(_ size: V2) -> Paper? {
        for n in scales { if let p = Paper(size, scale: n), p.height <= 420, p.width <= 420 { return p } }
        return scales.reversed().lazy.compactMap { Paper(size, scale: $0) }.first
    }
}
