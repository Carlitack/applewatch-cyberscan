import BluetoothAnalyzer
import Charts
import CoreLocation
import CoreMotion
import CyberDesign
import SensorKit
import SwiftUI
import WatchBridge
import WatchKit

private struct StatusLine: View {
    let text: String
    var body: some View {
        let ok = text.hasPrefix("Actif")
        Text(text).font(.caption2)
            .foregroundStyle(ok ? CW.green : CW.orange)
            .frame(maxWidth: .infinity)
    }
}

struct ToolsScreen: View {
    var body: some View {
        List {
            NavigationLink { SweepScreen() } label: { Label("Balayage", systemImage: "eye.trianglebadge.exclamationmark") }
            NavigationLink { WaypointScreen() } label: { Label("Retour au point", systemImage: "mappin.and.ellipse") }
            NavigationLink { HeartScreen() } label: { Label("Cœur", systemImage: "heart.fill") }
            NavigationLink { LevelScreen() } label: { Label("Niveau", systemImage: "level") }
            NavigationLink { MagnetScreen() } label: { Label("Magnétomètre", systemImage: "wave.3.right") }
            NavigationLink { CompassScreen() } label: { Label("Boussole", systemImage: "location.north.line") }
            NavigationLink { BaroScreen() } label: { Label("Baromètre", systemImage: "barometer") }
            NavigationLink { SoundScreen() } label: { Label("Sonomètre", systemImage: "waveform") }
            NavigationLink { StepScreen() } label: { Label("Podomètre", systemImage: "figure.walk") }
            NavigationLink { ShakeScreen() } label: { Label("Secousse / toc", systemImage: "burst") }
            NavigationLink { ChronoScreen() } label: { Label("Chronomètre", systemImage: "stopwatch") }
            NavigationLink { TorchScreen() } label: { Label("Lampe", systemImage: "flashlight.on.fill") }
            NavigationLink { DiagnosticScreen() } label: { Label("Diagnostic", systemImage: "stethoscope") }
        }
        .navigationTitle("Outils")
    }
}

