import CyberDesign
import SwiftUI
import WatchBridge

/// Plan du scan en direct. Il tourne avec l'iPhone : ce qui est devant soi est en haut.
struct ChartView: View {
    let chart: SurveyChart
    /// Angle affiché, sans saut en passant de 359 à 0 degré.
    @State private var turn = 0.0
    var body: some View {
        Canvas { g, size in draw(&g, size) }
            .rotationEffect(.degrees(-turn))
            .onAppear { turn = Double(chart.aim) }
            .onChange(of: chart.aim) { _, a in
                let d = (Double(a) - turn).truncatingRemainder(dividingBy: 360), short = d > 180 ? d - 360 : d < -180 ? d + 360 : d
                withAnimation(.easeOut(duration: 0.4)) { turn += short }
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityElement().accessibilityLabel("Plan en direct").accessibilityValue(chart.share.map { "\($0) % vu, \(chart.walls.count) murs, \(chart.items.count) meubles" } ?? "Murs pas encore reconnus")
    }
    private func draw(_ g: inout GraphicsContext, _ size: CGSize) {
        let c = chart.circle, k = min(size.width, size.height) / 2 / c.radius
        func at(_ x: Int, _ y: Int) -> CGPoint { CGPoint(x: size.width / 2 + (Double(x) - c.x) * k, y: size.height / 2 + (Double(y) - c.y) * k) }
        func lines(_ l: [SurveyChart.Line]) -> Path { Path { p in for s in l { p.move(to: at(s.x0, s.y0)); p.addLine(to: at(s.x1, s.y1)) } } }
        func tiles(_ t: [Int]) -> Path {
            let side = Double(chart.tile) * k + 0.5
            return Path { p in for i in stride(from: 0, to: t.count - 1, by: 2) { let m = at(t[i], t[i + 1]); p.addRect(CGRect(x: m.x - side / 2, y: m.y - side / 2, width: side, height: side)) } }
        }
        g.fill(tiles(chart.floor), with: .color(Color(white: 0.24)))
        g.fill(tiles(chart.gaps), with: .color(CW.orange.opacity(0.55)))
        for i in chart.items where i.count == 8 {
            let p = Path { p in p.move(to: at(i[0], i[1])); for j in 1..<4 { p.addLine(to: at(i[j * 2], i[j * 2 + 1])) }; p.closeSubpath() }
            g.fill(p, with: .color(Color(white: 0.5))); g.stroke(p, with: .color(.black), lineWidth: 1)
        }
        g.stroke(lines(chart.walls), with: .color(.white), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        g.stroke(lines(chart.missing), with: .color(CW.orange), style: StrokeStyle(lineWidth: 3.5))
        g.stroke(lines(chart.openings), with: .color(CW.tint), style: StrokeStyle(lineWidth: 3.5))
        // Soi : une flèche vers ce que l'iPhone vise.
        var me = g
        let o = at(chart.x, chart.y)
        me.translateBy(x: o.x, y: o.y); me.rotate(by: .degrees(Double(chart.aim)))
        let arrow = Path { p in p.move(to: CGPoint(x: 0, y: -10)); p.addLine(to: CGPoint(x: 7, y: 7)); p.addLine(to: CGPoint(x: 0, y: 3)); p.addLine(to: CGPoint(x: -7, y: 7)); p.closeSubpath() }
        me.fill(arrow, with: .color(.green)); me.stroke(arrow, with: .color(.black), lineWidth: 1)
    }
}
