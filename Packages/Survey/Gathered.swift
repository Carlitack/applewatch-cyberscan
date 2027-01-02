import Foundation

// Le scan libre reconnaît aussi murs, portes et meubles : gardés avec lui, ils donnent son plan 3D.

extension RoomScan {
    /// Assez de murs pour dessiner une pièce.
    public var isLaid: Bool { surfaces.filter(\.isWall).count >= 3 }
    var weight: Int { surfaces.count + objects.count }
    /// Rectangle au sol qui contient les murs, et hauteur du sol.
    private var ground: (low: V2, high: V2, level: Double)? {
        let walls = surfaces.filter(\.isWall)
        guard !walls.isEmpty else { return nil }
        var low = V2(repeating: .infinity), high = V2(repeating: -.infinity), level = Double.infinity
        for w in walls {
            let half = w.pose.x * (w.width / 2)
            for p in [w.pose.center - half, w.pose.center + half] { let q = V2(p.x, p.z); low = pointwiseMin(low, q); high = pointwiseMax(high, q) }
            level = min(level, w.pose.center.y - w.height / 2)
        }
        return (low, high, level)
    }
    /// Vrai si les deux relevés montrent le même endroit, et pas deux pièces voisines.
    func isSamePlace(_ o: RoomScan) -> Bool {
        guard let a = ground, let b = o.ground, abs(a.level - b.level) < 1.5 else { return false }
        let e = pointwiseMin(a.high, b.high) - pointwiseMax(a.low, b.low)
        guard e.x > 0, e.y > 0 else { return false }
        let s = a.high - a.low, t = b.high - b.low, least = max(0.01, min(s.x * s.y, t.x * t.y))
        return e.x * e.y > least * 0.3
    }
    /// Après une pause, l'iPhone recommence son relevé de zéro : le plus complet l'emporte pour une même pièce, et une autre pièce s'ajoute.
    /// Tous dans le repère du scan.
    public static func gathered(_ old: [RoomScan], _ new: RoomScan?) -> [RoomScan] {
        guard let new, new.surfaces.contains(where: \.isWall) else { return old }
        let same = old.indices.filter { old[$0].isSamePlace(new) }
        guard let first = same.first else { return old + [new] }
        guard new.weight >= same.reduce(0, { $0 + old[$1].weight }) else { return old }
        var out = old
        out[first] = new
        for i in same.dropFirst().reversed() { out.remove(at: i) }
        return out
    }
}

extension Footage {
    /// Les points de chaque image, pour remesurer les murs. Un long trajet est allégé.
    public func keyframes(most: Int = 600) -> [Keyframe] {
        let step = max(1, (count + most - 1) / max(1, most))
        return stride(from: 0, to: count, by: step).map { Keyframe(frame($0), time: Double($0) * Self.pace) }
    }
}

extension SurveyArchive {
    /// Murs et meubles du brouillon, dans le repère de son volume.
    var draftRooms: URL { draftFolder.appending(path: "pieces.json") }
    func keptRooms(_ id: UUID) -> URL { skin(id).deletingLastPathComponent().appending(path: "pieces.json") }
    public func save(draftRooms r: [RoomScan]) throws { try write(JSONEncoder().encode(r), to: draftRooms) }
    func save(keptRooms r: [RoomScan], for id: UUID) throws { try write(JSONEncoder().encode(r), to: keptRooms(id)) }
    public func loadDraftRooms() -> [RoomScan] { rooms(draftRooms) }
    public func loadKeptRooms(_ id: UUID) -> [RoomScan] { rooms(keptRooms(id)) }
    private func rooms(_ u: URL) -> [RoomScan] { (try? JSONDecoder().decode([RoomScan].self, from: Data(contentsOf: u))) ?? [] }
}
