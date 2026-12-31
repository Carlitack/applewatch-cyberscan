import Foundation

/// Plan au format de Sweet Home 3D, logiciel libre d'aménagement : murs, pièces, portes, fenêtres, meubles, équipements et trajets.
/// Écrit d'après la définition publique du format. Unité : le centimètre, y vers le bas comme ici, un mur est donné par son axe.
struct SweetHome {
    /// Mur dont l'autre face n'a pas été scannée : épaisseur supposée, celle d'un mur extérieur courant.
    static let assumed = 0.2
    private var out = "", wallCount = 0

    /// Archive prête à ouvrir.
    static func write(_ plan: FloorPlan, name: String, to url: URL) throws {
        var s = SweetHome()
        s.home(plan, name)
        let xml = Data(s.out.utf8)
        try Zip.write([("Home.xml", { xml })] + models.map { m in (m.name, { m.data }) }, to: url)
    }
    static func xml(_ plan: FloorPlan, name: String) -> String { var s = SweetHome(); s.home(plan, name); return s.out }

    // MARK: Formes

    private static let models: [(name: String, data: Data)] = [
        ("0", Data(base64Encoded: icon) ?? Data()),
        ("1", obj([(.zero, V3(1, 1, 1))])),
        // Porte : bâti et vantail. Fenêtre : bâti, vitre et montant. Passage : un simple tour. La hauteur est y, l'épaisseur du mur z.
        ("2", obj(frame(0.05) + [(V3(0.05, 0, 0.4), V3(0.95, 0.975, 0.6))])),
        ("3", obj(frame(0.05, isWhole: true) + [(V3(0.05, 0.05, 0.47), V3(0.95, 0.95, 0.53)), (V3(0.48, 0.05, 0.4), V3(0.52, 0.95, 0.6))])),
        ("4", obj(frame(0.01))),
    ]
    private static func frame(_ e: Double, isWhole: Bool = false) -> [(V3, V3)] {
        [(.zero, V3(e, 1, 1)), (V3(1 - e, 0, 0), V3(1, 1, 1)), (V3(e, 1 - e / 2, 0), V3(1 - e, 1, 1))] + (isWhole ? [(V3(e, 0, 0), V3(1 - e, e, 1))] : [])
    }
    /// Des boîtes, dans un cube d'un mètre : le logiciel les étire à la taille de l'objet.
    private static func obj(_ boxes: [(V3, V3)]) -> Data {
        var s = "# CYBER WATCH\n", n = 1
        func f(_ v: Double) -> String { String(format: "%.4f", v) }
        for (a, b) in boxes {
            for k in 0..<8 { s += "v \(f(k & 1 == 0 ? a.x : b.x)) \(f(k & 2 == 0 ? a.y : b.y)) \(f(k & 4 == 0 ? a.z : b.z))\n" }
            // Faces tournées vers l'extérieur.
            for q in [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]] { s += "f " + q.map { String(n + $0) }.joined(separator: " ") + "\n" }
            n += 8
        }
        return Data(s.utf8)
    }
    private static let icon = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAJUlEQVR42mNgoAZwc3P7Tw5GMeDEiRMk4VEDRg0YrgZQlJkoAQCk2j+DN/UU0gAAAABJRU5ErkJggg=="

    // MARK: Fiche

    private static func text(_ s: String) -> String {
        s.unicodeScalars.map { c -> String in
            switch c {
            case "&": "&amp;"
            case "<": "&lt;"
            case ">": "&gt;"
            case "\"": "&quot;"
            // Interdits en XML 1.0.
            case _ where c.value < 32: " "
            default: String(c)
            }
        }.joined()
    }
    private static func cm(_ v: Double) -> String { String(format: "%.2f", v * 100) }
    private static func at(_ p: V2) -> String { "x=\"\(cm(p.x))\" y=\"\(cm(p.y))\"" }

    private mutating func home(_ plan: FloorPlan, _ name: String) {
        let storeys = plan.storeys, floors = storeys.map { s in plan.rooms.filter { $0.storey == s } }
        let bases = floors.map { $0.map(\.base).min() ?? 0 }, heights = floors.map { $0.map(\.height).max() ?? 2.5 }
        out = "<?xml version='1.0'?>\n<home version=\"7200\" name=\"\(Self.text(name))\" camera=\"topCamera\" wallHeight=\"\(Self.cm(heights.first ?? 2.5))\"\(storeys.isEmpty ? "" : " selectedLevel=\"n0\"")>\n"
        for i in storeys.indices {
            // Entre deux niveaux, le plancher prend ce qui reste.
            let thick = i == 0 ? 0.12 : min(0.8, max(0.01, bases[i] - bases[i - 1] - heights[i - 1]))
            out += "<level id=\"n\(i)\" name=\"Niveau \(storeys[i] + 1)\" elevation=\"\(Self.cm(bases[i]))\" floorThickness=\"\(Self.cm(thick))\" height=\"\(Self.cm(heights[i]))\" elevationIndex=\"\(i)\"/>\n"
        }
        for i in storeys.indices { pieces(plan, storeys[i], "n\(i)", bases[i]) }
        for i in storeys.indices { walls(plan, storeys[i], "n\(i)", heights[i]) }
        for i in storeys.indices {
            for r in floors[i] where r.outline.count > 2 {
                out += "<room level=\"n\(i)\" name=\"\(Self.text(r.name))\" areaVisible=\"true\">" + r.outline.map { "<point \(Self.at($0))/>" }.joined() + "</room>\n"
            }
        }
        for i in storeys.indices {
            for r in plan.routes where r.storey == storeys[i] {
                out += "<polyline level=\"n\(i)\" thickness=\"2\" color=\"\(Self.colour(r.kind))\" joinStyle=\"ROUND\" elevation=\"\(Self.cm(r.height))\">" + plan.path(of: r).map { "<point \(Self.at($0))/>" }.joined() + "</polyline>\n"
            }
        }
        for i in storeys.indices {
            for f in plan.fixtures where f.storey == storeys[i] {
                out += "<label level=\"n\(i)\" \(Self.at(f.position))><textStyle fontSize=\"14\" bold=\"true\"/><text>\(Self.text(f.kind.mark))</text></label>\n"
            }
        }
        out += "</home>\n"
    }
    /// Rouge, vert et bleu, après deux chiffres d'opacité.
    private static func colour(_ k: FloorPlan.Route.Kind) -> String {
        switch k {
        case .electricity: "FFE0A000"; case .data: "FF7050D0"; case .cold: "FF2070E0"; case .hot: "FFD03030"
        case .drain: "FF806040"; case .heating: "FFE06020"; case .gas: "FFB0B000"; case .air: "FF40A0A0"
        }
    }

    private mutating func wall(_ level: String, _ a: V2, _ b: V2, thickness t: Double, height: Double) {
        guard norm(b - a) > 0.01, t > 0.005 else { return }
        out += "<wall id=\"m\(wallCount)\" level=\"\(level)\" xStart=\"\(Self.cm(a.x))\" yStart=\"\(Self.cm(a.y))\" xEnd=\"\(Self.cm(b.x))\" yEnd=\"\(Self.cm(b.y))\" height=\"\(Self.cm(height))\" thickness=\"\(Self.cm(t))\"/>\n"
        wallCount += 1
    }
    /// Un mur entre deux pièces n'est écrit qu'une fois ; le reste de chaque face est un mur extérieur.
    private mutating func walls(_ plan: FloorPlan, _ storey: Int, _ level: String, _ tall: Double) {
        for f in plan.traces.fills where f.storey == storey && f.outline.count == 4 {
            let o = f.outline
            wall(level, (o[0] + o[3]) / 2, (o[1] + o[2]) / 2, thickness: norm(o[3] - o[0]), height: tall)
        }
        for w in plan.walls where w.storey == storey && w.length > 0 && plan.traces.faces[w.id] == nil {
            guard let n = plan.outward(w.id), let r = plan.rooms.first(where: { $0.id == w.room }) else { continue }
            let u = (w.end - w.start) / w.length, shared = (plan.backs[w.id] ?? []).filter { plan.traces.faces[$0.wall] == nil }.sorted { $0.from < $1.from }
            for b in shared where w.id.uuidString < b.wall.uuidString {
                wall(level, w.start + u * b.from + n * (b.thickness / 2), w.start + u * b.to + n * (b.thickness / 2), thickness: b.thickness, height: w.height)
            }
            let known = plan.thickness(of: w.id), t = known ?? Self.assumed
            var x = 0.0, gaps: [(Double, Double)] = []
            for b in shared { if b.from - x > 0.01 { gaps.append((x, b.from)) }; x = max(x, b.to) }
            if w.length - x > 0.01 { gaps.append((x, w.length)) }
            for (a, b) in gaps {
                // Aux coins saillants, le mur continue jusqu'à la face extérieure du voisin.
                let before = a > 0 || Polygon.contains(r.outline, w.start - u * 0.05 - n * 0.02) ? 0 : t, after = b < w.length || Polygon.contains(r.outline, w.end + u * 0.05 - n * 0.02) ? 0 : t
                wall(level, w.start + u * (a - before) + n * (t / 2), w.start + u * (b + after) + n * (t / 2), thickness: t, height: w.height)
            }
        }
    }

    private mutating func piece(_ tag: String, _ level: String, _ name: String, _ model: Int, _ p: V2, angle: Double, elevation: Double, size: V3, _ more: String = "") {
        guard size.x > 0.005, size.y > 0.005, size.z > 0.005 else { return }
        out += "<\(tag) level=\"\(level)\" name=\"\(Self.text(name))\" \(Self.at(p)) angle=\"\(String(format: "%.5f", angle))\" elevation=\"\(Self.cm(max(0, elevation)))\" width=\"\(Self.cm(size.x))\" depth=\"\(Self.cm(size.y))\" height=\"\(Self.cm(size.z))\" model=\"\(model)\" icon=\"0\"\(more)/>\n"
    }
    private mutating func pieces(_ plan: FloorPlan, _ storey: Int, _ level: String, _ base: Double) {
        for i in plan.items where i.storey == storey { piece("pieceOfFurniture", level, plan.title(of: i), 1, i.center, angle: i.angle, elevation: i.base - base, size: V3(i.size.x, i.size.y, i.height)) }
        var seen: Set<UUID> = []
        for o in plan.openings where o.storey == storey && o.width > 0 && !seen.contains(o.id) {
            seen.insert(o.id)
            if let q = plan.counterpart(of: o.id) { seen.insert(q) }
            let t = o.wall.flatMap { plan.thickness(of: $0) } ?? Self.assumed, n = o.wall.flatMap { plan.outward($0) } ?? .zero, d = o.end - o.start
            // Dans l'épaisseur du mur, sur son axe. La découpe prend tout le rectangle.
            piece("doorOrWindow", level, o.kind.title, o.kind == .door ? 2 : o.kind == .window ? 3 : 4, (o.start + o.end) / 2 + n * (t / 2), angle: atan2(d.y, d.x), elevation: o.base - base, size: V3(o.width, t, o.height),
                  " doorOrWindow=\"true\" cutOutShape=\"M0,0 h1 v1 h-1 z\"")
        }
    }
}

extension Building {
    /// Fichier pour Sweet Home 3D, à ouvrir sur un ordinateur.
    public func writeSweetHome(to url: URL) throws { try SweetHome.write(plan, name: name, to: url) }
}
