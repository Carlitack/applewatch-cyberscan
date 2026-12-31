import Foundation

extension FloorPlan {
    /// Dessin 2D au format DXF R12, un calque par famille. Unité : le mètre. Les niveaux sont posés côte à côte.
    public var dxf: String {
        var out = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n0\nENDSEC\n0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n70\n9\n"
        for (name, color) in [("MURS", 7), ("PORTES", 3), ("FENETRES", 5), ("MOBILIER", 8), ("PIECES", 2), ("COTES", 1), ("EPAISSEURS", 9), ("EQUIPEMENTS", 6), ("RESEAUX", 30)] { out += "0\nLAYER\n2\n\(name)\n70\n0\n62\n\(color)\n6\nCONTINUOUS\n" }
        out += "0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        func n(_ v: Double) -> String { String(format: "%.4f", v) }
        func line(_ layer: String, _ a: V2, _ b: V2) { out += "0\nLINE\n8\n\(layer)\n10\n\(n(a.x))\n20\n\(n(-a.y))\n30\n0.0\n11\n\(n(b.x))\n21\n\(n(-b.y))\n31\n0.0\n" }
        func text(_ layer: String, _ p: V2, _ size: Double, _ angle: Double, _ s: String) {
            // R12 ne connaît pas l'UTF-8.
            let plain = s.folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "²", with: "2").unicodeScalars.map { $0.isASCII && $0.value >= 32 ? String($0) : "?" }.joined()
            out += "0\nTEXT\n8\n\(layer)\n10\n\(n(p.x))\n20\n\(n(-p.y))\n30\n0.0\n40\n\(n(size))\n1\n\(plain)\n50\n\(n(angle))\n72\n1\n11\n\(n(p.x))\n21\n\(n(-p.y))\n31\n0.0\n"
        }
        var shift = V2.zero
        for s in storeys {
            for w in walls where w.storey == s {
                line("MURS", w.start + shift, w.end + shift)
                if w.length >= 0.4 { let l = label(for: w, offset: 0.18); text("COTES", l.position + shift, 0.12, -l.angle * 180 / .pi, Units.number(w.length, 2)) }
            }
            for o in openings where o.storey == s { line(o.kind == .window ? "FENETRES" : "PORTES", o.start + shift, o.end + shift) }
            for p in solids(storey: s) { for k in p.indices { line("EPAISSEURS", p[k] + shift, p[(k + 1) % p.count] + shift) } }
            for f in fixtures where f.storey == s {
                let c = f.position + shift
                out += "0\nCIRCLE\n8\nEQUIPEMENTS\n10\n\(n(c.x))\n20\n\(n(-c.y))\n30\n0.0\n40\n0.0600\n"
                text("EQUIPEMENTS", c + V2(0, 0.2), 0.1, 0, f.kind.mark)
            }
            for r in routes where r.storey == s {
                let p = path(of: r)
                for (a, b) in zip(p, p.dropFirst()) { line("RESEAUX", a + shift, b + shift) }
                if p.count > 1 { text("RESEAUX", (p[0] + p[1]) / 2 + shift + V2(0, -0.08), 0.1, 0, "\(r.kind.title) \(Units.metres(run(of: r).total))") }
            }
            for i in items where i.storey == s { let c = i.corners; for k in 0..<4 { line("MOBILIER", c[k] + shift, c[(k + 1) % 4] + shift) } }
            for r in rooms where r.storey == s { text("PIECES", r.center + shift, 0.18, 0, "\(r.name) \(Units.squareMetres(r.area))") }
            shift.x += bounds(storey: s).max.x + 2
        }
        return out + "0\nENDSEC\n0\nEOF\n"
    }

    /// Place d'une cote, le long du mur et dans sa pièce : deux pièces voisines ne se gênent pas. Lisible sans tourner la tête.
    public func label(for w: Wall, offset: Double) -> (position: V2, angle: Double) {
        let d = w.end - w.start, middle = (w.start + w.end) / 2
        var normal = w.length > 0 ? V2(-d.y, d.x) / w.length : V2(0, 1)
        if let r = rooms.first(where: { $0.id == w.room }), !Polygon.contains(r.outline, middle + normal * 0.1) { normal = -normal }
        var a = atan2(d.y, d.x)
        if a > .pi / 2 + 1e-6 { a -= .pi } else if a <= -.pi / 2 + 1e-6 { a += .pi }
        return (middle + normal * offset, a)
    }

    /// Tableau des mesures pour un tableur français : point-virgule et virgule décimale.
    public var csv: String {
        // Un nom qui commence par = + - @ serait lu comme une formule.
        func cell(_ s: String) -> String { "\"" + (s.first.map { "=+-@".contains($0) } == true ? "'" : "") + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var out = "Niveau;Pièce;Surface (m²);Périmètre (m);Hauteur (m);Volume (m³);Contour complet\n"
        for r in rooms { out += "\(r.storey + 1);\(cell(r.name));\(Units.number(r.area, 2));\(Units.number(r.perimeter, 2));\(Units.number(r.height, 2));\(Units.number(volume(of: r), 2));\(r.isComplete ? "oui" : "non")\n" }
        let sloped = rooms.compactMap { r in headroom(of: r.id).map { (r, $0) } }
        if !sloped.isEmpty {
            out += "\nNiveau;Pièce;Sol sous 1,80 m (m²);Marge (m²);Sol restant (m²);Plafond le plus bas (m);Plafond le plus haut (m);Pente (°)\n"
            for (r, h) in sloped { out += "\(r.storey + 1);\(cell(r.name));" + [h.low, h.margin, r.area - h.low, h.lowest, h.highest].map { Units.number($0, 2) }.joined(separator: ";") + ";\(h.slope.map { Units.number($0, 0) } ?? "")\n" }
        }
        out += "\nNiveau;Pièce;Élément;Longueur (m);Hauteur (m);Marge estimée (m);Défauts à vérifier\n"
        for r in rooms {
            for (i, w) in walls(of: r.id).enumerated() { out += "\(r.storey + 1);\(cell(r.name));Mur \(i + 1)\(w.isCurved ? " (corde)" : "");\(Units.number(w.length, 3));\(Units.number(w.height, 3));\(isEdited(w.id) ? "" : Units.number(margin(wall: w.id), 3));\(cell(((isEdited(w.id) ? ["modifié à la main"] : []) + flaws(of: w.id)).joined(separator: ", ")))\n" }
            let ground = flaws(of: r.id)
            if !ground.isEmpty { out += "\(r.storey + 1);\(cell(r.name));Sol;;;;\(cell(ground.joined(separator: ", ")))\n" }
            for o in openings where o.room == r.id { out += "\(r.storey + 1);\(cell(r.name));\(o.kind.title);\(Units.number(o.width, 3));\(Units.number(o.height, 3));\(isEdited(o.id) ? "" : Units.number(margin(opening: o), 3));\(isEdited(o.id) ? cell("saisi à la main") : "")\n" }
        }
        if !fixtures.isEmpty {
            out += "\nNiveau;Pièce;Équipement;Hauteur du sol (m);Distance au coin (m);Note\n"
            for r in rooms { for f in fixtures where f.room == r.id { out += "\(r.storey + 1);\(cell(r.name));\(f.kind.title);\(Units.number(f.height, 2));\(corner(of: f).map { Units.number($0, 2) } ?? "");\(cell(f.note))\n" } }
        }
        if !routes.isEmpty {
            out += "\nNiveau;Trajet;À l'horizontale (m);Montées et descentes (m);Total (m);Hauteur du passage (m);Note\n"
            for r in routes { let l = run(of: r); out += "\(r.storey + 1);\(cell(title(route: r)));" + [l.flat, l.vertical, l.total, r.height].map { Units.number($0, 2) }.joined(separator: ";") + ";\(cell(r.note))\n" }
            out += "\nTrajets;Nombre;Longueur (m);À commander, avec 10 % de chutes (m)\n"
            for x in supplies { out += "\(x.kind.title);\(x.count);\(Units.number(x.length, 2));\(Units.number(x.ordered, 2))\n" }
        }
        out += "\nNiveau;Pièce;Sol (m²);Plafond (m²);Murs sans les ouvertures (m²);Ouvertures (m²);Plinthes (m);Tour du plafond (m)\n"
        for t in takeoffs { out += "\(t.storey + 1);\(cell(t.name));" + [t.floor, t.ceiling, t.walls, t.holes, t.skirting, t.coving].map { Units.number($0, 2) }.joined(separator: ";") + "\n" }
        let rows = holeRows
        guard !rows.isEmpty else { return out }
        out += "\nRepère;Niveau;Ouverture;Pièces;Largeur (m);Hauteur (m);Bas au-dessus du sol (m);Surface (m²);Marge estimée (m)\n"
        for h in rows { out += "\(h.mark);\(h.storey + 1);\(h.kind.title);\(cell(h.rooms.joined(separator: " / ")));" + [h.width, h.height, h.sill, h.area].map { Units.number($0, 2) }.joined(separator: ";") + ";\(h.margin.map { Units.number($0, 3) } ?? "")\n" }
        return out
    }
}
