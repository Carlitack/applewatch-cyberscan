import Foundation

// Pendant un scan, l'iPhone sait à quelle distance il est, ce qu'il voit mal et ce qui manque. Encore faut-il ne le dire que quand c'est vrai, et une seule fois.

/// Ce que le LiDAR voit d'où il est.
public struct Sight: Sendable, Equatable {
    /// Distance du milieu de ce qui est vu, en mètres. Vide si rien n'est lisible.
    public var distance: Double?
    /// Part de l'image où la mesure est sûre, de 0 à 1.
    public var clarity: Double
    public init(distance: Double?, clarity: Double) { self.distance = distance; self.clarity = clarity }
}

extension DepthFrame {
    /// Une mesure sur soixante-quatre suffit.
    public var sight: Sight {
        var all: [Float] = [], sure: [Float] = [], seen = 0
        for y in stride(from: 4, to: height, by: 8) {
            for x in stride(from: 4, to: width, by: 8) {
                let i = y * width + x, d = depth[i]
                seen += 1
                guard d.isFinite, d > 0.05 else { continue }
                all.append(d)
                if confidence[i] >= 1 { sure.append(d) }
            }
        }
        guard seen > 0 else { return Sight(distance: nil, clarity: 0) }
        // Peu de points sûrs : la distance reste utile pour savoir si l'on est simplement trop loin.
        var known = sure.count * 4 >= seen ? sure : all
        known.sort()
        return Sight(distance: known.isEmpty ? nil : Double(known[known.count / 2]), clarity: Double(sure.count) / Double(seen))
    }
    /// Endroit visé au centre de l'image. Vide sur une vitre, un miroir, ou trop loin.
    public var aimed: V3? {
        var near: [Float] = []
        let u = width / 2, v = height / 2
        guard u >= 2, v >= 2, depth.count >= width * height, confidence.count >= width * height else { return nil }
        for y in v - 2...v + 2 { for x in u - 2...u + 2 { let i = y * width + x; if confidence[i] >= 1, depth[i].isFinite, depth[i] > 0.1, depth[i] < 6 { near.append(depth[i]) } } }
        guard near.count >= 12 else { return nil }
        near.sort()
        return camera.point(u: Double(u), v: Double(v), depth: Double(near[near.count / 2]))
    }
}

/// Vers où aller pour ce qui manque.
public struct Way: Sendable, Equatable {
    /// Degrés à tourner : positif à droite, de -180 à 180. Distance et longueur du manque, en mètres.
    public var turn: Double, distance: Double, length: Double
    public init(turn: Double, distance: Double, length: Double) { self.turn = turn; self.distance = distance; self.length = length }
    /// Le plus proche de plusieurs manques. `aim` : direction visée, en radians depuis -z vers x.
    static func nearest(_ gaps: [CoverageMap.Gap], from eye: V2, aim: Double) -> Way? {
        gaps.map { g -> Way in
            let e = g.at - eye, a = (atan2(e.x, -e.y) - aim) * 180 / .pi, t = a - (a / 360).rounded() * 360
            return Way(turn: t, distance: norm(e), length: g.length)
        }.min { $0.distance < $1.distance }
    }
    public var words: String {
        let side = abs(turn) < 30 ? "devant vous" : abs(turn) > 150 ? "derrière vous" : turn > 0 ? "à droite" : "à gauche"
        return "\(side), à \(Units.number(max(1, distance.rounded()), 0)) m"
    }
}
extension CoverageMap {
    /// Le manque le plus proche. `aim` : direction visée, en radians depuis -z vers x.
    public func way(from eye: V2, aim: Double) -> Way? { Way.nearest(gaps, from: eye, aim: aim) }
}

/// Décide de ce qu'il faut dire pendant un scan. Une consigne attend d'être vraie un moment, puis reste un moment : rien ne clignote.
public struct Guide: Sendable {
    public enum Hint: Sendable, Equatable { case close, far, blind, gap(Way), photos(Way), complete }
    /// Distances confortables, en mètres.
    public let near: Double, far: Double
    /// Le scan suit des murs : dire où il en manque a un sens. Pas autour d'un objet.
    public let hasWalls: Bool
    static let patience = 0.8, hold = 1.5, stall = 8.0
    private var candidate: Hint?, since = 0.0, shown: Hint?, until = -Double.infinity
    private var area = 0.0, grewAt: TimeInterval?, way: Way?, blurred: Way?, isClosed = false

    public init(near: Double, far: Double, hasWalls: Bool) { self.near = near; self.far = far; self.hasWalls = hasWalls }

    /// Une image de plus.
    public mutating func see(_ s: Sight, at t: TimeInterval) {
        let now: Hint?
        if let d = s.distance, d > far { now = .far } else if s.clarity < 0.25 { now = .blind } else if let d = s.distance, d < near { now = .close } else { now = nil }
        if now != candidate { candidate = now; since = t }
        guard let now, t - since >= Self.patience else { return }
        shown = now; until = t + Self.hold
    }
    /// La surface relevée a été recomptée. `photos` : où il manque des photos.
    public mutating func grow(area a: Double, map: CoverageMap?, photos: Gallery? = nil, eye: V2, aim: Double, at t: TimeInterval) {
        blurred = photos?.way(from: eye, aim: aim)
        // Repasser sur du déjà vu ajoute toujours quelques centimètres carrés.
        if a > area + max(0.15, area * 0.01) || grewAt == nil { area = a; grewAt = t }
        guard hasWalls, let map else { way = nil; isClosed = false; return }
        way = map.missing >= 1 ? map.way(from: eye, aim: aim) : nil
        isClosed = map.missing < 0.5 && map.closed > 0.95 && a > 15
    }
    /// Après une pause, le temps passé ne compte pas.
    public mutating func rest() { candidate = nil; shown = nil; until = -.infinity; grewAt = nil }

    /// Ce qu'il faut dire maintenant. Ce qui manque n'est dit que si plus rien ne s'ajoute : sinon, la personne y va déjà.
    public func hint(at t: TimeInterval) -> Hint? {
        if let shown, t < until { return shown }
        guard let grewAt, t - grewAt > Self.stall else { return nil }
        if let way { return .gap(way) }
        if let blurred { return .photos(blurred) }
        return isClosed ? .complete : nil
    }
}
