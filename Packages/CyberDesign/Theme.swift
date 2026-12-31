#if canImport(SwiftUI)
import CyberCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Couleurs du système, claires ou sombres selon le réglage de l'appareil. Le bleu dit ce qui se touche ; le reste est neutre.
public enum CW {
    #if os(iOS)
    public static let background = Color(uiColor: .systemGroupedBackground)
    public static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    public static let stroke = Color(uiColor: .separator)
    public static let secondary = Color(uiColor: .secondaryLabel)
    /// Textes et valeurs.
    public static let ink = Color(uiColor: .label)
    /// Ce qui se touche, ce qui est choisi, ce qui est mesuré.
    public static let tint = Color(uiColor: .systemBlue)
    /// Avertissement, lisible aussi en petit sur fond clair.
    public static let orange = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0.76, green: 0.36, blue: 0, alpha: 1) })
    public static let red = Color(uiColor: .systemRed)
    #else
    public static let background = Color.black
    public static let surface = Color(white: 0.12)
    public static let stroke = Color(white: 0.24)
    public static let secondary = Color(white: 0.68)
    public static let ink = Color.white
    public static let tint = Color(red: 0.24, green: 0.6, blue: 1)
    public static let orange = Color.orange
    public static let red = Color(red: 1, green: 0.32, blue: 0.32)
    #endif
}

public extension Severity {
    var color: Color {
        switch self { case .info: CW.secondary; case .low: CW.tint; case .medium: .yellow; case .high: CW.orange; case .critical: CW.red }
    }
    /// La couleur n'est jamais le seul indice de gravité.
    var symbol: String {
        switch self {
        case .info: "info.circle"; case .low: "arrow.down.circle"; case .medium: "exclamationmark.circle"
        case .high: "exclamationmark.triangle.fill"; case .critical: "xmark.octagon.fill"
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

/// Radar : le rayon traduit la force du signal. L'angle est arbitraire (le BLE ne donne pas la direction).
public struct RadarView: View {
    public struct Blip: Identifiable, Equatable {
        public let id: UUID, strength: Double, highlighted: Bool, color: Color
        public init(id: UUID, strength: Double, highlighted: Bool, color: Color = CW.tint) {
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
                    g.stroke(Path(ellipseIn: CGRect(x: c.x - r * f, y: c.y - r * f, width: 2 * r * f, height: 2 * r * f)), with: .color(CW.tint.opacity(0.22)), lineWidth: 1)
                }
                var axes = Path()
                axes.move(to: CGPoint(x: c.x - r, y: c.y)); axes.addLine(to: CGPoint(x: c.x + r, y: c.y))
                axes.move(to: CGPoint(x: c.x, y: c.y - r)); axes.addLine(to: CGPoint(x: c.x, y: c.y + r))
                g.stroke(axes, with: .color(CW.tint.opacity(0.12)), lineWidth: 1)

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
                        g.fill(w, with: .color(CW.tint.opacity(0.18 * (1 - Double(i) / Double(steps)))))
                    }
                    var lead = Path(); lead.move(to: c)
                    lead.addLine(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
                    g.stroke(lead, with: .color(CW.tint.opacity(0.85)), lineWidth: 1.5)
                }
                g.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .color(CW.tint))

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
