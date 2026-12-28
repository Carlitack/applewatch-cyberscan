#if canImport(SwiftUI)
import CyberCore
import SwiftUI

public enum CW {
    public static let background = Color(red: 0.02, green: 0.03, blue: 0.03)
    public static let surface = Color(red: 0.08, green: 0.095, blue: 0.095)
    public static let stroke = Color(white: 0.2)
    public static let green = Color(red: 0.22, green: 0.95, blue: 0.48)
    public static let orange = Color(red: 1, green: 0.62, blue: 0.2)
    public static let red = Color(red: 1, green: 0.32, blue: 0.32)
    public static let secondary = Color(white: 0.68)
}

public extension Severity {
    var color: Color {
        switch self { case .info: CW.secondary; case .low: CW.green; case .medium: .yellow; case .high: CW.orange; case .critical: CW.red }
    }
    /// La couleur n'est jamais le seul indice de gravité.
    var symbol: String {
        switch self {
        case .info: "info.circle"; case .low: "arrow.down.circle"; case .medium: "exclamationmark.circle"
        case .high: "exclamationmark.triangle.fill"; case .critical: "xmark.octagon.fill"
        }
    }
}

public extension OperationStatus {
    var color: Color {
        switch self { case .pending: CW.secondary; case .running, .completed: CW.green; case .failed: CW.red; case .cancelled: CW.orange }
    }
    var symbol: String {
        switch self {
        case .pending: "clock"; case .running: "arrow.triangle.2.circlepath"; case .completed: "checkmark.circle"
        case .failed: "xmark.circle"; case .cancelled: "stop.circle"
        }
    }
}

public struct SeverityBadge: View {
    let severity: Severity
    let text: String
    public init(_ s: Severity, text: String? = nil) { severity = s; self.text = text ?? s.title }
    public var body: some View {
        Label(text, systemImage: severity.symbol)
            .font(.caption.weight(.semibold)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(severity.color)
            .background(severity.color.opacity(0.15), in: .capsule)
    }
}

/// Anneau de score ; « — » quand la note n'est pas calculable.
public struct ScoreRing: View {
    let score: Int?
    let caption: String
    public init(score: Int?, caption: String) { self.score = score; self.caption = caption }
    private var color: Color { score.map { $0 >= 80 ? CW.green : $0 >= 50 ? CW.orange : CW.red } ?? CW.secondary }
    public var body: some View {
        ZStack {
            Circle().stroke(CW.stroke, lineWidth: 8)
            Circle().trim(from: 0, to: Double(score ?? 0) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(score.map(String.init) ?? "—").font(.system(.title, design: .monospaced).bold()).foregroundStyle(color)
                Text(caption).font(.caption2).foregroundStyle(CW.secondary)
            }.minimumScaleFactor(0.6).padding(10)
        }
        .animation(.easeOut, value: score)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Score de sécurité")
        .accessibilityValue(score.map { "\($0) sur 100, \(caption)" } ?? "Non calculable, \(caption)")
    }
}

/// Radar : le rayon traduit la force du signal. L'angle est arbitraire (le BLE ne donne pas la direction).
public struct RadarView: View {
    public struct Blip: Identifiable, Equatable {
        public let id: UUID, strength: Double, highlighted: Bool, color: Color
        public init(id: UUID, strength: Double, highlighted: Bool, color: Color = CW.green) {
            self.id = id; self.strength = strength; self.highlighted = highlighted; self.color = color
        }
        var angle: Double { Double(id.uuid.0) / 256 * 2 * .pi + Double(id.uuid.1) / 256 * 0.1 }
    }
    let blips: [Blip]
    let isActive: Bool
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(blips: [Blip], isActive: Bool, label: String = "Radar Bluetooth") { self.blips = blips; self.isActive = isActive; self.label = label }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isActive || reduceMotion)) { timeline in
            Canvas { g, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 4
                // Anneaux de distance et axes : repères d'un vrai radar.
                for f in [0.33, 0.66, 1.0] {
                    g.stroke(Path(ellipseIn: CGRect(x: c.x - r * f, y: c.y - r * f, width: 2 * r * f, height: 2 * r * f)), with: .color(CW.green.opacity(0.22)), lineWidth: 1)
                }
                var axes = Path()
                axes.move(to: CGPoint(x: c.x - r, y: c.y)); axes.addLine(to: CGPoint(x: c.x + r, y: c.y))
                axes.move(to: CGPoint(x: c.x, y: c.y - r)); axes.addLine(to: CGPoint(x: c.x, y: c.y + r))
                g.stroke(axes, with: .color(CW.green.opacity(0.12)), lineWidth: 1)

                let sweeping = isActive && !reduceMotion
                let a = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) / 3 * 2 * .pi
                if sweeping {
                    // Traînée de balayage en dégradé : brillante au bord d'attaque, elle s'efface derrière.
                    let trail = 70.0 * .pi / 180, steps = 12
                    for i in 0..<steps {
                        let t0 = a - trail * Double(i + 1) / Double(steps), t1 = a - trail * Double(i) / Double(steps)
                        var w = Path(); w.move(to: c)
                        w.addArc(center: c, radius: r, startAngle: .radians(t0), endAngle: .radians(t1), clockwise: false)
                        w.closeSubpath()
                        g.fill(w, with: .color(CW.green.opacity(0.18 * (1 - Double(i) / Double(steps)))))
                    }
                    var lead = Path(); lead.move(to: c)
                    lead.addLine(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
                    g.stroke(lead, with: .color(CW.green.opacity(0.85)), lineWidth: 1.5)
                }
                g.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .color(CW.green))

                let now = timeline.date.timeIntervalSinceReferenceDate
                for b in blips {
                    let d = r * (1 - b.strength * 0.9)
                    let p = CGPoint(x: c.x + cos(b.angle) * d, y: c.y + sin(b.angle) * d)
                    // Ping : l'appareil s'allume au passage du balayage, puis s'estompe.
                    var ping = 1.0
                    if sweeping {
                        var da = (a - b.angle).truncatingRemainder(dividingBy: 2 * .pi); if da < 0 { da += 2 * .pi }
                        ping = max(0.45, 0.45 + 0.55 * max(0, 1 - da / (50 * .pi / 180)))
                    }
                    let pulse = b.highlighted ? 1 + 0.25 * sin(now * 4) : 1
                    let s = (b.highlighted ? 11 : 7) * pulse
                    g.fill(Path(ellipseIn: CGRect(x: p.x - s, y: p.y - s, width: 2 * s, height: 2 * s)), with: .color(b.color.opacity(0.18 * ping)))
                    g.fill(Path(ellipseIn: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)), with: .color(b.color.opacity(ping)))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(blips.count) appareils")
    }
}
#endif
