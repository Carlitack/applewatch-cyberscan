import CyberDesign
import Survey
import SwiftUI
import UIKit

/// Dessin du plan, le même à l'écran et dans le PDF. Le contexte UIKit doit être actif.
enum PlanDrawing {
    struct Style {
        var floor: UIColor, wall: UIColor, ink: UIColor, item: UIColor, solid: UIColor, door: UIColor, window: UIColor, line: CGFloat, text: CGFloat
        /// Équipements ajoutés à la main.
        var fixture = UIColor.systemYellow
        /// Fond de la feuille, sous les cotes.
        var halo = UIColor(CW.surface)
        /// Teinte légère par type de pièce.
        var isTinted = false
        /// Cotes extérieures, échelle et nord autour du dessin.
        var isFramed = false
        private static func tone(_ light: CGFloat, _ dark: CGFloat) -> UIColor { UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? dark : light, alpha: 1) } }
        static let screen = Style(floor: tone(0.965, 0.16), wall: tone(0.13, 0.95), ink: UIColor(CW.secondary), item: tone(0.62, 0.45), solid: tone(0.45, 0.62), door: UIColor(CW.tint), window: .systemCyan, line: 4, text: 11, halo: tone(0.965, 0.16), isTinted: true)
        /// Vignette : la forme seule, un texte y serait illisible.
        static let thumbnail = Style(floor: tone(0.9, 0.24), wall: tone(0.2, 0.95), ink: .clear, item: .clear, solid: tone(0.45, 0.62), door: UIColor(CW.tint), window: .systemCyan, line: 1.8, text: 0)
        static let print = Style(floor: UIColor(white: 0.975, alpha: 1), wall: .black, ink: UIColor(white: 0.25, alpha: 1), item: UIColor(white: 0.6, alpha: 1), solid: UIColor(white: 0.35, alpha: 1), door: UIColor(red: 0, green: 0.35, blue: 0.75, alpha: 1), window: UIColor(red: 0.1, green: 0.55, blue: 0.75, alpha: 1),
                                 line: 2.4, text: 7.5, fixture: UIColor(red: 0.65, green: 0.2, blue: 0, alpha: 1), halo: .white, isTinted: true, isFramed: true)
    }

    /// Points par mètre pour que le niveau tienne dans la zone.
    static func fit(_ plan: FloorPlan, _ storey: Int, in size: CGSize) -> CGFloat {
        let b = plan.bounds(storey: storey)
        return min(size.width / max(b.max.x - b.min.x, 0.5), size.height / max(b.max.y - b.min.y, 0.5))
    }

    static func draw(_ plan: FloorPlan, storey: Int, in area: CGRect, perMetre k: CGFloat, style s: Style, selected: UUID? = nil, around centre: V2? = nil, pins: [Pin] = []) {
        let b = plan.bounds(storey: storey), middle = centre ?? (b.min + b.max) / 2
        func at(_ p: V2) -> CGPoint { CGPoint(x: area.midX + (p.x - middle.x) * k, y: area.midY + (p.y - middle.y) * k) }
        func path(_ p: [V2], closed: Bool) -> UIBezierPath {
            let r = UIBezierPath()
            for (i, q) in p.enumerated() { i == 0 ? r.move(to: at(q)) : r.addLine(to: at(q)) }
            if closed, !p.isEmpty { r.close() }
            return r
        }
        func stroke(_ p: UIBezierPath, _ c: UIColor, _ width: CGFloat) { c.setStroke(); p.lineWidth = width; p.stroke() }

        for r in plan.rooms where r.storey == storey {
            let p = path(r.outline, closed: true)
            s.floor.setFill(); p.fill()
            if s.isTinted { tint(plan.use(of: r)).withAlphaComponent(0.1).setFill(); p.fill() }
        }
        // Plafond à 1,80 m : en deçà, le sol ne compte plus dans la surface.
        for r in plan.rooms where r.storey == storey {
            guard let h = plan.headroom(of: r.id), !h.line.isEmpty else { continue }
            let p = UIBezierPath()
            for i in stride(from: 0, to: h.line.count - 1, by: 2) { p.move(to: at(h.line[i])); p.addLine(to: at(h.line[i + 1])) }
            stroke(p, UIColor(CW.orange), max(1, s.line * 0.35))
        }
        for p in plan.solids(storey: storey) { s.solid.setFill(); path(p, closed: true).fill() }
        for i in plan.items where i.storey == storey && s.item != .clear {
            for l in Symbols.lines(of: i, on: plan) { stroke(path(l.points, closed: l.isClosed), i.id == selected ? s.door : s.item, i.id == selected ? 2 : max(0.6, s.line * 0.25)) }
        }
        for w in plan.walls where w.storey == storey {
            let p = path([w.start, w.end], closed: false)
            p.lineCapStyle = .square
            // En tirets : le scan n'est pas certain de ce mur.
            if !w.isSure { p.setLineDash([s.line * 2.5, s.line * 2.5], count: 2, phase: 0) }
            stroke(p, w.id == selected ? s.door : s.wall, w.id == selected ? s.line * 1.6 : s.line)
        }
        for o in plan.openings where o.storey == storey && o.width > 0 {
            let p = path([o.start, o.end], closed: false)
            stroke(p, s.floor, s.line + 2)
            let n = V2(-(o.end - o.start).y, (o.end - o.start).x) / o.width * Double(s.line / 2 / k)
            if o.id == selected { stroke(p, UIColor(CW.orange), s.line * 2.4) }
            switch o.kind {
            // Fenêtre : double trait. Porte : trait plein. Passage : rien, le mur s'interrompt.
            case .window: for d in [n, -n] { stroke(path([o.start + d, o.end + d], closed: false), s.window, max(1, s.line * 0.3)) }
            case .door: stroke(p, s.door, s.line * 0.7)
            case .opening: break
            }
        }
        guard s.text > 0 else { return }
        for r in plan.routes where r.storey == storey {
            let p = path(plan.path(of: r), closed: false)
            p.lineJoinStyle = .round
            // Au sol en tirets, plus haut en trait plein.
            if r.height < 0.5 { p.setLineDash([6, 3], count: 2, phase: 0) }
            stroke(p, colour(r.kind), r.id == selected ? 4 : 2)
        }
        for f in plan.fixtures where f.storey == storey { symbol(f, plan, at: at(f.position), style: s, isSelected: f.id == selected) }
        for w in plan.walls where w.storey == storey {
            let text = Units.number(w.length, 2), font = UIFont.monospacedDigitSystemFont(ofSize: s.text, weight: .medium)
            guard text.size(withAttributes: [.font: font]).width + 6 < w.length * k else { continue }
            let l = plan.label(for: w, offset: Double((s.line / 2 + s.text * 0.75) / k))
            write([(text, font, w.id == selected ? s.door : s.ink)], at: at(l.position), angle: l.angle)
        }
        for r in plan.rooms where r.storey == storey && !r.outline.isEmpty {
            write([(r.name, .systemFont(ofSize: s.text * 1.15, weight: .semibold), s.wall), (Units.squareMetres(r.area) + (r.isComplete ? "" : " environ"), .monospacedDigitSystemFont(ofSize: s.text, weight: .regular), s.ink)], at: at(r.center), halo: s.floor)
        }
        for (i, p) in pins.enumerated() where p.storey == storey { badge(i + 1, at: at(plan.spot(of: p)), side: s.text) }
        if s.isFramed { frame(plan, storey, in: area, perMetre: k, s, at) }
    }

    /// Couleur d'une pièce selon son usage, posée très légèrement.
    static func tint(_ u: FloorPlan.Use) -> UIColor {
        switch u { case .living: .systemOrange; case .sleeping: .systemIndigo; case .kitchen: .systemYellow; case .water: .systemCyan; case .other: .systemGray }
    }

    /// Autour du dessin : cotes extérieures en chaîne, cote totale, barre d'échelle et nord. Une cote sans place n'est pas dessinée.
    private static func frame(_ plan: FloorPlan, _ storey: Int, in area: CGRect, perMetre k: CGFloat, _ s: Style, _ at: (V2) -> CGPoint) {
        let b = plan.bounds(storey: storey), low = at(b.min), high = at(b.max), font = UIFont.monospacedDigitSystemFont(ofSize: s.text, weight: .medium)
        func line(_ p: CGPoint, _ q: CGPoint, _ w: CGFloat = 0.5) { let l = UIBezierPath(); l.move(to: p); l.addLine(to: q); l.lineWidth = w; s.ink.setStroke(); l.stroke() }
        func chain(_ marks: [Double], _ isLevel: Bool, _ side: CGFloat) {
            func spot(_ v: Double) -> CGPoint { isLevel ? CGPoint(x: at(V2(v, 0)).x, y: side) : CGPoint(x: side, y: at(V2(0, v)).y) }
            for (a, c) in zip(marks, marks.dropFirst()) {
                let p = spot(a), q = spot(c), text = Units.number(c - a, 2)
                line(p, q)
                if text.size(withAttributes: [.font: font]).width + 4 < CGFloat(c - a) * k { write([(text, font, s.ink)], at: isLevel ? CGPoint(x: (p.x + q.x) / 2, y: side - s.text * 0.7) : CGPoint(x: side - s.text * 0.7, y: (p.y + q.y) / 2), angle: isLevel ? 0 : -.pi / 2) }
            }
            for m in marks { let p = spot(m); line(CGPoint(x: p.x - 2.5, y: p.y + 2.5), CGPoint(x: p.x + 2.5, y: p.y - 2.5), 0.9) }
        }
        let across = plan.marks(storey: storey, level: true), along = plan.marks(storey: storey, level: false)
        if low.y - area.minY > 16 { chain(across, true, low.y - 14) }
        if across.count > 2, low.y - area.minY > 34 { chain([across[0], across[across.count - 1]], true, low.y - 30) }
        if low.x - area.minX > 16 { chain(along, false, low.x - 14) }
        if along.count > 2, low.x - area.minX > 34 { chain([along[0], along[along.count - 1]], false, low.x - 30) }
        // Barre d'échelle, à vérifier à la règle après impression : la plus longue qui reste discrète.
        let foot = CGPoint(x: area.minX, y: max(high.y + 16, area.maxY - 8)), unit = [1.0, 2, 5, 10, 25].last { CGFloat($0) * 2 * k < area.width * 0.32 } ?? 1, half = CGFloat(unit) * k / 2
        for i in 0..<4 { (i % 2 == 0 ? s.wall : s.halo).setFill(); let r = UIBezierPath(rect: CGRect(x: foot.x + CGFloat(i) * half, y: foot.y, width: half, height: 4)); r.fill(); s.wall.setStroke(); r.lineWidth = 0.5; r.stroke() }
        for i in 0...2 { write([("\(i * Int(unit))" + (i == 2 ? " m" : ""), font, s.ink)], at: CGPoint(x: foot.x + CGFloat(i) * half * 2, y: foot.y - s.text * 0.8)) }
        // Le nord n'est montré que si la boussole l'a donné.
        guard let h = plan.place?.heading else { return }
        let c = CGPoint(x: area.maxX - 14, y: area.minY + 16), a = -h * .pi / 180
        func turned(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x * cos(a) - y * sin(a), y: c.y + x * sin(a) + y * cos(a)) }
        let left = UIBezierPath(), right = UIBezierPath()
        left.move(to: turned(0, -12)); left.addLine(to: turned(-5, 9)); left.addLine(to: turned(0, 5)); left.close(); s.wall.setFill(); left.fill()
        right.move(to: turned(0, -12)); right.addLine(to: turned(5, 9)); right.addLine(to: turned(0, 5)); right.close(); s.wall.setStroke(); right.lineWidth = 0.7; right.stroke()
        write([("N", .systemFont(ofSize: s.text * 1.2, weight: .bold), s.wall)], at: turned(0, -19))
    }

    /// Couleurs d'usage : bleu l'eau froide, rouge l'eau chaude, jaune le gaz.
    static func colour(_ k: FloorPlan.Route.Kind) -> UIColor {
        switch k {
        case .electricity: .systemOrange; case .data: .systemPurple; case .cold: .systemBlue; case .hot: .systemRed
        case .drain: .systemBrown; case .heating: .systemPink; case .gas: .systemYellow; case .air: .systemTeal
        }
    }
    /// Numéro d'une note, sur une pastille.
    static func badge(_ n: Int, at p: CGPoint, side: CGFloat) {
        let r = side * 0.95
        UIColor(CW.tint).setFill(); UIBezierPath(arcCenter: p, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: true).fill()
        write([("\(n)", .systemFont(ofSize: side * (n > 99 ? 0.75 : 1), weight: .bold), .white)], at: p)
    }

    /// Équipement : un rond pour l'éclairage, un demi-rond pour une prise, sinon son abréviation. Dessiné du côté de la pièce.
    private static func symbol(_ f: FloorPlan.Fixture, _ plan: FloorPlan, at p: CGPoint, style s: Style, isSelected: Bool) {
        let r = s.text * 0.62, ink = isSelected ? UIColor(CW.orange) : s.fixture
        var n = CGVector.zero
        if let w = plan.walls.first(where: { $0.id == f.wall }), w.length > 0 {
            let l = plan.label(for: w, offset: 1).position - (w.start + w.end) / 2
            n = CGVector(dx: l.x, dy: l.y)
        }
        let foot = CGPoint(x: p.x + n.dx * s.line / 2, y: p.y + n.dy * s.line / 2), c = f.wall == nil ? p : CGPoint(x: foot.x + n.dx * r * 1.5, y: foot.y + n.dy * r * 1.5)
        func line(_ a: CGPoint, _ b: CGPoint) { let q = UIBezierPath(); q.move(to: a); q.addLine(to: b); q.lineWidth = isSelected ? 2 : 1.2; ink.setStroke(); q.stroke() }
        func round(_ q: UIBezierPath, fill: Bool = true) { if fill { s.floor.setFill(); q.fill() }; q.lineWidth = isSelected ? 2 : 1.2; ink.setStroke(); q.stroke() }
        switch f.kind {
        case .light, .sconce:
            if f.kind == .sconce { line(foot, c) }
            round(UIBezierPath(arcCenter: c, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: true))
            let d = r * 0.707
            line(CGPoint(x: c.x - d, y: c.y - d), CGPoint(x: c.x + d, y: c.y + d)); line(CGPoint(x: c.x - d, y: c.y + d), CGPoint(x: c.x + d, y: c.y - d))
        case .socket:
            let a = atan2(n.dy, n.dx)
            line(foot, CGPoint(x: c.x - n.dx * r, y: c.y - n.dy * r))
            // Demi-rond ouvert vers la pièce.
            round(UIBezierPath(arcCenter: c, radius: r, startAngle: a + .pi / 2, endAngle: a - .pi / 2, clockwise: true), fill: false)
        case .lightSwitch:
            line(c, CGPoint(x: c.x + (n.dx - n.dy) * r * 1.3, y: c.y + (n.dy + n.dx) * r * 1.3)); line(foot, c)
            ink.setFill(); UIBezierPath(arcCenter: c, radius: r * 0.4, startAngle: 0, endAngle: 2 * .pi, clockwise: true).fill()
        default:
            write([(f.kind.mark, .systemFont(ofSize: s.text * 0.8, weight: .bold), ink)], at: c, halo: s.floor)
        }
    }

    static func write(_ lines: [(String, UIFont, UIColor)], at p: CGPoint, angle: Double = 0, halo: UIColor? = nil) {
        guard let g = UIGraphicsGetCurrentContext() else { return }
        g.saveGState()
        defer { g.restoreGState() }
        g.translateBy(x: p.x, y: p.y)
        g.rotate(by: angle)
        let rows = lines.map { t, f, c in NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: c]) }, sizes = rows.map { $0.size() }
        let height = sizes.reduce(0) { $0 + $1.height }, width = sizes.map(\.width).max() ?? 0
        if let halo { halo.withAlphaComponent(0.85).setFill(); UIBezierPath(roundedRect: CGRect(x: -width / 2 - 3, y: -height / 2 - 1, width: width + 6, height: height + 2), cornerRadius: 3).fill() }
        var y = -height / 2
        for (r, z) in zip(rows, sizes) { r.draw(at: CGPoint(x: -z.width / 2, y: y)); y += z.height }
    }

    /// Un niveau en image, prête à envoyer.
    static func picture(_ plan: FloorPlan, storey: Int, name: String) -> Data? {
        let b = plan.bounds(storey: storey), wide = b.max.x - b.min.x, high = b.max.y - b.min.y, k = min(110, 1500 / max(wide, high, 1)), size = CGSize(width: wide * k + 130, height: high * k + 170)
        let f = UIGraphicsImageRendererFormat()
        f.scale = 2; f.opaque = true
        var s = Style.print
        s.line = 5; s.text = 13
        return UIGraphicsImageRenderer(size: size, format: f).pngData { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size))
            write([("\(name) · niveau \(storey + 1) · \(Units.squareMetres(plan.rooms.filter { $0.storey == storey }.reduce(0) { $0 + $1.area }))", .systemFont(ofSize: 18, weight: .semibold), .black)], at: CGPoint(x: size.width / 2, y: 26))
            draw(plan, storey: storey, in: CGRect(x: 40, y: 50, width: size.width - 60, height: size.height - 80), perMetre: k, style: s)
        }
    }

    // MARK: PDF

    private static let scales = [20.0, 25, 50, 75, 100, 200, 250, 500, 1000, 2000]
    /// Points PDF par mètre à l'échelle 1:n. Un point vaut 1/72 de pouce.
    static func perMetre(scale n: Double) -> Double { 72 / 0.0254 / n }

    /// Un niveau par page A4, à une échelle exacte si l'on imprime à 100 %, puis le tableau des mesures.
    static func pdf(_ b: Building, pins: [Pin] = [], picture: (UUID) -> UIImage? = { _ in nil }, report: Report = .plan) -> Data {
        let plan = b.plan, date = b.createdAt.formatted(.dateTime.locale(Locale(identifier: "fr_FR")).day().month(.wide).year())
        let note = "Relevé au LiDAR d'un iPhone, le \(date). Les marges tiennent dans environ 9 cas sur 10. Ne remplace pas un relevé de géomètre."
        let title = UIFont.systemFont(ofSize: 16, weight: .bold), small = UIFont.systemFont(ofSize: 7.5), body = UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), strong = UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        func put(_ s: String, _ f: UIFont, _ p: CGPoint, _ c: UIColor = .black) { s.draw(at: p, withAttributes: [.font: f, .foregroundColor: c]) }

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        if report.hasCover { cover(b, report, date: date) }
        for storey in plan.storeys {
            let candidates = [CGSize(width: 595, height: 842), CGSize(width: 842, height: 595)].map { page -> (CGSize, CGRect, CGFloat) in
                let area = CGRect(x: 36, y: 78, width: page.width - 72, height: page.height - 146)
                return (page, area, fit(plan, storey, in: area.size))
            }
            guard let (page, area, most) = candidates.max(by: { $0.2 < $1.2 }) else { continue }
            let scale = scales.first { perMetre(scale: $0) <= most } ?? scales.last!, k = perMetre(scale: scale)
            UIGraphicsBeginPDFPageWithInfo(CGRect(origin: .zero, size: page), nil)
            put(b.name, title, CGPoint(x: 36, y: 30))
            put("Niveau \(storey + 1) · Échelle 1:\(Int(scale)) sur A4, imprimé à 100 %", body, CGPoint(x: 36, y: 52), .darkGray)
            draw(plan, storey: storey, in: area, perMetre: k, style: .print, pins: pins)
            put("Trait bleu : porte. Double trait : fenêtre. Mur en tirets : relevé incertain. Gris : épaisseur d'un mur.", small, CGPoint(x: 36, y: page.height - 38), .darkGray)
            put(plan.tallArea(storey: storey).low > 0.05 ? "Trait orange : plafond à 1,80 m. " + note : note, small, CGPoint(x: 36, y: page.height - 27), .darkGray)
        }
        var y = CGFloat.infinity
        func row(_ cells: [(String, CGFloat)], _ f: UIFont) {
            if y > 780 {
                UIGraphicsBeginPDFPageWithInfo(CGRect(x: 0, y: 0, width: 595, height: 842), nil)
                put("Mesures · \(b.name)", title, CGPoint(x: 36, y: 30))
                put(note, small, CGPoint(x: 36, y: 815), .darkGray)
                y = 62
            }
            for (t, x) in cells { put(t, f, CGPoint(x: x, y: y)) }
            y += 14
        }
        row([("Surface totale", 36), (Units.squareMetres(plan.area), 200), (plan.areaMarginText, 280)], strong)
        for c in plan.checks { row([("Vérifié au mètre : \(plan.title(of: c.target))", 36), (Units.metres(c.actual), 280), ("scanné : \(Units.metres(c.measured))" + (c.isDoubtful ? ", à revérifier" : ""), 360)], body) }
        y += 8
        row([("Fiche de précision", 36)], strong)
        for f in plan.sheet { row([(f.title, 50), (f.value, 200), (f.detail, 280)], body) }
        for r in plan.rooms {
            // Le titre d'une pièce ne reste pas seul en bas de page.
            if y > 740 { y = .infinity } else { y += 8 }
            row([("\(r.name) (niveau \(r.storey + 1))", 36), (Units.squareMetres(r.area), 200), ("h. " + Units.metres(r.height) + " ± " + Units.centimetres(plan.margin(height: r.id)), 280), (Units.cubicMetres(plan.volume(of: r)), 375), (r.isComplete ? "" : "contour incomplet", 440)], strong)
            for (i, w) in plan.walls(of: r.id).enumerated() { row([("Mur \(i + 1)", 50), (Units.metres(w.length), 200), (plan.marginText(wall: w.id), 280), (((w.isCurved ? ["courbe (corde)"] : w.isSure ? [] : ["incertain"]) + plan.flaws(of: w.id)).joined(separator: ", "), 360)], body) }
            if let h = plan.headroom(of: r.id) { row([("Plafond", 50), ("de \(Units.metres(h.lowest)) à \(Units.metres(h.highest))" + (h.slope.map { ", pente \(Units.number($0, 0))°" } ?? ""), 200), ("sol sous 1,80 m : \(Units.squareMetres(h.low))", 375)], body) }
            let ground = plan.flaws(of: r.id)
            if !ground.isEmpty { row([("Sol", 50), (ground.joined(separator: ", "), 200)], body) }
            for o in plan.openings where o.room == r.id { row([(o.kind.title, 50), ("\(Units.metres(o.width)) × \(Units.metres(o.height))", 200), (plan.marginText(opening: o), 280)], body) }
            for f in plan.fixtures where f.room == r.id { row([("\(f.kind.title) (\(f.kind.mark))", 50), ("à \(Units.metres(f.height)) du sol", 200), (plan.corner(of: f).map { "à \(Units.metres($0)) du coin" } ?? "", 280), (f.note, 375)], body) }
        }
        if y > 700 { y = .infinity } else { y += 12 }
        row([("Métré", 36), ("sol", 200), ("murs*", 280), ("plafond", 360), ("plinthes", 440)], strong)
        for t in plan.takeoffs { row([(t.name, 50), (Units.squareMetres(t.floor), 200), (Units.squareMetres(t.walls), 280), (Units.squareMetres(t.ceiling), 360), (Units.metres(t.skirting), 440)], body) }
        row([("* ouvertures déduites", 50)], small)
        let holes = plan.holeRows
        if !holes.isEmpty {
            if y > 700 { y = .infinity } else { y += 8 }
            row([("Portes et fenêtres", 36), ("largeur × hauteur", 280), ("bas au-dessus du sol", 400)], strong)
            for h in holes { row([(h.mark, 50), (h.kind.title, 80), (h.rooms.joined(separator: " / "), 140), ("\(Units.metres(h.width)) × \(Units.metres(h.height))", 280), (Units.metres(h.sill), 400)], body) }
        }
        if report.hasItems, !plan.items.isEmpty {
            if y > 700 { y = .infinity } else { y += 8 }
            row([("Meubles et équipements", 36), ("largeur", 280), ("profondeur", 360), ("hauteur", 440)], strong)
            for i in plan.items {
                let d = plan.dimensions(of: i), room = plan.rooms.first { $0.id == i.room }?.name ?? ""
                row([(plan.title(of: i), 50), (room, 160), (Units.metres(d.width), 280), (Units.metres(d.depth), 360), (Units.metres(d.height), 440)], body)
            }
        }
        let hurt = (b.rulers ?? []).filter { $0.damage != nil }, kept = (b.rulers ?? []).filter { $0.damage == nil }
        if !hurt.isEmpty {
            if y > 700 { y = .infinity } else { y += 8 }
            row([("Dégâts relevés", 36), ("pièce", 280), ("taille", 440)], strong)
            for k in hurt { row([(k.name, 50), (plan.room(of: k)?.name ?? "", 280), (k.value, 440)], body) }
        }
        if !kept.isEmpty {
            if y > 700 { y = .infinity } else { y += 8 }
            row([("Mesures gardées", 36)], strong)
            for k in kept { row([(k.name, 50), (k.value, 280)], body) }
        }
        if !plan.routes.isEmpty {
            if y > 700 { y = .infinity } else { y += 8 }
            row([("Câbles et tuyaux", 36), ("à l'horizontale", 280), ("montées", 370), ("total", 440)], strong)
            for r in plan.routes { let l = plan.run(of: r); row([(plan.title(route: r) + (r.note.isEmpty ? "" : ", \(r.note)"), 50), (Units.metres(l.flat), 280), (Units.metres(l.vertical), 370), (Units.metres(l.total), 440)], body) }
            for x in plan.supplies { row([("\(x.kind.title), en tout", 50), (Units.metres(x.length), 440), ("avec 10 % de chutes : \(Units.metres(x.ordered))", 36 + 250)], strong) }
        }
        if report.hasNotes, !pins.isEmpty { notes("Notes · \(b.name)", pins, note, where: { p in plan.room(of: p)?.name }, picture: picture) }
        if report.hasFronts { fronts(plan, "Murs vus de face · \(b.name)", note) }
        if report.hasQuote, let q = b.quote { quotePages(b, q, report) }
        UIGraphicsEndPDFContext()
        return data as Data
    }
}

