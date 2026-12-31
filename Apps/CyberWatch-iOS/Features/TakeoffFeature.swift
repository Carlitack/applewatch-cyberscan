import CyberDesign
import Survey
import SwiftUI
import UIKit

/// Quantités par pièce, tableau des ouvertures et fournitures à acheter.
struct TakeoffView: View {
    let plan: FloorPlan
    /// Pièce chiffrée ; vide : tout le bâtiment.
    @State private var room: UUID?
    @AppStorage("cwWorks") private var stored = Data()
    private var works: Works { (try? JSONDecoder().decode(Works.self, from: stored)) ?? Works() }

    var body: some View {
        let all = plan.takeoffs, chosen = all.filter { room == nil || $0.id == room }, holes = plan.holeRows
        List {
            Section {
                Picker("Pièces", selection: $room) { Text("Toutes").tag(UUID?.none); ForEach(all) { Text($0.name).tag(UUID?.some($0.id)) } }
                line("Sol", Units.squareMetres(sum(chosen, \.floor)))
                line("Murs, ouvertures déduites", Units.squareMetres(sum(chosen, \.walls)))
                line("Plafond", Units.squareMetres(sum(chosen, \.ceiling)))
                line("Plinthes", Units.metres(sum(chosen, \.skirting)))
                line("Volume", Units.cubicMetres(sum(chosen, \.volume)))
            } header: { Text("Quantités") } footer: {
                Text((chosen.contains(where: \.isSloped) ? "Les pentes relevées du plafond sont comptées. Ailleurs, il est supposé plat." : "Le plafond est supposé plat.") + (chosen.contains { !$0.isComplete } ? " Un contour est incomplet : ses quantités sont approchées." : ""))
            }.cyberRow()
            Section {
                ForEach(works.supplies(chosen)) { s in
                    LabeledContent { Text(s.value).font(.body.monospacedDigit().bold()).foregroundStyle(CW.green) } label: { Text(s.title); Text(s.detail) }
                }
            } header: { Text("À prévoir") }.cyberRow()
            Section {
                Stepper("Couches : \(works.coats)", value: setting(\.coats), in: 1...4)
                Stepper("1 L couvre \(Units.number(works.coverage, 0)) m²", value: setting(\.coverage), in: 4...20)
                Stepper("Chutes : \(Units.number(works.waste, 0)) %", value: setting(\.waste), in: 0...30, step: 5)
                Stepper("Un paquet couvre \(Units.number(works.pack, 1)) m²", value: setting(\.pack), in: 0.5...5, step: 0.1)
                Stepper("Une plinthe mesure \(Units.number(works.bar, 1)) m", value: setting(\.bar), in: 1...5, step: 0.1)
            } header: { Text("Réglages") } footer: { Text("Ces chiffres sont écrits sur le pot de peinture et sur les paquets.") }.cyberRow()
            if !holes.isEmpty {
                Section {
                    ForEach(holes) { h in
                        LabeledContent {
                            VStack(alignment: .trailing) {
                                Text("\(Units.metres(h.width)) × \(Units.metres(h.height))").monospacedDigit().foregroundStyle(CW.green)
                                if h.kind == .window { Text("à \(Units.metres(h.sill)) du sol").font(.caption).foregroundStyle(CW.secondary) }
                            }
                        } label: { Text("\(h.mark) · \(h.kind.title)"); Text(h.rooms.joined(separator: " / ")) }
                    }
                } header: { Text("Portes et fenêtres") } footer: { Text("Largeur × hauteur, relevées par le scan d'Apple. Avant toute commande, mesurez au mètre.") }.cyberRow()
            }
        }.navigationTitle("Métré").navigationBarTitleDisplayMode(.inline).cyberScreen()
    }
    private func sum(_ t: [Takeoff], _ k: KeyPath<Takeoff, Double>) -> Double { t.reduce(0) { $0 + $1[keyPath: k] } }
    private func line(_ title: String, _ value: String) -> some View { LabeledContent(title) { Text(value).font(.body.monospacedDigit().bold()).foregroundStyle(CW.green) } }
    private func setting<V>(_ k: WritableKeyPath<Works, V>) -> Binding<V> {
        Binding { works[keyPath: k] } set: { v in
            var w = works
            w[keyPath: k] = v
            stored = (try? JSONEncoder().encode(w)) ?? stored
        }
    }
}

