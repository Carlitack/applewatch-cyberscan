import ARKit
import AVFoundation
import CyberDesign
import SceneKit
import Survey
import UIKit
import WatchBridge

/// Mètre : vise au centre de l'écran, lit la profondeur du LiDAR et garde la médiane de plusieurs images.
@Observable
final class MeterModel: SurveyStation {
    enum Aim: Equatable {
        case searching, ready(Double), unreadable, tooFar, lost
        var advice: String? {
            switch self {
            case .searching: "Bougez doucement l'iPhone…"
            case .ready: nil
            case .unreadable: "Surface illisible : vitre, miroir ou noir brillant"
            case .tooFar: "Trop loin : 5 m au maximum"
            case .lost: "Repérage perdu : bougez plus lentement"
            }
        }
    }
    nonisolated static let reach = 5.0
    private nonisolated static let needed = 10

    var kind = MeasureKind.distance { didSet { if kind != oldValue { shots = []; problem = nil; changed() } } }
    private(set) var shots: [Shot] = []
    private(set) var aim = Aim.searching { didSet { if aim.advice != oldValue.advice { survey.statusChanged() } } }
    /// Le viseur est à cheval sur deux surfaces : le point tomberait sur l'une ou l'autre.
    private(set) var isOnEdge = false
    /// Résultat si le point visé était pris maintenant.
    private(set) var preview: Measure?
    private(set) var isTaking = false
    private(set) var problem: String?
    let survey: SurveyModel

