import CyberDesign
import SensorKit
import SwiftUI

struct ToolsScreen: View {
    var body: some View {
        List {
            NavigationLink { LevelScreen() } label: { Label("Niveau", systemImage: "level") }
            NavigationLink { MagnetScreen() } label: { Label("Magnétomètre", systemImage: "wave.3.right") }
            NavigationLink { BaroScreen() } label: { Label("Baromètre", systemImage: "barometer") }
            NavigationLink { SoundScreen() } label: { Label("Sonomètre", systemImage: "waveform") }
            NavigationLink { StepScreen() } label: { Label("Podomètre", systemImage: "figure.walk") }
        }
        .navigationTitle("Outils")
    }
}

struct LevelScreen: View {
    @State private var tool = LevelTool()
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(CW.secondary.opacity(0.4), lineWidth: 2).frame(width: 120, height: 120)
                Circle().stroke(CW.secondary.opacity(0.25), lineWidth: 1).frame(width: 12, height: 12)
                Circle().fill(tool.level ? CW.green : CW.orange).frame(width: 26, height: 26)
                    .offset(x: tool.bubble.x * 50, y: tool.bubble.y * 50)
                    .animation(.easeOut(duration: 0.1), value: tool.bubble)
            }
            Text(tool.level ? "Au niveau" : String(format: "%.0f° / %.0f°", tool.pitch, tool.roll))
                .font(.caption.monospaced()).foregroundStyle(tool.level ? CW.green : CW.secondary)
        }
        .navigationTitle("Niveau")
        .onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct MagnetScreen: View {
    @State private var tool = MagnetTool()
    private var color: Color {
        switch tool.level { case .calm: CW.green; case .near: CW.orange; case .strong, .veryStrong: CW.red }
    }
    var body: some View {
        List {
            VStack(spacing: 4) {
                Text(String(format: "%.0f", tool.field)).font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(color)
                Text("µT").font(.caption2).foregroundStyle(CW.secondary)
                Text(tool.level.title).font(.caption).foregroundStyle(color)
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(CW.secondary.opacity(0.25))
                    Capsule().fill(color).frame(width: geo.size.width * tool.intensity)
                }
            }.frame(height: 10).listRowBackground(Color.clear)
            LabeledContent("Référence", value: String(format: "%.0f µT", tool.baseline)).font(.caption)
            LabeledContent("Maximum", value: String(format: "%.0f µT", tool.maxField)).font(.caption)
            Button("Réinitialiser", systemImage: "arrow.counterclockwise") { tool.resetBaseline() }
        }
        .navigationTitle("Métal")
        .onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct BaroScreen: View {
    @State private var tool = BaroTool()
    var body: some View {
        List {
            VStack(spacing: 2) {
                Text(String(format: "%.1f", tool.pressure)).font(.system(size: 36, weight: .bold, design: .rounded))
                Text("hPa").font(.caption2).foregroundStyle(CW.secondary)
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            LabeledContent("Altitude relative", value: String(format: "%+.1f m", tool.relativeAltitude)).font(.caption)
            Text(tool.trendText).font(.caption).foregroundStyle(tool.trendText.contains("orage") ? CW.red : CW.secondary)
        }
        .navigationTitle("Baromètre")
        .onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct SoundScreen: View {
    @State private var tool = SoundTool()
    var body: some View {
        VStack(spacing: 6) {
            if tool.denied { Text("Micro refusé. Autorisez-le dans les réglages.").font(.caption).foregroundStyle(CW.orange).multilineTextAlignment(.center) }
            else {
                Text(String(format: "%.0f", tool.spl)).font(.system(size: 48, weight: .bold, design: .rounded))
                Text("dB (approx.)").font(.caption2).foregroundStyle(CW.secondary)
                Text(tool.scaleText).font(.caption).foregroundStyle(tool.spl >= 85 ? CW.red : tool.spl >= 70 ? CW.orange : CW.green)
            }
        }
        .navigationTitle("Sonomètre")
        .onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct StepScreen: View {
    @State private var tool = StepTool()
    var body: some View {
        List {
            if !tool.available { Text("Podomètre indisponible.").font(.caption).foregroundStyle(CW.orange) }
            else {
                VStack(spacing: 2) {
                    Text("\(tool.steps)").font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(CW.green)
                    Text("pas aujourd'hui").font(.caption2).foregroundStyle(CW.secondary)
                }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
                LabeledContent("Distance", value: String(format: "%.2f km", tool.distance / 1000)).font(.caption)
                LabeledContent("Cadence", value: String(format: "%.0f pas/min", tool.cadence * 60)).font(.caption)
            }
        }
        .navigationTitle("Podomètre")
        .onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}