/// Un mur vu de la pièce, avec ses ouvertures et ses équipements cotés.
struct FrontCard: View {
    let front: FloorPlan.Front
    var body: some View {
        Canvas { g, size in
            g.withCGContext { c in
                UIGraphicsPushContext(c)
                defer { UIGraphicsPopContext() }
                let s = PlanDrawing.Style.screen, m = PlanDrawing.margins(s), long = CGFloat(max(front.size.x, 0.1)), high = CGFloat(max(front.size.y, 0.1))
                let k: CGFloat = min((size.width - m.width) / long, (size.height - m.height) / high)
                let left: CGFloat = (size.width - m.width - long * k) / 2
                PlanDrawing.draw(front, foot: CGPoint(x: left, y: high * k + s.text), perMetre: k, style: s)
            }
        }
        .frame(height: 210).accessibilityElement().accessibilityLabel("Mur vu de face").accessibilityValue(spoken)
    }
    private var spoken: String {
        (["\(Units.metres(front.size.x)) de long, \(Units.metres(front.size.y)) de haut"]
            + front.holes.map { "\($0.kind.title), \(Units.metres($0.high.x - $0.low.x)) sur \(Units.metres($0.high.y - $0.low.y)), à \(Units.metres($0.low.x)) du bord gauche" }
            + front.marks.map { "\($0.kind.title), à \(Units.metres($0.at.x)) du bord gauche et \(Units.metres($0.at.y)) du sol" }).joined(separator: ". ")
    }
}

extension PlanDrawing {
    /// Place des cotes : la hauteur à droite, les longueurs dessous.
    static func margins(_ s: Style) -> CGSize { CGSize(width: s.text * 2.6, height: s.text * 3.6) }