    @ObservationIgnored let view = ARSCNView(frame: .zero)
    @ObservationIgnored private let drawing = SCNNode()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var samples: [V3] = []
    @ObservationIgnored private var takingSince = Date.distantPast
    @ObservationIgnored private var lastFrame: TimeInterval = 0

    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) }
    let isDemonstration: Bool

    init(_ s: SurveyModel) {
        survey = s
        isDemonstration = s.isTesting && !Self.isSupported
        view.scene.rootNode.addChildNode(drawing)
        view.automaticallyUpdatesLighting = false
    }

    var isFull: Bool { shots.count >= kind.limit }
    var result: Measure? { Measure(kind, shots) }

    // MARK: Points

    func take() {
        guard !isTaking, !isFull else { return }
        problem = nil
        samples = []
        takingSince = Date()
        isTaking = true
    }
    func undo() { if !shots.isEmpty { shots.removeLast(); problem = nil; changed() } }
    func reset() { shots = []; problem = nil; changed() }

    /// Une image de plus. Un point n'est gardé que si dix images concordent.
    func receive(_ p: V3, camera: V3) {
        guard isTaking else { return }
        samples.append(p)
        guard samples.count >= Self.needed else { return }
        isTaking = false
        guard let s = Shot(samples: samples, camera: camera) else { return }
        guard s.spread < 0.03 else { problem = "L'iPhone a bougé. Restez immobile un instant."; survey.statusChanged(); return }
        shots.append(s)
        changed()
    }
    private func changed() { preview = nil; draw(target: nil); survey.statusChanged() }

    // MARK: Montre

    var status: SurveyStatus {
        let m = result
        return SurveyStatus(stage: .measuring, title: m?.text ?? kind.title, detail: m?.marginText ?? "\(shots.count) point\(shots.count > 1 ? "s" : "") · \(kind.advice)",
                            advice: problem ?? aim.advice, isUrgent: problem != nil || aim == .lost, commands: [isFull ? .reset : .point] + (shots.isEmpty ? [] : [.undo]))
    }
    func perform(_ c: SurveyCommand) {
        switch c {
        case .point: take()
        case .undo: undo()
        case .reset: reset()
        default: break
        }
    }

    // MARK: Caméra

    func appear() async {
        survey.open(self)
        guard Self.isSupported else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { problem = "Caméra refusée. Réglages › CYBER WATCH › Appareil photo."; return }
        UIApplication.shared.isIdleTimerDisabled = true
        let c = ARWorldTrackingConfiguration()
        c.frameSemantics = ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) ? .smoothedSceneDepth : .sceneDepth
        c.planeDetection = [.horizontal, .vertical]
        view.session.run(c, options: [.resetTracking, .removeExistingAnchors])
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                self?.look()
            }
        }
    }
    func disappear() {
        loop?.cancel(); loop = nil
        isTaking = false
        view.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
        survey.close(self)
    }

    private func look() {
        guard let f = view.session.currentFrame, f.timestamp != lastFrame else { return }
        lastFrame = f.timestamp
        if isTaking, takingSince.timeIntervalSinceNow < -2.5 { isTaking = false; problem = aim.advice ?? "Point illisible. Visez une surface mate."; survey.statusChanged() }
        switch f.camera.trackingState {
        case .normal: break
        case .limited(.initializing): return set(.searching)
        default: return set(.lost)
        }
        guard let r = Self.read(f) else { return set(.unreadable) }
        guard r.distance <= Self.reach else { return set(.tooFar) }
        isOnEdge = r.isOnEdge
        set(.ready(r.distance))
        receive(r.point, camera: r.camera)
        let target = Shot(position: r.point, spread: 0, range: r.distance)
        preview = isFull ? nil : Measure(kind, shots + [target])
        draw(target: isFull ? nil : r.point)
    }
    private func set(_ a: Aim) {
        if case .ready = a {} else { isOnEdge = false; preview = nil }
        if aim != a { aim = a }
    }

    /// Endroit visé, s'il est lisible et assez près.
    nonisolated static func aimed(_ f: ARFrame) -> V3? { read(f).flatMap { $0.distance <= reach ? $0.point : nil } }
    private nonisolated struct Reading { var point: V3, camera: V3, distance: Double, isOnEdge: Bool }
    /// Le centre de l'écran est le centre de l'image : pas de conversion d'orientation à faire.
    private nonisolated static func read(_ f: ARFrame) -> Reading? {
        DepthImage.read(f.smoothedSceneDepth ?? f.sceneDepth, f.camera) { d in
            let w = d.width, h = d.height
            var values: [Double] = []
            for y in h / 2 - 2...h / 2 + 2 {
                for x in w / 2 - 2...w / 2 + 2 where d.confidence(x, y) >= ARConfidenceLevel.medium.rawValue {
                    let v = d.depth(x, y)
                    if v.isFinite, v > 0.1 { values.append(v) }
                }
            }
            guard values.count >= 15 else { return nil }
            values.sort()
            let depth = values[values.count / 2], p = d.camera.point(u: Double(w) / 2, v: Double(h) / 2, depth: depth), o = d.camera.pose.center, e = p - o
            return Reading(point: p, camera: o, distance: (e * e).sum().squareRoot(), isOnEdge: values.last! - values[0] > 0.06 + 0.03 * depth)
        }
    }

    // MARK: Tracé

    private func draw(target: V3?) {
        drawing.childNodes.forEach { $0.removeFromParentNode() }
        let line = UIColor.white, p = shots.map(\.position)
        for q in p { drawing.addChildNode(Self.ball(q, line)) }
        for (a, b) in zip(p, p.dropFirst()) { drawing.addChildNode(Self.rod(a, b, line)) }
        if let target {
            drawing.addChildNode(Self.ball(target, UIColor(white: 1, alpha: 0.6)))
            if let l = p.last { drawing.addChildNode(Self.rod(l, target, UIColor(white: 1, alpha: 0.6))) }
        } else if [.area, .volume].contains(kind), p.count > 2, let a = p.first, let b = kind == .volume && isFull ? p.dropLast().last : p.last { drawing.addChildNode(Self.rod(a, b, line)) }
    }
    private static func material(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        // Toujours visible, même quand la mesure passe derrière un meuble.
        m.readsFromDepthBuffer = false
        return m
    }
    static func ball(_ p: V3, _ c: UIColor) -> SCNNode {
        let g = SCNSphere(radius: 0.008)
        g.materials = [material(c)]
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(p.x, p.y, p.z)
        return n
    }
    static func rod(_ a: V3, _ b: V3, _ c: UIColor) -> SCNNode {
        let e = b - a, l = (e * e).sum().squareRoot(), g = SCNCylinder(radius: 0.002, height: l), n = SCNNode(geometry: g), m = (a + b) / 2
        g.materials = [material(c)]
        n.position = SCNVector3(m.x, m.y, m.z)
        // Un cylindre SceneKit est dressé selon y. Son sens n'importe pas : vers le haut, la rotation est toujours définie.
        if l > 1e-6 { let s = e.y < 0 ? -l : l; n.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: SIMD3(Float(e.x / s), Float(e.y / s), Float(e.z / s))) }
        return n
    }

    #if DEBUG
    /// Points inventés, pour les essais sur simulateur.
    func demonstrate() {
        guard isDemonstration, shots.isEmpty else { return }
        kind = .distance
        for x in [0.0, 2.43] { take(); for _ in 0..<Self.needed { receive(V3(x, 0, -1.5), camera: .zero) } }
        aim = .ready(1.5)
    }
    #endif
}

