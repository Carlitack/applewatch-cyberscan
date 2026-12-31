import ARKit
import CyberDesign
import SceneKit
import Survey
import SwiftUI
#if canImport(RoomPlan) && !targetEnvironment(simulator)
import RoomPlan
#endif

/// Reconnaît murs, portes et meubles pendant le scan libre, sur la même caméra.
/// Le scan n'en dépend pas : si l'iPhone refuse, chauffe ou perd la profondeur, la reconnaissance s'arrête et le relevé continue.
final class RoomSpotter {
    /// Dernier relevé, dans le repère de l'iPhone.
    private(set) var scan: RoomScan?
    private var isRefused = false
    #if canImport(RoomPlan) && !targetEnvironment(simulator)
    private var session: RoomCaptureSession?
    private var proxy: SpotterProxy?
    private var ar: ARSession?
    /// Notre réglage de la caméra, avec la profondeur.
    private let configuration: () -> ARConfiguration
    private var startedAt = Date.distantPast
    private var blindSince: TimeInterval?

    init(_ configuration: @escaping () -> ARConfiguration) { self.configuration = configuration }

    /// Appelé à chaque image. Commence dès que possible, puis surveille que la profondeur arrive toujours.
    func follow(_ ar: ARSession, _ f: ARFrame) {
        guard !isRefused, RoomCaptureSession.isSupported else { return }
        guard session != nil else {
            let s = RoomCaptureSession(arSession: ar)
            let p = SpotterProxy { [weak self] e in Task { @MainActor in self?.receive(e) } }
            s.delegate = p
            session = s; proxy = p; self.ar = ar; startedAt = Date(); blindSince = nil
            s.run(configuration: RoomCaptureSession.Configuration())
            return
        }
        if f.sceneDepth != nil { blindSince = nil } else if let b = blindSince {
            // Sans profondeur, le scan lui-même n'avance plus : il passe avant les meubles.
            if f.timestamp - b > 3 { stop(); isRefused = true; ar.run(configuration()) }
        } else { blindSince = f.timestamp }
        if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) { stop(); isRefused = true }
    }
    private func receive(_ e: SpotterProxy.Event) {
        guard session != nil, let ar else { return }
        switch e {
        case .started:
            // RoomPlan peut couper la profondeur en réglant la caméra : on la redemande, sans toucher au repérage.
            if ar.configuration?.frameSemantics.contains(.sceneDepth) != true { ar.run(configuration()) }
        case .room(let r):
            // Après une reprise, le relevé repart de rien : l'ancien reste affiché tant qu'il en dit plus.
            if let old = scan, r.surfaces.count + r.objects.count < old.surfaces.count + old.objects.count, startedAt.timeIntervalSinceNow > -40 { return }
            scan = r
        case .ended: session = nil; proxy = nil; isRefused = true
        }
    }
    /// Arrête la reconnaissance, pas la caméra. Le dernier relevé reste affiché.
    func stop() {
        guard let s = session else { return }
        session = nil; proxy = nil
        s.delegate = nil
        s.stop(pauseARSession: false)
    }
    #else
    init(_ configuration: @escaping () -> ARConfiguration) {}
    func follow(_ ar: ARSession, _ f: ARFrame) {}
    func stop() {}
    #endif
    #if DEBUG
    func demonstrate(_ s: RoomScan) { scan = s }
    #endif
}

#if canImport(RoomPlan) && !targetEnvironment(simulator)
/// Les rappels arrivent sur une file de RoomPlan : une copie par demi-seconde suffit à la maquette.
private nonisolated final class SpotterProxy: RoomCaptureSessionDelegate, @unchecked Sendable {
    nonisolated enum Event: Sendable { case started, room(RoomScan), ended }
    private let send: @Sendable (Event) -> Void
    private let lock = NSLock()
    private var sentAt = Date.distantPast
    init(_ send: @escaping @Sendable (Event) -> Void) { self.send = send }
    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) { send(.started) }
    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let isDue = lock.withLock { () -> Bool in
            guard sentAt.timeIntervalSinceNow < -0.5 else { return false }
            sentAt = Date()
            return true
        }
        if isDue { send(.room(room.scan(altitude: nil))) }
    }
    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) { send(.ended) }
}
#endif

/// La maquette du scan en cours : elle tourne avec l'iPhone, vue d'en haut et de derrière.
final class LiveRoomScene {
    let view = SCNView(frame: .zero)
    private let house = SCNNode(), me = SCNNode(), camera = HouseModel.camera()
    private var middle = F3.zero, radius: Float = 3, level: Float = 0, turn: Float?