    /// Mur vu de face, coté. `foot` : son coin bas gauche.
    static func draw(_ f: FloorPlan.Front, foot: CGPoint, perMetre k: CGFloat, style s: Style) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: s.text, weight: .medium), long = CGFloat(f.size.x) * k, high = CGFloat(f.size.y) * k
        func at(_ p: V2) -> CGPoint { CGPoint(x: foot.x + CGFloat(p.x) * k, y: foot.y - CGFloat(p.y) * k) }
        func box(_ a: V2, _ b: V2) -> UIBezierPath { let p = at(a), q = at(b); return UIBezierPath(rect: CGRect(x: p.x, y: q.y, width: q.x - p.x, height: p.y - q.y)) }
        func line(_ a: CGPoint, _ b: CGPoint) { let p = UIBezierPath(); p.move(to: a); p.addLine(to: b); p.lineWidth = 0.7; s.ink.setStroke(); p.stroke() }
        let wall = box(.zero, f.size)
        s.floor.setFill(); wall.fill()
        s.wall.setStroke(); wall.lineWidth = s.line * 0.5; wall.stroke()
        for h in f.holes {
            let p = box(h.low, h.high), c = h.kind == .window ? s.window : h.kind == .door ? s.door : s.ink
            c.withAlphaComponent(0.14).setFill(); p.fill()
            if h.kind == .opening { p.setLineDash([4, 3], count: 2, phase: 0) }
            c.setStroke(); p.lineWidth = s.line * 0.4; p.stroke()
            let size = h.high - h.low
            var text = [(Units.number(size.x, 2) + " × " + Units.number(size.y, 2), font, s.wall)]
            if h.low.y > 0.05 { text.append(("à \(Units.number(h.low.y, 2)) du sol", font, s.ink)) }
            let wide = text.map { $0.0.size(withAttributes: [.font: font]).width }.max() ?? 0
            // Une porte est haute et étroite : le texte s'y lit debout.
            write(text, at: at((h.low + h.high) / 2), angle: wide + 4 > CGFloat(size.x) * k ? -.pi / 2 : 0)
        }
        for m in f.marks {
            let p = at(m.at), r = s.text * 0.25
            s.fixture.setFill(); UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)).fill()
            write([("\(m.kind.mark) \(Units.number(m.at.y, 2))", .monospacedDigitSystemFont(ofSize: s.text * 0.9, weight: .bold), s.fixture)], at: CGPoint(x: p.x, y: p.y - s.text), halo: s.floor)
        }
        // Longueurs : chaque morceau s'il y a une ouverture, puis le total.
        let near = foot.y + s.text, far = foot.y + s.text * 2.3, steps = f.columns
        func tick(_ x: CGFloat, _ y: CGFloat) { line(CGPoint(x: x, y: y - 2.5), CGPoint(x: x, y: y + 2.5)) }
        func span(_ a: Double, _ b: Double, _ y: CGFloat) {
            let p = foot.x + CGFloat(a) * k, q = foot.x + CGFloat(b) * k, t = Units.number(b - a, 2), w = t.size(withAttributes: [.font: font]).width
            line(CGPoint(x: p, y: y), CGPoint(x: q, y: y)); tick(p, y); tick(q, y)
            if w + 6 < q - p { write([(t, font, s.ink)], at: CGPoint(x: (p + q) / 2, y: y), halo: s.halo) }
        }
        if steps.count > 2 { for (a, b) in zip(steps, steps.dropFirst()) { span(a, b, near) } }
        span(0, f.size.x, steps.count > 2 ? far : near)
        let x = foot.x + long + s.text * 1.2, top = foot.y - high
        line(CGPoint(x: x, y: foot.y), CGPoint(x: x, y: top))
        for y in [foot.y, top] { line(CGPoint(x: x - 2.5, y: y), CGPoint(x: x + 2.5, y: y)) }
        write([(Units.number(f.size.y, 2), font, s.ink)], at: CGPoint(x: x, y: (foot.y + top) / 2), angle: -.pi / 2, halo: s.halo)
    }

    /// Pages des murs vus de face, à 1:50, ou plus petit si un mur est plus long que la feuille.
    static func fronts(_ plan: FloorPlan, _ title: String, _ note: String) {
        let s = Style.print, m = margins(s), page = CGSize(width: 595, height: 842), left: CGFloat = 36, right = page.width - 36, small = UIFont.systemFont(ofSize: 7.5)
        let walls = plan.walls.filter { $0.length >= 0.5 && !$0.isCurved }.compactMap { w in plan.front(of: w.id).map { (plan.title(of: w.id), $0) } }
        guard let longest = walls.map(\.1.size.x).max(), let tallest = walls.map(\.1.size.y).max() else { return }
        func fits(_ scale: Double) -> Bool {
            let k = perMetre(scale: scale), wide = CGFloat(longest * k) + m.width, high = CGFloat(tallest * k) + m.height
            return wide <= right - left && high < 640
        }
        let scale = [50.0, 75, 100, 200, 250, 500].first(where: fits) ?? 1000, k = CGFloat(perMetre(scale: scale))
        var x = left, y = CGFloat.infinity, tall: CGFloat = 0
        for (name, f) in walls {
            let high = CGFloat(f.size.y) * k, w = CGFloat(f.size.x) * k + m.width, h = high + m.height + 14
            if x > left, x + w > right { x = left; y += tall + 14; tall = 0 }
            if y + h > 800 {
                UIGraphicsBeginPDFPageWithInfo(CGRect(origin: .zero, size: page), nil)
                title.draw(at: CGPoint(x: left, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 16, weight: .bold)])
                "Échelle 1:\(Int(scale)) sur A4, imprimé à 100 %. Chaque mur est vu depuis l'intérieur de sa pièce.".draw(at: CGPoint(x: left, y: 52), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray])
                note.draw(at: CGPoint(x: left, y: 815), withAttributes: [.font: small, .foregroundColor: UIColor.darkGray])
                x = left; y = 76; tall = 0
            }
            name.draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 9, weight: .semibold)])
            draw(f, foot: CGPoint(x: x, y: y + 14 + high), perMetre: k, style: s)
            x += w + 12; tall = max(tall, h)
        }
    }
}
