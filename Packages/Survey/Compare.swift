import Foundation

/// Ce qui a changé entre deux scans du même endroit. Rien n'est annoncé en dessous de l'écart que deux scans ont déjà entre eux.
public struct Comparison: Sendable {
    public enum State: UInt8, CaseIterable, Sendable, Identifiable {
        case same, added, removed, unknown
        public var id: UInt8 { rawValue }
        public var title: String { switch self { case .same: "Pareil"; case .added: "Avancé ou ajouté"; case .removed: "Reculé ou enlevé"; case .unknown: "Vu une seule fois" } }
    }
    /// Un endroit qui a changé.
    public struct Change: Sendable, Equatable, Identifiable {
        public let id: Int
        public var isAdded: Bool
        public var centre: V3
        /// Largeur, hauteur et profondeur de la boîte qui le contient, dans le sens des murs.
        public var size: V3
        /// Surface vue, déplacement habituel et volume, en mètres.
        public var area: Double, shift: Double, volume: Double
        /// Hauteur du milieu au-dessus du sol.
        public var height: Double
        public var title: String { isAdded ? "Ajouté ou avancé" : "Enlevé ou reculé" }
        public var detail: String {
            let s = [size.x, size.z].sorted(by: >)
            // Une plaque ou un enduit : seul le déplacement compte.
            guard shift >= 0.1 else { return "\(Units.number(area, area < 1 ? 2 : 1)) m², de \(Units.number(shift * 100, 0)) cm, à \(Units.metres(max(0, height))) du sol" }
            return "Environ \(Units.number(s[0], 2)) × \(Units.number(s[1], 2)) × \(Units.number(size.y, 2)) m de haut, à \(Units.metres(max(0, height))) du sol"
        }
    }

    /// Le second scan, dans le repère du premier.
    public let after: Skin
    /// Pour chaque point du second scan : son état, et son déplacement depuis le premier. Positif vers l'intérieur de la pièce.
    public let states: [State], gaps: [Float]
    public let changes: [Change]
    /// Part du second scan que le premier avait aussi vue.
    public let compared: Double
    /// Écart habituel là où rien n'a bougé : la précision de cette comparaison.
    public let noise: Double

    static let step: Float = 0.04, reach: Float = 1.5

