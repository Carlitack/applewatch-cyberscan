import CyberDesign
import Survey
import SwiftUI

/// Creux et bosses d'un mur vu de la pièce, ou d'un sol vu de dessus.
struct ReliefCard: View {
    let relief: Relief, notes: [String]
    var holes: [(kind: FloorPlan.Opening.Kind, low: V2, high: V2)] = []
    /// Contour du sol, dans le plan. Vide pour un mur.
    var outline: [V2] = []
    private var isFloor: Bool { !outline.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notes, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(CW.orange) }
            if notes.isEmpty { Label("Aucun défaut de 1 cm ou plus", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(CW.green) }
            Canvas(rendersAsynchronously: true) { g, size in draw(g, size) }
                .aspectRatio(CGFloat(relief.columns) / CGFloat(max(relief.rows, 1)), contentMode: .fit).frame(maxHeight: 260).frame(maxWidth: .infinity)
                .accessibilityElement().accessibilityLabel(isFloor ? "Relief du sol" : "Relief du mur").accessibilityValue(spoken)
            legend
        }.padding(.vertical, 4)
    }

    private var spoken: String {
        let d = relief.defects().prefix(3).map { x -> String in
            let p = x.at - relief.origin, what = (x.depth > 0 ? "bosse de " : "creux de ") + Units.millimetres(abs(x.depth))
            return isFloor ? what : what + ", à \(Units.metres(p.x)) du bord gauche et \(Units.metres(p.y)) du sol"
        }
        return d.isEmpty ? "aucun défaut de 1 centimètre ou plus" : d.joined(separator: ". ")
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text("creux −\(Int(Self.full * 1000)) mm")
            LinearGradient(colors: stride(from: -1.0, through: 1, by: 0.25).map { Self.color($0 * Self.full) }, startPoint: .leading, endPoint: .trailing).frame(height: 8).clipShape(.capsule)
            Text("bosse +\(Int(Self.full * 1000)) mm")
        }.font(.caption2.monospacedDigit()).foregroundStyle(CW.secondary).accessibilityHidden(true)
    }

    /// Au-delà, la couleur ne change plus.
    private static let full = 0.02
    /// Gris au milieu ; bleu pour un creux, orange pour une bosse : distincts même pour un œil daltonien.
    private static func color(_ v: Double) -> Color {
        let t = max(-1, min(1, v / full)), a = abs(t), end = t < 0 ? V3(0.25, 0.62, 1) : V3(1, 0.62, 0.2), c = V3(0.30, 0.31, 0.32) * (1 - a) + end * a
        return Color(red: c.x, green: c.y, blue: c.z)
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize) {
        let s = relief.smoothed, k = min(size.width / CGFloat(s.columns), size.height / CGFloat(s.rows)), left = (size.width - k * CGFloat(s.columns)) / 2, scale = k / Relief.cell
        // Un mur se lit de bas en haut, un sol comme le plan.
        func at(_ p: V2) -> CGPoint { let y = CGFloat(p.y) * scale; return CGPoint(x: left + CGFloat(p.x) * scale, y: isFloor ? y : k * CGFloat(s.rows) - y) }
        func box(_ a: V2, _ b: V2) -> CGRect { let p = at(a), q = at(b); return CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y)) }
        if !isFloor { g.fill(Path(box(.zero, V2(Double(s.columns), Double(s.rows)) * Relief.cell)), with: .color(CW.background)) }
        else {
            var p = Path()
            p.addLines(outline.map { at($0 - relief.origin) }); p.closeSubpath()
            g.fill(p, with: .color(CW.background)); g.stroke(p, with: .color(CW.stroke), lineWidth: 1)
        }
        for r in 0..<s.rows { for c in 0..<s.columns {
            guard let v = s[c, r] else { continue }
            let a = V2(Double(c), Double(r)) * Relief.cell
            // Un rien plus grand : pas de fil noir entre deux carreaux.
            g.fill(Path(box(a, a + V2(Relief.cell, Relief.cell)).insetBy(dx: -0.25, dy: -0.25)), with: .color(Self.color(v)))
        } }
        for h in holes {
            let b = box(h.low, h.high)
            g.fill(Path(b), with: .color(CW.background)); g.stroke(Path(b), with: .color(h.kind == .window ? .cyan : CW.green), lineWidth: 1.5)
        }
        for d in relief.defects().prefix(3) {
            let t = g.resolve(Text((d.depth > 0 ? "+" : "−") + Units.millimetres(abs(d.depth))).font(.caption2.monospacedDigit().bold()).foregroundStyle(.white)), z = t.measure(in: size)
            var p = at(d.at - relief.origin)
            p.x = max(z.width / 2 + 4, min(size.width - z.width / 2 - 4, p.x)); p.y = max(z.height / 2 + 2, min(size.height - z.height / 2 - 2, p.y))
            g.fill(Path(roundedRect: CGRect(x: p.x - z.width / 2 - 4, y: p.y - z.height / 2 - 1, width: z.width + 8, height: z.height + 2), cornerRadius: 4), with: .color(.black.opacity(0.75)))
            g.draw(t, at: p)
        }
    }
}

/// Comment ce plan a été mesuré, et ce qu'il vaut.
struct PrecisionSheet: View {
    let plan: FloorPlan
    var body: some View {
        List {
            Section {
                ForEach(plan.sheet) { f in
                    HStack {
                        Text(f.title)
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(f.value).font(.body.monospacedDigit().bold()).foregroundStyle(CW.green)
                            Text(f.detail).font(.caption2).foregroundStyle(CW.secondary).multilineTextAlignment(.trailing)
                        }
                    }.accessibilityElement(children: .combine)
                }
            } footer: { Text("Les marges tiennent dans environ 9 cas sur 10. Elles viennent d'essais sur 30 pièces mesurées au laser, avec un autre appareil à LiDAR que votre iPhone. Pour une cuisine ou une fenêtre sur mesure, vérifiez au mètre.") }.cyberRow()
            let flawed = plan.walls.filter { !plan.flaws(of: $0.id).isEmpty }, floors = plan.rooms.filter { !plan.flaws(of: $0.id).isEmpty }
            if !flawed.isEmpty || !floors.isEmpty {
                Section {
                    ForEach(flawed) { w in row(plan.title(of: w.id), plan.flaws(of: w.id)) }
                    ForEach(floors) { r in row("Sol, \(r.name)", plan.flaws(of: r.id)) }
                } header: { Text("Défauts à vérifier") } footer: { Text("Un mur « penché » l'est par rapport aux autres murs du scan. Confirmez au fil à plomb ou au niveau avant tous travaux.") }.cyberRow()
            }
        }.navigationTitle("Fiche de précision").navigationBarTitleDisplayMode(.inline).cyberScreen()
    }
    private func row(_ title: String, _ notes: [String]) -> some View {
        VStack(alignment: .leading) { Text(title); Text(notes.joined(separator: " · ")).font(.caption).foregroundStyle(CW.orange) }.accessibilityElement(children: .combine)
    }
}