extension PlanDrawing {
    /// Une fiche par note, avec son texte et ses photos. Le contexte PDF doit être ouvert.
    static func notes(_ title: String, _ pins: [Pin], _ foot: String, where place: (Pin) -> String?, picture: (UUID) -> UIImage?) {
        let head = UIFont.systemFont(ofSize: 16, weight: .bold), strong = UIFont.systemFont(ofSize: 11, weight: .semibold), body = UIFont.systemFont(ofSize: 9.5), small = UIFont.systemFont(ofSize: 7.5)
        func put(_ s: String, _ f: UIFont, _ p: CGPoint, _ c: UIColor = .black) { s.draw(at: p, withAttributes: [.font: f, .foregroundColor: c]) }
        var y = CGFloat.infinity
        /// Une page de plus s'il ne reste pas assez de place.
        func need(_ h: CGFloat) {
            guard y + h > 800 else { return }
            UIGraphicsBeginPDFPageWithInfo(CGRect(x: 0, y: 0, width: 595, height: 842), nil)
            put(title, head, CGPoint(x: 36, y: 30)); put(foot, small, CGPoint(x: 36, y: 815), .darkGray)
            y = 64
        }
        for (i, p) in pins.enumerated() {
            let text = p.note as NSString, size = text.boundingRect(with: CGSize(width: 500, height: 640), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: body], context: nil).size
            need(min(220, 34 + size.height))
            badge(i + 1, at: CGPoint(x: 46, y: y + 8), side: 9)
            put(p.name(i + 1), strong, CGPoint(x: 64, y: y))
            let voice = p.memos.isEmpty ? nil : "\(p.memos.count) mémo\(p.memos.count > 1 ? "s" : "") vocal\(p.memos.count > 1 ? "aux" : "")"
            put([place(p), p.date.formatted(.dateTime.locale(Locale(identifier: "fr_FR")).day().month(.wide).year().hour().minute()), voice].compactMap(\.self).joined(separator: " · "), small, CGPoint(x: 64, y: y + 15), .darkGray)
            y += 30
            if !p.note.isEmpty { need(size.height); text.draw(with: CGRect(x: 64, y: y, width: 500, height: size.height + 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: body], context: nil); y += size.height + 8 }
            var x: CGFloat = 64
            for id in p.photos {
                guard let image = picture(id), image.size.width > 0, image.size.height > 0 else { continue }
                let k = min(240 / image.size.width, 180 / image.size.height), w = image.size.width * k, h = image.size.height * k
                if x + w > 564 { x = 64; y += 188 }
                if x == 64 { need(188) }
                image.draw(in: CGRect(x: x, y: y, width: w, height: h))
                x += w + 10
            }
            y += x > 64 ? 198 : 10
        }
    }
    /// Notes d'un scan 3D : rien d'autre à dessiner.
    static func notes(of c: Capture, _ pins: [Pin], picture: (UUID) -> UIImage?) -> Data {
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        notes("Notes · \(c.name)", pins, "Notes épinglées sur un scan 3D.", where: { _ in nil }, picture: picture)
        UIGraphicsEndPDFContext()
        return data as Data
    }
}