    /// `after` est déjà posé dans le repère de `before`. Les niveaux de fiabilité donnent la marge à chaque endroit.
    public init(_ before: Skin, _ after: Skin, quality old: Quality, _ fresh: Quality, shapes: (Capture.Shape, Capture.Shape) = (.scanned, .scanned)) {
        self.after = after
        let n = after.positions.count
        guard n > 0, !before.isEmpty else { states = [State](repeating: .unknown, count: n); gaps = [Float](repeating: .nan, count: n); changes = []; compared = 0; noise = 0; return }

        // Un point de mesure par carreau de 4 cm et par direction : assez pour tout voir, et chacun fait la moyenne de ses voisins.
        struct Key: Hashable { var x: Int32, y: Int32, z: Int32, side: Int8 }
        var place: [Key: Int32] = [:], cores: [(key: Key, at: F3, look: F3, count: Float, grade: Int)] = [], mine = [Int32](repeating: 0, count: n)
        for i in 0..<n {
            let p = after.positions[i], q = after.normals[i], c = p / Self.step, m = SIMD3(abs(q.x), abs(q.y), abs(q.z))
            let axis = m.x >= m.y && m.x >= m.z ? 0 : m.y >= m.z ? 1 : 2
            let k = Key(x: Int32(c.x.rounded(.down)), y: Int32(c.y.rounded(.down)), z: Int32(c.z.rounded(.down)), side: Int8(axis * 2 + (q[axis] > 0 ? 1 : 0)))
            let g = i < fresh.grades.count ? fresh.grades[i].rawValue : 2
            if let j = place[k] {
                cores[Int(j)].at += p; cores[Int(j)].look += q; cores[Int(j)].count += 1; cores[Int(j)].grade = max(cores[Int(j)].grade, g); mine[i] = j
            } else { let j = Int32(cores.count); place[k] = j; cores.append((k, p, q, 1, g)); mine[i] = j }
        }
        for i in cores.indices { cores[i].at /= cores[i].count }
        let list = cores, a = Cells(before, side: 0.05), b = Cells(after, side: 0.05), most = Quality.Grade.allCases.map { (Float(Quality.gap($0, shapes.0).most), Float(Quality.gap($0, shapes.1).most)) }
        let found: [(state: State, gap: Float, deep: Float)] = Painter.gathered(list.count) { i in
            let c = list[i]
            // Direction de la surface alentour : un seul point penche au gré du bruit.
            var look = F3.zero, l = length(c.look)
            guard l > 0 else { return (.unknown, .nan, 0) }
            let first = c.look / l
            b.each(around: c.at, within: 0.06) { k, _ in let q = after.normals[k]; if dotted(q, first) > 0.5 { look += q } }
            l = length(look)
            let n = l > 0 ? look / l : first
            guard let own = Self.layer(b, after, c.at, n, facing: 1) else { return (.unknown, .nan, 0) }
            guard let old1 = Self.before(a, before, c.at + n * own.at, n) else { return (.unknown, .nan, 0) }
            let gap = -old1.at, g = old1.index < old.grades.count ? old.grades[old1.index].rawValue : 2, e = (most[g].0, most[c.grade].1), margin = (e.0 * e.0 + e.1 * e.1).squareRoot()
            guard gap > margin else { return (gap < -margin ? .removed : .same, gap, abs(gap)) }
            // Un meuble au milieu de la pièce s'arrête à son autre face, pas au mur du fond.
            var d: Float = 0.04
            while d < gap {
                if let h = Self.layer(b, after, c.at - n * d, n, facing: -1) { return (.added, gap, max(0.01, min(gap, d - h.at))) }
                d += 0.04
            }
            return (.added, gap, gap)
        }

        // Des points voisins qui ont bougé dans le même sens forment un seul changement. Un point tout seul n'est que du bruit.
        struct Cell: Hashable { var x: Int32, y: Int32, z: Int32 }
        var room: [Cell: [Int32]] = [:]
        for (i, c) in list.enumerated() where found[i].state == .added || found[i].state == .removed { room[Cell(x: c.key.x, y: c.key.y, z: c.key.z), default: []].append(Int32(i)) }
        var group = [Int32](repeating: -1, count: list.count), members: [[Int]] = []
        for i in list.indices where (found[i].state == .added || found[i].state == .removed) && group[i] < 0 {
            var queue = [i], next = 0
            group[i] = Int32(members.count)
            while next < queue.count {
                let k = list[queue[next]].key
                next += 1
                for x in -2...2 { for y in -2...2 { for z in -2...2 {
                    for j in room[Cell(x: k.x + Int32(x), y: k.y + Int32(y), z: k.z + Int32(z))] ?? [] where group[Int(j)] < 0 && found[Int(j)].state == found[i].state { group[Int(j)] = Int32(members.count); queue.append(Int(j)) }
                } } }
            }
            members.append(queue)
        }
        let areas = Self.areas(after, mine, list.count), ground = Self.floor(before)
        var boxes: [(low: F3, high: F3, isAdded: Bool, members: [Int])] = []
        for g in members {
            let area = g.reduce(0.0) { $0 + areas[$1] }
            guard g.count >= 8, area >= 0.01 else { continue }
            var low = F3(repeating: .infinity), high = -low
            for i in g { for p in [list[i].at, list[i].at - list[i].look / max(length(list[i].look), 1e-9) * (found[i].gap < 0 ? -1 : 1) * found[i].deep] { low = pointwiseMin(low, p); high = pointwiseMax(high, p) } }
            boxes.append((low, high, found[g[0]].state == .added, g))
        }
        // Le dossier et l'assise d'une même chaise se touchent presque : un seul objet.
        var isMerging = true
        while isMerging {
            isMerging = false
            search: for i in boxes.indices { for j in boxes.indices where j > i && boxes[i].isAdded == boxes[j].isAdded {
                guard all(boxes[i].low - 0.05 .<= boxes[j].high), all(boxes[j].low .<= boxes[i].high + 0.05) else { continue }
                boxes[i] = (pointwiseMin(boxes[i].low, boxes[j].low), pointwiseMax(boxes[i].high, boxes[j].high), boxes[i].isAdded, boxes[i].members + boxes[j].members)
                boxes.remove(at: j)
                isMerging = true
                break search
            } }
        }
        var kept: [Change] = []
        for b in boxes {
            let area = b.members.reduce(0.0) { $0 + areas[$1] }, shifts = b.members.map { Double(found[$0].deep) }.sorted(), shift = shifts[shifts.count / 2]
            guard area >= 0.02 else { continue }
            // Deux faces d'un même objet comptent le même volume : on remplit des petits cubes, chacun une fois.
            var cubes: Set<Cell> = []
            for i in b.members {
                let c = list[i], n = c.look / max(length(c.look), 1e-9), d = found[i].gap < 0 ? -found[i].deep : found[i].deep, steps = max(1, Int(abs(d) / 0.02))
                for s in 0..<steps { let p = (c.at - n * d * ((Float(s) + 0.5) / Float(steps))) / 0.05; cubes.insert(Cell(x: Int32(p.x.rounded(.down)), y: Int32(p.y.rounded(.down)), z: Int32(p.z.rounded(.down)))) }
            }
            let sum = b.members.reduce(0.0) { $0 + areas[$1] * Double(found[$1].deep) }
            kept.append(Change(id: 0, isAdded: b.isAdded, centre: V3((b.low + b.high) / 2), size: V3(b.high - b.low), area: area, shift: shift, volume: min(sum, Double(cubes.count) * 0.000_125), height: Double((b.low.y + b.high.y) / 2 - ground)))
        }
        kept.sort { $0.volume > $1.volume }
        changes = kept.enumerated().map { let c = $0.element; return Change(id: $0.offset + 1, isAdded: c.isAdded, centre: c.centre, size: c.size, area: c.area, shift: c.shift, volume: c.volume, height: c.height) }

        // Les couleurs ne montrent que ce que la liste annonce.
        var isTold = [Bool](repeating: false, count: list.count)
        for b in boxes { for i in b.members { isTold[i] = true } }
        states = mine.map { let f = found[Int($0)].state; return f == .same || f == .unknown || isTold[Int($0)] ? f : .same }
        gaps = mine.map { found[Int($0)].gap }
        let total = areas.reduce(0, +), known = list.indices.reduce(0.0) { $0 + (found[$1].state == .unknown ? 0 : areas[$1]) }, still = list.indices.filter { found[$0].state == .same }.map { abs(Double(found[$0].gap)) }.sorted()
        compared = total > 0 ? known / total : 0
        noise = still.isEmpty ? 0 : still[still.count / 2]
    }

