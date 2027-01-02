import CoreMotion
import CyberDesign
import SensorKit
import Survey
import SwiftUI

@Observable
final class ShakeModel {
    enum Mode: String, CaseIterable {
        case knock = "Coups", shake = "Secousses"
        /// En g. Un coup sur la table se sent à travers elle ; une secousse se fait à la main.
        var threshold: Double { self == .knock ? 0.06 : 1.2 }
    }
    var mode = Mode.knock { didSet { if mode != oldValue { reset() } } }
    private(set) var counter = KnockCounter(threshold: Mode.knock.threshold)
    private(set) var trace: [Double] = []
    private(set) var strongest = 0.0
    private(set) var isMissing = false
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored private var recent: [Double] = []
    /// Le doigt qui vient de toucher l'écran n'est pas un coup.
    @ObservationIgnored private var mute = 0.0

    func start() {
        guard m.isDeviceMotionAvailable else { isMissing = true; return }
        reset()
        m.deviceMotionUpdateInterval = 0.01
        m.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let a = motion.userAcceleration
            take((a.x * a.x + a.y * a.y + a.z * a.z).squareRoot(), motion.timestamp)
        }
    }
    func stop() { m.stopDeviceMotionUpdates() }
    func reset() { counter = KnockCounter(threshold: mode.threshold); trace = []; recent = []; strongest = 0; mute = 0 }
    private func take(_ g: Double, _ t: Double) {
        if mute == 0 { mute = t + 0.6 }
        guard t > mute else { return }
        recent.append(g)
        var next = counter
        if next.add(g, at: t) || next != counter { counter = next }
        // L'écran se redessine dix fois par seconde, pas cent.
        guard recent.count >= 10 else { return }
        strongest = max(strongest, recent.max() ?? 0)
        trace += recent; recent = []
        if trace.count > 800 { trace.removeFirst(trace.count - 800) }
    }
}

struct ShakeView: View {
    @State private var model = ShakeModel()
    @AppStorage("shake.record") private var best = 0.0
    private var count: Int { model.counter.knocks.count }
    var body: some View {
        InstrumentPage(title: "Secousse") {
            if model.isMissing { ContentUnavailableView("Capteur de mouvement indisponible", systemImage: "iphone.radiowaves.left.and.right") }
            else {
                Picker("Quoi compter", selection: $model.mode) { ForEach(ShakeModel.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Reading(value: "\(count)", detail: model.counter.rhythm.map { "Rythme régulier : \(Units.number($0, 0)) par minute" } ?? (model.mode == .knock ? "Posez l'iPhone sur la table et frappez à côté" : "Secouez l'iPhone, en le tenant bien"), color: CW.orange)
                    .contentTransition(.numericText()).animation(.snappy, value: count)
                VStack(alignment: .leading) { Text("Force, 8 dernières secondes").font(.headline); Trace(values: model.trace, floor: model.mode.threshold * 2, mark: model.mode.threshold, label: "Force des coups") }.card()
                VStack(spacing: 10) {
                    LabeledContent("Plus fort", value: "\(Units.number(model.strongest, 2)) g")
                    if model.mode == .shake { LabeledContent("Votre record", value: "\(Units.number(max(best, model.strongest), 2)) g") }
                    Button("Recommencer", systemImage: "arrow.counterclockwise") { model.reset() }
                }.card()
                KeepBar(isReady: count > 0) {
                    let k = model.counter.knocks, t0 = k.first?.time ?? 0
                    return InstrumentRecord(tool: "Secousse", value: "\(k.count) \(model.mode.rawValue.lowercased())", details: ["Plus fort : \(Units.number(model.strongest, 2)) g"] + (model.counter.rhythm.map { ["Rythme : \(Units.number($0, 0)) par minute"] } ?? []),
                                            columns: ["Temps (s)", "Force (g)"], rows: k.map { [$0.time - t0, $0.force] })
                }
            }
            Note("1 g est la pesanteur. Le trait orange est la force à partir de laquelle un coup compte.")
        }
        .onAppear { model.start() }.onDisappear { model.stop() }
        .onChange(of: model.strongest) { if model.mode == .shake { best = max(best, model.strongest) } }
    }
}
