import Foundation

// Deux scans du même endroit : un seul plan, avec les meubles et les ouvertures vus dans l'un ou dans l'autre.

extension RoomScan {
    /// Le relevé tel que le scan gardé le montre : tourné comme sa surface, réglé au mètre ruban, puis posé dans le repère d'un autre scan.
    public func posed(turn: Double, scale k: Double = 1, by m: Joiner.Motion = .init()) -> RoomScan {
        let first = Joiner.Motion(yaw: turn)
        func way(_ v: V3) -> V3 { m.turned(first.turned(v)) }
        func put(_ p: Pose) -> Pose { Pose(x: way(p.x), y: way(p.y), z: way(p.z), center: m.applied(to: first.turned(p.center) * k)) }
        var out = self
        for i in surfaces.indices {
            out.surfaces[i].pose = put(surfaces[i].pose)
            out.surfaces[i].width *= k; out.surfaces[i].height *= k
            out.surfaces[i].corners = surfaces[i].corners.map { $0 * k }
        }
        for i in objects.indices { out.objects[i].pose = put(objects[i].pose); out.objects[i].size = objects[i].size * k }
        return out
    }
    /// Pièces de deux scans, dans le même repère. Une pièce vue deux fois garde les murs du relevé le plus complet.
    public static func united(_ a: [RoomScan], _ b: [RoomScan]) -> [RoomScan] {
        b.reduce(into: a) { all, r in
            guard let i = all.firstIndex(where: { $0.isSamePlace(r) }) else { all.append(r); return }
            let isBetter = r.weight > all[i].weight
            var best = isBetter ? r : all[i]
            best.take(from: isBetter ? all[i] : r)
            all[i] = best
        }
    }
    /// Ajoute ce que l'autre relevé a vu en plus.
    private mutating func take(from o: RoomScan) {
        for x in o.objects where !objects.contains(where: { $0.isSame(x) }) { objects.append(x) }
        let walls = surfaces.filter(\.isWall)
        for x in o.surfaces {
            guard case .opening = x.kind else { continue }
            func along(_ w: Surface, _ p: V3) -> Double { dot(w.pose.x, p - w.pose.center) }
            func off(_ w: Surface) -> Double { abs(dot(w.pose.z, x.pose.center - w.pose.center)) }
            let near = walls.filter { abs(dot($0.pose.z, x.pose.z)) > 0.97 && off($0) < 0.25 && abs(along($0, x.pose.center)) + x.width / 2 < $0.width / 2 + 0.05 }
            guard let w = near.min(by: { off($0) < off($1) }) else { continue }
            let at = along(w, x.pose.center)
            let isKnown = surfaces.contains { y in
                guard case .opening = y.kind, y.parent == w.id else { return false }
                return abs(along(w, y.pose.center) - at) < (x.width + y.width) / 2
            }
            guard !isKnown else { continue }
            // Posée dans le mur gardé, à la même hauteur.
            var new = x
            new.parent = w.id
            new.pose = Pose(x: w.pose.x, y: w.pose.y, z: w.pose.z, center: x.pose.center - w.pose.z * dot(w.pose.z, x.pose.center - w.pose.center))
            surfaces.append(new)
        }
    }
}

extension RoomScan.Object {
    /// Le même meuble, vu dans deux scans. Deux meubles différents ne se tiennent pas au même endroit.
    fileprivate func isSame(_ o: RoomScan.Object) -> Bool {
        let d = pose.center - o.pose.center, apart = (d.x * d.x + d.z * d.z).squareRoot()
        guard abs(d.y) < (size.y + o.size.y) / 2 else { return false }
        return kind == o.kind ? apart < 0.35 * (max(size.x, size.z) + max(o.size.x, o.size.z)) : apart < 0.25 * (min(size.x, size.z) + min(o.size.x, o.size.z))
    }
}

extension SurveyArchive {
    /// Murs et meubles des deux scans réunis, gardés avec le nouveau scan. Vide si aucun des deux n'en a.
    public func unite(rooms a: Capture, _ b: Capture, _ m: Joiner.Motion, for id: UUID) throws -> [RoomScan] {
        let first = loadKeptRooms(a.id).map { $0.posed(turn: Double(a.turn ?? 0), scale: a.factor) }
        let second = loadKeptRooms(b.id).map { $0.posed(turn: Double(b.turn ?? 0), scale: b.factor, by: m) }
        let all = RoomScan.united(first, second)
        if !all.isEmpty { try save(keptRooms: all, for: id) }
        return all
    }
    /// Cherche, parmi d'autres scans, celui qui montre la même pièce. Rien si aucun ne se superpose nettement.
    public func twin(of c: Capture, among others: [Capture]) throws -> (other: Capture, match: Joiner.Match)? {
        guard !others.isEmpty else { return nil }
        let base = try loadSkin(c.id, c.shape).scaled(c.factor)
        for o in others {
            try Task.checkCancellation()
            guard let s = try? loadSkin(o.id, o.shape).scaled(o.factor), let m = Joiner(base, s).guessed() else { continue }
            // Un scan complété contient l'ancien, au millimètre : les réunir n'apporterait rien.
            if m.gap > 0.002, m.gap < 0.04, m.common > 0.4 * min(base.area, s.area) { return (o, m) }
        }
        return nil
    }
}
