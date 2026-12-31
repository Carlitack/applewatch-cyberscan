import Foundation

extension FloorPlan {
    /// Un niveau en dessin vectoriel, à l'échelle 1/50. Un groupe par famille : on masque ou on recolore d'un clic dans Illustrator, Figma ou Inkscape.
    public func svg(storey: Int, name: String) -> String {
        let b = bounds(storey: storey), edge = 1.1, low = b.min - V2(edge, edge), size = b.max - b.min + V2(2 * edge, 2 * edge)
        // Une unité vaut un centimètre du bâtiment.
        func n(_ v: Double) -> String { String(format: "%.1f", v * 100) }
        func x(_ p: V2) -> String { n(p.x - low.x) }
        func y(_ p: V2) -> String { n(p.y - low.y) }
        func plain(_ s: String) -> String {
            String(s.unicodeScalars.filter { $0.value >= 32 }.map(Character.init)).replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func shape(_ p: [V2], closed: Bool = true) -> String { "<\(closed ? "polygon" : "polyline") points=\"\(p.map { "\(x($0)),\(y($0))" }.joined(separator: " "))\"/>\n" }
        func line(_ a: V2, _ c: V2, _ more: String = "") -> String { "<line x1=\"\(x(a))\" y1=\"\(y(a))\" x2=\"\(x(c))\" y2=\"\(y(c))\"\(more)/>\n" }
        func text(_ p: V2, _ s: String, _ size: Double, angle: Double = 0, _ more: String = "") -> String {
            let turn = abs(angle) < 1e-6 ? "" : " transform=\"rotate(\(String(format: "%.2f", angle * 180 / .pi)) \(x(p)) \(y(p)))\""
            return "<text x=\"\(x(p))\" y=\"\(y(p))\" font-size=\"\(n(size))\"\(turn)\(more)>\(plain(s))</text>\n"
        }
        func group(_ id: String, _ style: String, _ body: String) -> String { body.isEmpty ? "" : "<g id=\"\(id)\" \(style)>\n\(body)</g>\n" }

        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(String(format: "%.1f", size.x * 20))mm\" height=\"\(String(format: "%.1f", size.y * 20))mm\" viewBox=\"0 0 \(n(size.x)) \(n(size.y))\" font-family=\"Helvetica, Arial, sans-serif\">\n"
        out += "<title>\(plain(name)), niveau \(storey + 1)</title>\n"
        let own = rooms.filter { $0.storey == storey }
        out += group("sols", "fill=\"#f5f5f7\" stroke=\"none\"", own.filter { !$0.outline.isEmpty }.map { shape($0.outline) }.joined())
        out += group("epaisseurs", "fill=\"#c7c7cc\" stroke=\"none\"", solids(storey: storey).map { shape($0) }.joined())
        out += group("mobilier", "fill=\"none\" stroke=\"#8e8e93\" stroke-width=\"1\"", items.filter { $0.storey == storey }.flatMap { Symbols.lines(of: $0, on: self) }.map { shape($0.points, closed: $0.isClosed) }.joined())
        // Le mur s'arrête aux ouvertures : pas de trait blanc à cacher dessous.
        var solid = "", glass = "", leaf = ""
        for w in walls where w.storey == storey && w.length > 0 {
            let way = (w.end - w.start) / w.length
            var at = 0.0
            let cuts = openings.filter { $0.wall == w.id }.map { o -> (Double, Double) in let p = dotted(o.start - w.start, way), q = dotted(o.end - w.start, way); return (max(0, min(p, q)), min(w.length, max(p, q))) }.sorted { $0.0 < $1.0 }
            let dash = w.isSure ? "" : " stroke-dasharray=\"12 12\" stroke-linecap=\"butt\""
            for c in cuts { if c.0 - at > 0.005 { solid += line(w.start + way * at, w.start + way * c.0, dash) }; at = max(at, c.1) }
            if w.length - at > 0.005 { solid += line(w.start + way * at, w.end, dash) }
        }
        for o in openings where o.storey == storey && o.width > 0 {
            let side = V2(-(o.end - o.start).y, (o.end - o.start).x) / o.width * 0.025
            switch o.kind {
            case .window: glass += line(o.start + side, o.end + side) + line(o.start - side, o.end - side)
            case .door: leaf += line(o.start, o.end)
            case .opening: break
            }
        }
        out += group("murs", "stroke=\"#1c1c1e\" stroke-width=\"7\" stroke-linecap=\"square\"", solid)
        out += group("fenetres", "stroke=\"#1c1c1e\" stroke-width=\"1.5\"", glass)
        out += group("portes", "stroke=\"#007aff\" stroke-width=\"4\"", leaf)
        out += group("reseaux", "fill=\"none\" stroke=\"#ff9500\" stroke-width=\"2\"", routes.filter { $0.storey == storey }.map { shape(path(of: $0), closed: false) }.joined())
        out += group("equipements", "fill=\"#ffffff\" stroke=\"#af52de\" stroke-width=\"1.5\"", fixtures.filter { $0.storey == storey }.map { "<circle cx=\"\(x($0.position))\" cy=\"\(y($0.position))\" r=\"6\"><title>\(plain($0.kind.title))</title></circle>\n" }.joined())
        let centred = "text-anchor=\"middle\" dominant-baseline=\"central\""
        out += group("cotes", "fill=\"#3a3a3c\" \(centred)", walls.filter { $0.storey == storey && $0.length >= 0.5 }.map { w in let l = label(for: w, offset: 0.16); return text(l.position, Units.number(w.length, 2), 0.13, angle: l.angle) }.joined())
        out += group("pieces", "fill=\"#1c1c1e\" \(centred)", own.map { text($0.center - V2(0, 0.1), $0.name, 0.2, " font-weight=\"600\"") + text($0.center + V2(0, 0.13), Units.squareMetres($0.area), 0.16) }.joined())
        var outside = ""
        for isLevel in [true, false] {
            let m = marks(storey: storey, level: isLevel), away = (isLevel ? b.min.y : b.min.x) - 0.4
            func spot(_ v: Double) -> V2 { isLevel ? V2(v, away) : V2(away, v) }
            for (p, q) in zip(m, m.dropFirst()) {
                outside += line(spot(p), spot(q))
                if q - p > 0.45 { outside += text(spot((p + q) / 2) + (isLevel ? V2(0, -0.12) : V2(-0.12, 0)), Units.number(q - p, 2), 0.13, angle: isLevel ? 0 : -.pi / 2, " fill=\"#3a3a3c\" stroke=\"none\"") }
            }
            for v in m { outside += line(spot(v) + V2(-0.04, 0.04), spot(v) + V2(0.04, -0.04)) }
        }
        out += group("cotes-exterieures", "stroke=\"#3a3a3c\" stroke-width=\"1\" \(centred)", outside)
        return out + "</svg>\n"
    }
}
