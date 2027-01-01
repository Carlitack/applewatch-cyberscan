import ARKit
import AudioToolbox
import CoreMotion
import CyberDesign
import SceneKit
import SensorKit
import Survey
import SwiftUI

@Observable
final class MetalModel {
    private(set) var scan = MetalScan()
    private(set) var isMissing = false
    private(set) var found: [Double] = []
    private(set) var isPlacing = false
    private(set) var problem: String?
    var isSounding = true
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored private var beeped = Date.distantPast
    @ObservationIgnored private(set) lazy var view: ARSCNView = { let v = ARSCNView(); v.automaticallyUpdatesLighting = true; return v }()
    static var canPlace: Bool { ARWorldTrackingConfiguration.isSupported }

    func start() {
        guard m.isMagnetometerAvailable else { isMissing = true; return }
        m.magnetometerUpdateInterval = 1.0 / 50
        m.startMagnetometerUpdates(to: .main) { [weak self] d, _ in
            guard let self, let f = d?.magneticField else { return }
            take(MagnetMath.magnitude(x: f.x, y: f.y, z: f.z))
        }
    }
    func stop() { m.stopMagnetometerUpdates(); place(false) }
    func reset() { scan = MetalScan(); found = []; clear() }
    private func take(_ f: Double) {
        if let top = scan.add(f) { found.append(top); if isPlacing { mark(top) } }
        // Un son, jamais de vibration : le moteur du vibreur contient un aimant et fausserait la mesure.
        let s = scan.strength
        guard isSounding, s > 0, -beeped.timeIntervalSinceNow > 0.7 - 0.6 * s else { return }
        beeped = Date(); AudioServicesPlaySystemSound(1057)
    }

    func place(_ on: Bool) {
        guard on != isPlacing else { return }
        isPlacing = on
        if on { problem = nil; view.session.run(ARWorldTrackingConfiguration()) } else { view.session.pause() }
    }
    func clear() { for n in view.scene.rootNode.childNodes where n.name == "repere" { n.removeFromParentNode() } }
    /// Pose un repère au bout de l'iPhone : le capteur est en haut, près de la caméra.
    func mark(_ top: Double? = nil) {
        guard let c = view.session.currentFrame?.camera, case .normal = c.trackingState else { problem = "Position perdue : montrez la pièce à la caméra, puis recommencez."; return }
        problem = nil
        // L'axe x de la caméra va du haut vers le bas de l'iPhone.
        let t = c.transform, tip = t.columns.3 - t.columns.0 * 0.03, g = SCNSphere(radius: 0.012)
        g.firstMaterial?.lightingModel = .constant
        g.firstMaterial?.diffuse.contents = (top ?? scan.offset) > 60 ? UIColor.systemRed : UIColor.systemOrange
        let n = SCNNode(geometry: g)
        n.name = "repere"; n.simdPosition = simd_float3(tip.x, tip.y, tip.z)
        view.scene.rootNode.addChildNode(n)
    }
}
private struct MetalScene: UIViewRepresentable {
    let model: MetalModel
    func makeUIView(context: Context) -> ARSCNView { model.view }
    func updateUIView(_ v: ARSCNView, context: Context) {}
}

struct MetalView: View {
    @State private var model = MetalModel()
    var body: some View {
        InstrumentPage(title: "Détecteur de métal") {
            if model.isMissing { ContentUnavailableView("Magnétomètre indisponible", systemImage: "wave.3.right") }
            else {
                let s = model.scan
                Reading(value: "+\(Units.number(s.offset, 0)) µT", detail: !s.isReady ? "Ne bougez pas, mesure du champ ambiant…" : s.strength == 0 ? "Rien de proche" : s.strength > 0.6 ? "Métal tout près" : "Métal proche", color: s.strength > 0.6 ? CW.red : s.strength > 0 ? CW.orange : CW.ink)
                Trace(values: s.trace, floor: 20, mark: MetalScan.threshold, label: "Écart au champ ambiant").card()
                if model.isPlacing {
                    MetalScene(model: model).frame(height: 380).clipShape(.rect(cornerRadius: 18)).accessibilityLabel("Repères sur le mur")
                    if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(CW.orange) }
                    HStack {
                        Button("Poser un repère ici", systemImage: "mappin") { model.mark() }
                        Spacer()
                        Button("Effacer", role: .destructive) { model.clear() }
                    }.buttonStyle(.bordered)
                }
                VStack(alignment: .leading, spacing: 12) {
                    LabeledContent("Pièces trouvées", value: "\(model.found.count)")
                    Toggle("Son", isOn: $model.isSounding)
                    if MetalModel.canPlace { Toggle("Repères sur le mur", isOn: Binding { model.isPlacing } set: { model.place($0) }) }
                    Button("Recommencer", systemImage: "arrow.counterclockwise") { model.reset() }
                }.card()
                KeepBar(isReady: s.isReady) {
                    InstrumentRecord(tool: "Détecteur de métal", value: "\(model.found.count) pièce\(model.found.count > 1 ? "s" : "")", details: ["Écart maximal \(Units.number(s.highest, 0)) µT", "Champ ambiant \(Units.number(s.baseline, 0)) µT"], columns: ["Temps (s)", "Écart (µT)"], rows: s.trace.enumerated().map { [Double($0.offset) / 50, $0.element] })
                }
            }
            Note("Le capteur est en haut de l'iPhone. Retirez la coque aimantée, gardez la même inclinaison, et passez lentement le haut de l'iPhone le long du mur.")
            if model.isPlacing { Note("Tenez l'iPhone perpendiculaire au mur, le haut contre le mur, pour que la caméra voie encore la pièce. Reculez ensuite : les repères restent en place.") }
            Label("Sent le fer et l'acier, pas le cuivre, les tuyaux en plastique ni les câbles électriques. Ne suffit pas pour percer sans risque.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(CW.orange)
        }
        .onAppear { model.start() }.onDisappear { model.stop() }
    }
}