    /// Hauteur moyenne, le long de `n`, des points tournés du même côté (1) ou à l'envers (-1) dans un petit cylindre autour de `p`.
    @inline(__always) private static func layer(_ c: Cells, _ s: Skin, _ p: F3, _ n: F3, facing: Float) -> (at: Float, index: Int)? {
        var sum: Float = 0, count = 0, best = Float.infinity, index = 0
        c.each(around: p, within: 0.05) { k, e in
            guard dotted(s.normals[k], n) * facing > 0.5 else { return }
            let t = dotted(e, n), d = dotted(e, e)
            guard d - t * t < 0.0016 else { return }
            sum += t; count += 1
            if d < best { best = d; index = k }
        }
        return count >= 3 ? (sum / Float(count), index) : nil
    }
    /// Où était cette surface avant : tout près si rien n'a bougé, sinon la première surface tournée du même côté, devant ou derrière.
    private static func before(_ c: Cells, _ s: Skin, _ p: F3, _ n: F3) -> (at: Float, index: Int)? {
        if let h = layer(c, s, p, n, facing: 1) { return h }
        var found: (at: Float, index: Int)?
        for way in [Float(1), -1] {
            var d = Float(0)
            while d < reach {
                // Une surface qui tourne le dos ferme le passage : derrière elle, le premier scan ne parlait pas de cet endroit.
                if layer(c, s, p + n * way * d, n, facing: -1) != nil { break }
                if let h = layer(c, s, p + n * way * d, n, facing: 1) {
                    let at = way * d + h.at
                    if abs(at) < abs(found?.at ?? .infinity) { found = (at, h.index) }
                    break
                }
                d += 0.04
            }
        }
        return found
    }
    private static func areas(_ s: Skin, _ mine: [Int32], _ n: Int) -> [Double] {
        var out = [Double](repeating: 0, count: n)
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let t = (Int(s.triangles[i]), Int(s.triangles[i + 1]), Int(s.triangles[i + 2])), a = s.positions[t.0], third = Double(length(crossed(s.positions[t.1] - a, s.positions[t.2] - a))) / 6
            for k in [t.0, t.1, t.2] { out[Int(mine[k])] += third }
        }
        return out
    }
    /// Sol : la plus grande surface tournée vers le haut parmi les plus basses.
    static func floor(_ s: Skin) -> Float {
        let up = s.positions.indices.filter { s.normals[$0].y > 0.8 }.map { s.positions[$0].y }.sorted()
        return up.isEmpty ? s.bounds.min.y : up[up.count / 20]
    }

    /// Tableau des changements, pour un tableur français.
    public var csv: String {
        var out = "N°;Changement;Largeur (m);Profondeur (m);Hauteur (m);Milieu au-dessus du sol (m);Surface vue (m²);Déplacement habituel (m);Volume approché (m³)\n"
        for c in changes { out += "\(c.id);\(c.title);" + [c.size.x, c.size.z, c.size.y, c.height, c.area, c.shift].map { Units.number($0, 2) }.joined(separator: ";") + ";\(Units.number(c.volume, 3))\n" }
        return out + "\nPart du second scan comparée;\(Units.number(compared * 100, 0)) %\nÉcart habituel là où rien n'a bougé (m);\(Units.number(noise, 3))\n"
    }
    /// Couleur de chaque état : orange et bleu se distinguent aussi quand on voit mal le rouge et le vert.
    public static func colour(_ s: State) -> SIMD4<UInt8> { switch s { case .same: [196, 200, 205, 255]; case .added: [245, 130, 32, 255]; case .removed: [38, 120, 230, 255]; case .unknown: [92, 98, 108, 255] } }
    /// Le second scan aux couleurs de la comparaison, à partager ou à afficher.
    public var painted: Skin {
        var s = after
        for i in s.colours.indices { s.colours[i] = Self.colour(states[i]) }
        return s
    }
}
