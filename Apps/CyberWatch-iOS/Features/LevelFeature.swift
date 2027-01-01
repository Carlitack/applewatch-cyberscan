import CoreMotion
import CyberDesign
import SensorKit
import Survey
import SwiftUI

@Observable
final class LevelModel {
    private(set) var gravity = SIMD3<Double>(0, 0, -1)
    private(set) var isLive = false
    private(set) var isMissing = false
    @ObservationIgnored private let m = CMMotionManager()
    func start() {
        guard m.isDeviceMotionAvailable else { isMissing = true; return }
        m.deviceMotionUpdateInterval = 1.0 / 30
        m.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            let now = SIMD3(g.x, g.y, g.z)
            gravity = isLive ? gravity + (now - gravity) * 0.25 : now
            isLive = true
        }
    }
    func stop() { m.stopDeviceMotionUpdates(); isLive = false }
    var roll: Double { LevelMath.roll(gx: gravity.x, gy: gravity.y) }
    var elevation: Double { LevelMath.elevation(gz: gravity.z) }
}

struct LevelView: View {
    enum Mode: String, CaseIterable { case flat = "Posé", edge = "Tranche", camera = "Caméra" }
    @State private var model = LevelModel()
    @State private var mode = Mode.flat
    /// Surface prise pour zéro : une gravité pour « Posé », un angle pour « Tranche ».
    @State private var flatZero: SIMD3<Double>?
    @State private var edgeZero: Double?

    /// Un plafond se mesure écran vers le bas.
    private var plumb: SIMD3<Double> { flatZero ?? SIMD3(0, 0, model.gravity.z > 0 ? 1 : -1) }
    private var degrees: Double { mode == .flat ? LevelMath.angle(model.gravity, plumb) : LevelMath.offSquare(model.roll - (edgeZero ?? 0)) }
    private var isLevel: Bool { model.isLive && abs(degrees) < 0.3 }
    private var hasZero: Bool { mode == .flat ? flatZero != nil : edgeZero != nil }
    private var slope: String {
        guard let p = LevelMath.percent(degrees: abs(degrees)) else { return "vertical" }
        return "Pente \(Units.number(p, 1)) % · \(Units.number(p * 10, 0)) mm par mètre"
    }
    var body: some View {
        InstrumentPage(title: "Niveau") {
            Picker("Mode", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if model.isMissing { ContentUnavailableView("Capteur de mouvement indisponible", systemImage: "level") }
            else {
                switch mode {
                case .flat: bubble
                case .edge: edge
                case .camera: SightView(roll: model.roll, elevation: model.elevation, lines: { ["Inclinaison \(Units.number(degrees, 1))°", "Visée \(Units.number(model.elevation, 1))° · \(Date().formatted(date: .numeric, time: .shortened))"] }, name: "Niveau")
                }
                Reading(value: Units.number(degrees, 1) + "°", detail: isLevel ? "De niveau" : slope, color: isLevel ? .green : CW.ink)
                Button(hasZero ? "Revenir au vrai niveau" : "Prendre cette surface pour zéro", systemImage: hasZero ? "arrow.uturn.backward" : "scope") {
                    if mode == .flat { flatZero = hasZero ? nil : model.gravity } else { edgeZero = hasZero ? nil : LevelMath.offSquare(model.roll) }
                }.buttonStyle(.bordered).controlSize(.large)
                KeepBar(isReady: model.isLive) { InstrumentRecord(tool: "Niveau", value: Units.number(degrees, 1) + "°", details: [slope, "Mode : \(mode.rawValue.lowercased())"] + (hasZero ? ["Mesuré par rapport à une autre surface"] : [])) }
            }
            Note(mode == .flat ? "Posez l'iPhone à plat. Le bloc photo dépasse : faites-le déborder du bord, ou prenez d'abord une surface sûre pour zéro." : mode == .edge ? "Posez une tranche de l'iPhone contre la surface, écran vers vous." : "La ligne jaune est l'horizon. Elle devient verte quand l'iPhone est droit.")
        }
        .onAppear { model.start() }.onDisappear { model.stop() }
        .sensoryFeedback(.success, trigger: isLevel) { _, now in now }
    }
    private var bubble: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) / 2, d = model.gravity - plumb, x = -d.x / 0.17, y = d.y / 0.17, l = max(1, (x * x + y * y).squareRoot())
            ZStack {
                Circle().fill(CW.surface); Circle().stroke(CW.stroke, lineWidth: 2); Circle().stroke(isLevel ? .green : CW.secondary, lineWidth: 2).frame(width: r * 0.5, height: r * 0.5)
                Circle().fill(isLevel ? .green : CW.tint).frame(width: r * 0.4, height: r * 0.4).offset(x: x / l * r * 0.8, y: y / l * r * 0.8)
            }.frame(width: r * 2, height: r * 2).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(height: 260).accessibilityElement().accessibilityLabel("Bulle")
    }
    private var edge: some View {
        ZStack {
            Rectangle().fill(CW.stroke).frame(height: 1)
            Rectangle().fill(isLevel ? .green : CW.tint).frame(height: 4).rotationEffect(.degrees(-degrees))
        }.frame(height: 260).clipped().card().accessibilityElement().accessibilityLabel("Inclinaison de la tranche")
    }
}