/// Image de profondeur du LiDAR, lisible seulement pendant `read`.
nonisolated struct DepthImage {
    let width: Int, height: Int, camera: DepthCamera
    private let depths: UnsafeRawPointer, levels: UnsafeRawPointer, depthRow: Int, levelRow: Int

    func depth(_ u: Int, _ v: Int) -> Double { Double(depths.load(fromByteOffset: v * depthRow + u * 4, as: Float32.self)) }
    /// De 0 à 2, comme `ARConfidenceLevel`.
    func confidence(_ u: Int, _ v: Int) -> Int { Int(levels.load(fromByteOffset: v * levelRow + u, as: UInt8.self)) }

    var metres: [Float] { (0..<height).flatMap { v in UnsafeRawBufferPointer(start: depths + v * depthRow, count: width * 4).bindMemory(to: Float32.self) } }
    var trust: [UInt8] { (0..<height).flatMap { v in UnsafeRawBufferPointer(start: levels + v * levelRow, count: width) } }

    static func read<T>(_ d: ARDepthData?, _ c: ARCamera, _ body: (DepthImage) -> T?) -> T? {
        guard let d, let sure = d.confidenceMap else { return nil }
        let map = d.depthMap, w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32, CVPixelBufferGetWidth(sure) == w, CVPixelBufferGetHeight(sure) == h, w > 8, h > 8 else { return nil }
        CVPixelBufferLockBaseAddress(map, .readOnly); CVPixelBufferLockBaseAddress(sure, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly); CVPixelBufferUnlockBaseAddress(sure, .readOnly) }
        guard let depths = CVPixelBufferGetBaseAddress(map), let levels = CVPixelBufferGetBaseAddress(sure) else { return nil }
        // Les réglages de l'objectif valent pour la photo : ils se ramènent à la taille de l'image de profondeur.
        let size = c.imageResolution, k = c.intrinsics, sx = Double(w) / size.width, sy = Double(h) / size.height
        let camera = DepthCamera(fx: Double(k.columns.0.x) * sx, fy: Double(k.columns.1.y) * sy, cx: Double(k.columns.2.x) * sx, cy: Double(k.columns.2.y) * sy, pose: Pose(c.transform))
        return body(DepthImage(width: w, height: h, camera: camera, depths: depths, levels: levels, depthRow: CVPixelBufferGetBytesPerRow(map), levelRow: CVPixelBufferGetBytesPerRow(sure)))
    }
}
extension Keyframe {
    /// Vide si ARKit ne donne pas de profondeur à cet instant.
    nonisolated init?(_ f: ARFrame) {
        guard let k = DepthImage.read(f.sceneDepth, f.camera, { d in Keyframe(time: f.timestamp, camera: d.camera, width: d.width, height: d.height, depth: d.depth, confidence: d.confidence) }) else { return nil }
        self = k
    }
}
