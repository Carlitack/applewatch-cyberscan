import CoreMotion
import CyberDesign
import SensorKit
import Survey
import SwiftUI

@Observable
final class VibrationModel {
    /// Force moyenne et plus forte secousse, en millièmes de g ; fréquence dominante en hertz.
    private(set) var force = 0.0
    private(set) var strongest = 0.0
    private(set) var frequency: Double?
    private(set) var spectrum: [Double] = []
    private(set) var trace: [Double] = []
    private(set) var isMissing = false
    private(set) var isReady = false
    static let rate = 100.0
    private static let size = 512
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored private var axes: [[Float]] = [[], [], []]
    @ObservationIgnored private var fresh = 0

    func start() {
        guard m.isDeviceMotionAvailable else { isMissing = true; return }
        reset()
        m.deviceMotionUpdateInterval = 1 / Self.rate
        m.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let a = motion?.userAcceleration else { return }
            take(a.x, a.y, a.z)
        }
    }
    func stop() { m.stopDeviceMotionUpdates() }
    func reset() { axes = [[], [], []]; trace = []; strongest = 0; force = 0; frequency = nil; spectrum = []; isReady = false; fresh = 0 }
    private func take(_ x: Double, _ y: Double, _ z: Double) {
        for (i, v) in [x, y, z].enumerated() { axes[i].append(Float(v)); if axes[i].count > Self.size { axes[i].removeFirst() } }
        fresh += 1
        // L'écran se redessine cinq fois par seconde, pas cent.
        guard fresh >= 20 else { return }
        fresh = 0
        var g: [Double] = []
        for i in max(0, axes[0].count - 20)..<axes[0].count {
            let a = Double(axes[0][i]), b = Double(axes[1][i]), c = Double(axes[2][i])
            g.append((a * a + b * b + c * c).squareRoot() * 1000)
        }
        trace += g; if trace.count > 1000 { trace.removeFirst(trace.count - 1000) }
        strongest = max(strongest, g.max() ?? 0)
        guard axes[0].count == Self.size else { return }
        let p = axes.map(Spectrum.power), sum = p[0].indices.map { p[0][$0] + p[1][$0] + p[2][$0] }
        // Sous 1 Hz, c'est la main ou la dérive du capteur.
        let usable = sum[6...].reduce(0, +)
        force = usable.squareRoot() * 1000; spectrum = sum.map { $0.squareRoot() * 1000 }
        frequency = force > 1 ? Spectrum.peak(sum, rate: Self.rate, above: 1) : nil
        isReady = true
    }
}

struct VibrationView: View {
    @State private var model = VibrationModel()
    var body: some View {
        InstrumentPage(title: "Vibrations") {
            if model.isMissing { ContentUnavailableView("Capteur de mouvement indisponible", systemImage: "waveform.path") }
            else {
                Reading(value: model.frequency.map { Units.number($0, 1) + " Hz" } ?? "…", detail: !model.isReady ? "Mesure en cours, 5 secondes…" : model.frequency.map { "\(Units.number($0 * 60, 0)) tours ou battements par minute" } ?? "Aucune vibration régulière")
                VStack(alignment: .leading) { Text("Secousses").font(.headline); Trace(values: model.trace, floor: 10, label: "Secousses") }.card()
                VStack(alignment: .leading) {
                    Text("Fréquences, de 0 à 50 Hz").font(.headline); Trace(values: model.spectrum, floor: 2, label: "Fréquences")
                }.card()
                VStack(spacing: 10) {
                    LabeledContent("Force moyenne", value: "\(Units.number(model.force, 1)) mg")
                    LabeledContent("Plus forte secousse", value: "\(Units.number(model.strongest, 0)) mg")
                    Button("Recommencer", systemImage: "arrow.counterclockwise") { model.reset() }
                }.card()
                KeepBar(isReady: model.isReady) {
                    InstrumentRecord(tool: "Vibrations", value: model.frequency.map { Units.number($0, 1) + " Hz" } ?? "Aucune fréquence nette", details: ["Force moyenne \(Units.number(model.force, 1)) mg", "Plus forte secousse \(Units.number(model.strongest, 0)) mg"], columns: ["Temps (s)", "Secousse (mg)"], rows: model.trace.enumerated().map { [Double($0.offset) / VibrationModel.rate, $0.element] })
                }
            }
            Note("Posez l'iPhone sur la machine, le meuble ou le sol, et ne le touchez plus. 1 mg est un millième de la pesanteur. Au-dessus de 50 Hz, le capteur ne voit plus rien.")
        }
        .onAppear { model.start() }.onDisappear { model.stop() }
    }
}