struct PlanCanvas: View {
    let plan: FloorPlan, storey: Int
    var selected: UUID?
    var style = PlanDrawing.Style.screen
    /// Vue figée pendant une retouche : le plan ne glisse pas sous le doigt.
    var view: (centre: V2, perMetre: CGFloat, offset: CGSize)?
    /// Notes numérotées.
    var pins: [Pin] = []
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { g, size in
            let look = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
            g.withCGContext { c in look.performAsCurrent {
                UIGraphicsPushContext(c)
                defer { UIGraphicsPopContext() }
                let area = CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10)
                if let view { return PlanDrawing.draw(plan, storey: storey, in: area.offsetBy(dx: view.offset.width, dy: view.offset.height), perMetre: view.perMetre, style: style, selected: selected, around: view.centre, pins: pins) }
                PlanDrawing.draw(plan, storey: storey, in: area, perMetre: PlanDrawing.fit(plan, storey, in: area.size), style: style, selected: selected, pins: pins)
            } }
        }
        .accessibilityElement().accessibilityLabel("Plan du niveau \(storey + 1)")
        .accessibilityValue(plan.rooms.filter { $0.storey == storey }.map { r in "\(r.name), \(Units.squareMetres(r.area))" + (plan.headroom(of: r.id).map { ", dont \(Units.squareMetres($0.low)) sous 1,80 m" } ?? "") }.joined(separator: ". "))
    }
}