    init() {
        let s = HouseModel.scene(shadows: false)
        s.rootNode.addChildNode(house); s.rootNode.addChildNode(me); s.rootNode.addChildNode(camera)
        // Une flèche au-dessus du sol : où vous êtes, et ce que vous visez.
        let cone = SCNCone(topRadius: 0, bottomRadius: 0.16, height: 0.42), m = SCNMaterial(), n = SCNNode(geometry: cone)
        m.lightingModel = .constant; m.diffuse.contents = UIColor.systemBlue; m.readsFromDepthBuffer = false
        cone.materials = [m]
        n.eulerAngles.x = -.pi / 2; n.renderingOrder = 30
        me.addChildNode(n); me.isHidden = true
        view.scene = s; view.pointOfView = camera
        view.backgroundColor = .clear; view.antialiasingMode = .multisampling2X; view.preferredFramesPerSecond = 20
        view.isUserInteractionEnabled = false
    }
    func show(_ r: LiveRoom) {
        house.childNodes.forEach { $0.removeFromParentNode() }
        for p in r.pieces { house.addChildNode(HouseModel.node(p)) }
        if let n = Self.missing(r.holes, isOverCamera: false) { house.addChildNode(n) }
        level = Float(r.level)
        guard let b = r.bounds else { return }
        middle = F3((b.min + b.max) / 2)
        let e = F3(b.max - b.min)
        radius = max(1.2, (e.x * e.x + e.y * e.y + e.z * e.z).squareRoot() / 2)
    }
    /// `aim` : direction visée, en radians depuis -z vers x.
    func look(eye: V2, aim: Double) {
        let a = Float(aim)
        // La vue tourne doucement : une main qui tremble ne doit pas donner le tournis.
        if let t = turn { let d = atan2(sin(a - t), cos(a - t)); if abs(d) > 0.12 { turn = t + d * 0.35 } } else { turn = a }
        let t = turn ?? a, lift: Float = 0.95, away = radius / sin(HouseModel.field / 2 * .pi / 180) * 0.92
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0.25
        me.isHidden = false
        me.simdPosition = F3(Float(eye.x), level + 1.2, Float(eye.y))
        me.simdOrientation = simd_quatf(angle: -a, axis: F3(0, 1, 0))
        camera.simdPosition = middle + F3(-sin(t) * cos(lift), sin(lift), cos(t) * cos(lift)) * away
        camera.simdOrientation = simd_quatf(angle: -t, axis: F3(0, 1, 0)) * simd_quatf(angle: -lift, axis: F3(1, 0, 0))
        SCNTransaction.commit()
    }

    private static func orange(_ alpha: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.systemOrange.withAlphaComponent(alpha)
        m.isDoubleSided = true; m.writesToDepthBuffer = false; m.blendMode = .alpha
        return m
    }
    /// Les carreaux jamais vus, en un seul morceau. Sur l'image, ils laissent voir ce qui est derrière.
    static func missing(_ holes: [[V3]], isOverCamera: Bool) -> SCNNode? {
        guard !holes.isEmpty else { return nil }
        var points: [F3] = [], corners: [UInt32] = []
        for h in holes where h.count == 4 { let f = UInt32(points.count); points += h.map { F3($0) }; corners += [f, f + 1, f + 2, f, f + 2, f + 3] }
        let g = SCNGeometry(sources: [SkinScene.source(points.withUnsafeBytes { Data($0) }, .vertex, points.count)],
                            elements: [SCNGeometryElement(data: corners.withUnsafeBytes { Data($0) }, primitiveType: .triangles, primitiveCount: corners.count / 3, bytesPerIndex: 4)])
        g.materials = [orange(isOverCamera ? 0.34 : 0.8)]
        let n = SCNNode(geometry: g)
        n.renderingOrder = isOverCamera ? 15 : 2; n.castsShadow = false
        return n
    }
}

/// En haut à droite pendant le scan. Un toucher l'agrandit.
struct LiveRoomView: View {
    let model: FreeScanModel
    @State private var isLarge = false
    var body: some View {
        if let r = model.room, model.phase == .scanning || model.phase == .paused {
            VStack(spacing: 4) {
                Hosted(view: model.scenery.view)
                if let s = r.share { Text(caption(s, r)).font(.caption2.monospacedDigit()).foregroundStyle(.white).lineLimit(isLarge ? 3 : 1).padding(.horizontal, 8).padding(.bottom, 8) }
            }
            .frame(width: isLarge ? 330 : 172, height: isLarge ? 330 : 186).overCamera(.rect(cornerRadius: 20)).clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect).onTapGesture { withAnimation(.snappy) { isLarge.toggle() } }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("Plan du scan").accessibilityValue(r.share.map { caption($0, r) + (r.inventory.isEmpty ? "" : ". " + r.inventory) } ?? "Murs pas encore reconnus")
            .accessibilityHint(isLarge ? "Réduire" : "Agrandir")
        }
    }
    private func caption(_ share: Double, _ r: LiveRoom) -> String {
        let seen = "\(Int((share * 100).rounded(.down))) % vu", n = r.items.count
        if isLarge, !r.inventory.isEmpty { return seen + " · " + r.inventory }
        return n == 0 ? seen : "\(seen) · \(n) meuble\(n > 1 ? "s" : "")"
    }
}