struct LevelScreen: View {
    @State private var tool = LevelTool()
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(CW.secondary.opacity(0.4), lineWidth: 2).frame(width: 110, height: 110)
                Circle().stroke(CW.secondary.opacity(0.25), lineWidth: 1).frame(width: 12, height: 12)
                Circle().fill(tool.level ? CW.green : CW.orange).frame(width: 24, height: 24)
                    .offset(x: tool.bubble.x * 46, y: tool.bubble.y * 46)
                    .animation(.easeOut(duration: 0.1), value: tool.bubble)
            }
            Text(tool.level ? "Au niveau" : String(format: "%.0f° / %.0f°", tool.pitch, tool.roll))
                .font(.caption.monospaced()).foregroundStyle(tool.level ? CW.green : CW.secondary)
            StatusLine(text: tool.status)
        }
        .navigationTitle("Niveau").onAppear { tool.start() }.onDisappear { tool.stop() }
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
                Text(String(format: "%.0f", tool.field)).font(.system(size: 42, weight: .bold, design: .rounded)).foregroundStyle(color)
                Text("µT — \(tool.level.title)").font(.caption2).foregroundStyle(color)
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(CW.secondary.opacity(0.25))
                    Capsule().fill(color).frame(width: geo.size.width * tool.intensity)
                }
            }.frame(height: 10).listRowBackground(Color.clear)
            LabeledContent("Référence", value: String(format: "%.0f µT", tool.baseline)).font(.caption)
            LabeledContent("Écart", value: String(format: "%+.0f µT", tool.field - tool.baseline)).font(.caption)
            LabeledContent("Maximum", value: String(format: "%.0f µT", tool.maxField)).font(.caption)
            Button("Réinitialiser", systemImage: "arrow.counterclockwise") { tool.resetBaseline() }
            StatusLine(text: tool.status).listRowBackground(Color.clear)
        }
        .navigationTitle("Métal").onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct CompassScreen: View {
    @State private var tool = CompassTool()
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(CW.secondary.opacity(0.3), lineWidth: 2).frame(width: 110, height: 110)
                Image(systemName: "location.north.fill").font(.largeTitle).foregroundStyle(tool.heading == nil ? CW.secondary : CW.red)
                    .rotationEffect(.degrees(-(tool.heading ?? 0))).animation(.easeOut(duration: 0.15), value: tool.heading)
            }
            Text(tool.heading.map { String(format: "%.0f° %@", $0, GeoPoint.cardinal($0)) } ?? "—").font(.title3.monospaced().bold())
            StatusLine(text: tool.accuracy < 0 ? tool.status : "Actif · nord magnétique ±\(Int(tool.accuracy))°")
        }
        .navigationTitle("Boussole").onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct BaroScreen: View {
    @State private var tool = BaroTool()
    var body: some View {
        List {
            VStack(spacing: 2) {
                Text(tool.pressure.map { String(format: "%.1f", $0) } ?? "—").font(.system(size: 34, weight: .bold, design: .rounded))
                Text("hPa").font(.caption2).foregroundStyle(CW.secondary)
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            LabeledContent("Dénivelé", value: String(format: "%+.1f m", tool.relativeAltitude)).font(.caption)
            if tool.samples.count > 1 {
                Chart(tool.samples, id: \.date) { LineMark(x: .value("Heure", $0.date), y: .value("hPa", $0.hPa)) }
                    .chartYScale(domain: .automatic(includesZero: false)).foregroundStyle(CW.green).frame(height: 70)
            }
            Text(tool.trend?.rawValue ?? "Tendance : rouvrez cet écran dans 30 min ou plus.").font(.caption)
                .foregroundStyle(tool.trend == .storm ? CW.red : CW.secondary)
            Text("La tendance n'a de sens que si vous êtes resté à la même altitude.").font(.caption2).foregroundStyle(CW.secondary)
            StatusLine(text: tool.status).listRowBackground(Color.clear)
        }
        .navigationTitle("Baromètre").onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct HeartScreen: View {
    @Environment(\.scenePhase) private var phase
    @State private var tool = HeartTool()
    @State private var paused = false
    private func text(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "—" }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { t in
            let live = tool.stats.isLive(at: t.date)
            List {
                VStack(spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill").font(.title3).foregroundStyle(live ? CW.red : CW.secondary)
                            .symbolEffect(.pulse, isActive: live)
                        Text(live ? text(tool.stats.samples.last?.bpm) : "—").font(.system(size: 46, weight: .bold, design: .rounded))
                    }
                    Text("battements / min").font(.caption2).foregroundStyle(CW.secondary)
                }.frame(maxWidth: .infinity).listRowBackground(Color.clear).accessibilityElement(children: .combine)
                StatusLine(text: tool.isMeasuring && !live ? (tool.stats.samples.isEmpty ? "Recherche du pouls… Serrez la montre." : "Signal perdu. Serrez la montre.") : tool.status).listRowBackground(Color.clear)
                if tool.stats.samples.count > 1 {
                    Chart(tool.stats.samples, id: \.date) { LineMark(x: .value("Heure", $0.date), y: .value("bpm", $0.bpm)) }
                        .chartYScale(domain: .automatic(includesZero: false)).foregroundStyle(CW.red).frame(height: 70)
                }
                LabeledContent("Minimum", value: text(tool.stats.minimum)).font(.caption)
                LabeledContent("Moyenne", value: text(tool.stats.average)).font(.caption)
                LabeledContent("Maximum", value: text(tool.stats.maximum)).font(.caption)
                Text("Indicatif, pas un avis médical. Rien n'est enregistré.").font(.caption2).foregroundStyle(CW.secondary)
            }
        }
        .navigationTitle("Cœur").onAppear { tool.start() }.onDisappear { tool.stop() }
        // Une séance garde l'app et le capteur actifs même sur le cadran : sans arrêt explicite, la batterie se viderait.
        .onChange(of: phase) { _, p in
            if p == .background, tool.isOn { tool.stop(); paused = true }
            else if p == .active, paused { paused = false; tool.start() }
        }
    }
}

struct SoundScreen: View {
    @Environment(\.scenePhase) private var phase
    @State private var tool = SoundTool()
    @State private var paused = false
    private func text(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "—" }
    var body: some View {
        List {
            VStack(spacing: 2) {
                Text(text(tool.spl)).font(.system(size: 46, weight: .bold, design: .rounded))
                Text("dB (approx.)").font(.caption2).foregroundStyle(CW.secondary)
                if let v = tool.spl { Text(SoundMeter.scale(spl: v).rawValue).font(.caption).foregroundStyle(v >= 85 ? CW.red : v >= 70 ? CW.orange : CW.green) }
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            LabeledContent("Moyenne", value: text(tool.stats.average)).font(.caption)
            LabeledContent("Maximum", value: tool.stats.count == 0 ? "—" : text(tool.stats.peak)).font(.caption)
            Button("Réinitialiser", systemImage: "arrow.counterclockwise") { tool.resetStats() }
            Stepper(value: $tool.calibration, in: 60...140, step: 1) { Text("Étalonnage \(Int(tool.calibration) - 100, format: .number.sign(strategy: .always()))").font(.caption2) }
            StatusLine(text: tool.status).listRowBackground(Color.clear)
            Text("Aucun son n'est enregistré.").font(.caption2).foregroundStyle(CW.secondary)
        }
        .navigationTitle("Sonomètre").onAppear { tool.start() }.onDisappear { tool.stop() }
        // Le système coupe le micro en arrière-plan : on le rend, puis on le rouvre.
        .onChange(of: phase) { _, p in
            if p == .background { tool.stop(); paused = true }
            else if p == .active, paused { paused = false; tool.start() }
        }
    }
}

/// Flèche vers un cap géographique.
struct BearingArrow: View {
    let bearing: Double, compass: CompassTool, size: Double
    var body: some View {
        if let north = compass.trueHeading {
            Image(systemName: "location.north.fill").font(.system(size: size)).foregroundStyle(CW.green)
                .rotationEffect(.degrees(bearing - north)).accessibilityLabel("Vers \(GeoPoint.cardinal(bearing))")
        } else {
            // Sans cap fiable, une flèche enverrait dans une mauvaise direction.
            Text("Vers \(GeoPoint.cardinal(bearing)) (\(Int(bearing))°)").font(.headline)
            Text(compass.accuracy < 0 ? compass.status : "Nord géographique pas encore connu").font(.caption2).foregroundStyle(CW.orange).multilineTextAlignment(.center)
        }
    }
}

struct WaypointScreen: View {
    @State private var tool = WaypointTool()
    @State private var compass = CompassTool()
    var body: some View {
        List {
            if let m = tool.mark {
                if let here = tool.here {
                    let d = here.distance(to: m.point), bearing = here.bearing(to: m.point)
                    VStack(spacing: 4) {
                        BearingArrow(bearing: bearing, compass: compass, size: 44)
                        Text(d < 1000 ? String(format: "%.0f m", d) : String(format: "%.2f km", d / 1000)).font(.title3.bold())
                        if d <= max(tool.accuracy, 5) { Text("Vous y êtes, à la précision du GPS").font(.caption2).foregroundStyle(CW.secondary) }
                    }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
                Text("Enregistré \(m.date.formatted(.relative(presentation: .named)))").font(.caption2).foregroundStyle(CW.secondary)
                Button("Oublier ce point", systemImage: "trash", role: .destructive) { tool.forget() }
            } else {
                Button("Marquer ici", systemImage: "mappin.and.ellipse") { tool.save() }.disabled(tool.here == nil)
                Text("Voiture, tente, entrée : la flèche vous y ramène. La position reste sur la montre.").font(.caption2).foregroundStyle(CW.secondary)
            }
            StatusLine(text: tool.status).listRowBackground(Color.clear)
        }
        .navigationTitle("Retour").onAppear { tool.start(); compass.start(geographic: true) }.onDisappear { tool.stop(); compass.stop() }
    }
}

/// Balayage d'une pièce : ce qui émet en Bluetooth, puis les inconnus du réseau vus par l'iPhone, puis l'inspection à la main.
struct SweepScreen: View {
    @Environment(RadarModel.self) private var radar
    @Environment(WatchModel.self) private var model
    @AppStorage("sweep.mine") private var mine = ""
    @State private var started: Date?
    @State private var results: [SweepItem]?
    /// Secondes réellement écoutées lors du dernier balayage.
    @State private var heard = 0.0
    private static let duration = 30.0
    /// Une écoute écourtée (écran quitté, Bluetooth coupé, permission tardive) ne permet pas de conclure.
    private var isComplete: Bool { heard >= Self.duration - 1 }

    var body: some View {
        List {
            if let started {
                TimelineView(.periodic(from: started, by: 1)) { c in
                    ProgressView(value: min(Self.duration, radar.heard(since: started, at: c.date)), total: Self.duration) { Text(radar.isListening ? "Écoute Bluetooth… \(radar.devices.count)" : "Activation du Bluetooth…").font(.caption) }
                }
                Text("Faites lentement le tour de la pièce.").font(.caption2).foregroundStyle(CW.secondary)
            } else {
                Button(results == nil ? "Balayer la pièce" : "Recommencer", systemImage: "dot.radiowaves.left.and.right") { started = Date() }.foregroundStyle(CW.green)
            }
            if let p = radar.problem { Text(p).font(.caption).foregroundStyle(CW.orange) }
            if let results {
                if !isComplete {
                    Label("Balayage incomplet : \(Int(heard)) s d'écoute sur \(Int(Self.duration)). Gardez l'écran ouvert et recommencez.", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(CW.orange)
                }
                Section("Bluetooth : \(results.count) à vérifier") {
                    if results.isEmpty { Text(isComplete ? "Rien de notable parmi les appareils captés." : "Rien à conclure.").font(.caption) }
                    ForEach(results) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(r.title, systemImage: r.severity.symbol).font(.caption.bold()).foregroundStyle(r.severity.color)
                            Text(r.reason).font(.caption2).foregroundStyle(CW.secondary)
                            Text("Signal \(r.rssi) dBm").font(.caption2.monospaced())
                        }
                        .swipeActions { Button("À moi", systemImage: "checkmark") { mine += r.id.uuidString + ","; self.results?.removeAll { $0.id == r.id } }.tint(CW.green) }
                    }
                }
                Section("Réseau (dernière analyse iPhone)") {
                    let s = model.snapshot, unknown = s.devices.filter { $0.severity != nil }
                    if let date = s.networkDate {
                        NetworkOrigin(name: s.networkName, date: date)
                        if let n = s.unknownDevices, n == 0 { Text("Aucun inconnu parmi \(s.deviceCount) appareil(s).").font(.caption2) }
                        ForEach(unknown) { d in
                            VStack(alignment: .leading) { Text(d.title).font(.caption.bold()); Text(d.detail).font(.caption2).foregroundStyle(CW.secondary) }
                        }
                        if let n = s.unknownDevices, n > unknown.count { Text("Et \(n - unknown.count) autre(s), à voir sur l'iPhone.").font(.caption2).foregroundStyle(CW.orange) }
                    } else { Text("Lancez une analyse réseau sur l'iPhone.").font(.caption2).foregroundStyle(CW.secondary) }
                }
                Section("À la main") { NavigationLink { MagnetScreen() } label: { Label("Chercher un aimant", systemImage: "wave.3.right") } }
            }
            Text("Ne voit pas un micro éteint, filaire, GSM, ou Wi-Fi sur un autre réseau. Une liste vide ne garantit rien.").font(.caption2).foregroundStyle(CW.secondary)
        }
        .navigationTitle("Balayage")
        .task(id: started) {
            guard let start = started else { return }
            radar.start()
            // Le compte ne démarre qu'à l'écoute ; 30 s de plus laissent le temps d'accepter la demande Bluetooth.
            while !Task.isCancelled, radar.isScanning, radar.heard(since: start) < Self.duration, Date().timeIntervalSince(start) < Self.duration + 30 {
                heard = radar.heard(since: start)
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled else { return }
            heard = max(heard, radar.heard(since: start))
            let known = Set(mine.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
            results = SweepItem.assess(radar.devices, known: known)
            radar.stop()
            started = nil
            WKInterfaceDevice.current().play(isComplete ? .success : .failure)
        }
        .onDisappear { started = nil; radar.stop() }
    }
}

struct StepScreen: View {
    @State private var tool = StepTool()
    var body: some View {
        List {
            VStack(spacing: 2) {
                Text("\(tool.steps)").font(.system(size: 42, weight: .bold, design: .rounded)).foregroundStyle(CW.green)
                Text("pas aujourd'hui").font(.caption2).foregroundStyle(CW.secondary)
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            LabeledContent("Distance", value: String(format: "%.2f km", tool.distance / 1000)).font(.caption)
            LabeledContent("Cadence", value: String(format: "%.0f pas/min", tool.cadence * 60)).font(.caption)
            StatusLine(text: tool.status).listRowBackground(Color.clear)
        }
        .navigationTitle("Podomètre").onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

struct ShakeScreen: View {
    @State private var tool = ShakeTool()
    var body: some View {
        List {
            VStack(spacing: 2) {
                Text("\(tool.knocks)").font(.system(size: 42, weight: .bold, design: .rounded)).foregroundStyle(CW.orange)
                Text("tocs détectés").font(.caption2).foregroundStyle(CW.secondary)
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            LabeledContent("Accélération", value: String(format: "%.2f g", tool.g)).font(.caption)
            LabeledContent("Pic max", value: String(format: "%.2f g", tool.maxG)).font(.caption)
            Button("Réinitialiser", systemImage: "arrow.counterclockwise") { tool.reset() }
            StatusLine(text: tool.status).listRowBackground(Color.clear)
        }
        .navigationTitle("Secousse").onAppear { tool.start() }.onDisappear { tool.stop() }
    }
}

/// Seules les dates sont gardées : le chronomètre continue écran quitté, app fermée ou montre redémarrée.
struct ChronoScreen: View {
    @AppStorage("chrono.base") private var base = 0.0
    /// Instant du départ, ou 0 à l'arrêt.
    @AppStorage("chrono.start") private var startedAt = 0.0
    private var running: Bool { startedAt > 0 }
    private func elapsed(_ now: Date) -> TimeInterval { running ? max(0, base + now.timeIntervalSince1970 - startedAt) : base }
    private func text(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60, c = Int((t - floor(t)) * 100)
        return m < 60 ? String(format: "%02d:%02d.%02d", m, s, c) : String(format: "%d:%02d:%02d", m / 60, m % 60, s)
    }
    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: 0.03, paused: !running)) { ctx in
                Text(text(elapsed(ctx.date))).font(.system(size: 30, weight: .bold, design: .monospaced))
            }
            HStack {
                Button(running ? "Pause" : "Départ", systemImage: running ? "pause.fill" : "play.fill") {
                    if running { base = elapsed(Date()); startedAt = 0 }
                    else { startedAt = Date().timeIntervalSince1970 }
                }.tint(running ? CW.orange : CW.green)
                Button("Zéro", systemImage: "arrow.counterclockwise") { startedAt = 0; base = 0 }.tint(CW.secondary)
            }.buttonStyle(.bordered)
        }
        .navigationTitle("Chrono")
    }
}

struct TorchScreen: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack { Color.white.ignoresSafeArea() }
            .onTapGesture { dismiss() }
            .navigationTitle("Lampe").navigationBarTitleDisplayMode(.inline)
    }
}

struct DiagnosticScreen: View {
    private func row(_ name: String, _ ok: Bool) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(ok ? CW.green : CW.red)
            Text(name).font(.caption)
        }
    }
    var body: some View {
        let m = CMMotionManager()
        return List {
            if let t = ToolTrace.previous {
                Text("L'app s'est arrêtée pendant : \(t)").font(.caption.bold()).foregroundStyle(CW.orange)
            }
            row("Device motion", m.isDeviceMotionAvailable)
            row("Accéléromètre", m.isAccelerometerAvailable)
            row("Gyroscope", m.isGyroAvailable)
            row("Magnétomètre (brut)", m.isMagnetometerAvailable)
            row("Baromètre", CMAltimeter.isRelativeAltitudeAvailable())
            row("Podomètre", CMPedometer.isStepCountingAvailable())
            row("Boussole", CLLocationManager.headingAvailable())
            Text("Capture cet écran si un outil ne marche pas.").font(.caption2).foregroundStyle(CW.secondary)
        }
        .navigationTitle("Diagnostic")
    }
}
