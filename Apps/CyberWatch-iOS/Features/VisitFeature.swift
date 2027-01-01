import CyberDesign
import ImageIO
import SceneKit
import Survey
import SwiftUI

/// Visite avec les vraies photos : chacune se regarde d'où elle a été prise. Entre deux, on glisse à travers le scan.
@Observable
final class VisitModel {
    private(set) var isOn = false
    private(set) var isPreparing = false
    private(set) var visit: Visit?
    /// Vrai quand le doigt mesure au lieu d'aller vers l'endroit touché.
    var isMeasuring = false
    var problem: String?
    @ObservationIgnored private var photo: (Int) -> URL = { _ in URL(filePath: "/") }
    @ObservationIgnored private var skin: Skin?
    @ObservationIgnored private weak var view: SCNView?
    @ObservationIgnored private let camera = SCNNode()
    @ObservationIgnored private var outside: SCNNode?
    @ObservationIgnored private var sheet: SCNNode?
    @ObservationIgnored private var moving: Task<Void, Never>?
    private static let glide = 0.7

    func start(in v: SCNView, _ s: Skin, _ views: [Viewpoint], photo: @escaping (Int) -> URL) async {
        guard !isOn, !isPreparing else { return }
        let b = s.bounds, m = (b.min + b.max) / 2
        guard let found = Visit(views, middle: V3(Double(m.x), Double(m.y), Double(m.z))) else { problem = "Ce scan n'a pas gardé ses photos."; return }
        isPreparing = true
        defer { isPreparing = false }
        self.photo = photo
        guard let i = await picture(found.at) else { problem = "Les photos de ce scan sont illisibles."; return }
        skin = s; view = v; visit = found; outside = v.pointOfView; isMeasuring = false
        let lens = SCNCamera()
        lens.zNear = 0.03; lens.zFar = 200
        camera.camera = lens
        v.scene?.rootNode.addChildNode(camera)
        v.allowsCameraControl = false
        v.pointOfView = camera
        place(over: 0); hang(i, over: 0)
        isOn = true
    }
    func stop() {
        moving?.cancel(); moving = nil
        view?.pointOfView = outside
        view?.allowsCameraControl = true
        camera.removeFromParentNode(); sheet?.removeFromParentNode()
        sheet = nil; visit = nil; skin = nil; outside = nil; isOn = false; isMeasuring = false
    }

    func turn(isLeft: Bool) { go(to: visit?.beside(isLeft: isLeft)) }
    func advance() { go(to: visit?.ahead) }
    /// Va vers la photo qui montre le mieux l'endroit touché.
    func touch(_ p: CGPoint) {
        guard let view, let skin, let visit else { return }
        let a = view.unprojectPoint(SCNVector3(p.x, p.y, 0)), b = view.unprojectPoint(SCNVector3(p.x, p.y, 1)), o = F3(a.x, a.y, a.z)
        guard let h = skin.hit(from: o, towards: F3(b.x, b.y, b.z) - o) else { return }
        go(to: visit.best(showing: V3(Double(h.x), Double(h.y), Double(h.z))) { eye in
            let e = F3(Float(eye.x), Float(eye.y), Float(eye.z)), d = h - e
            guard let q = skin.hit(from: e, towards: d) else { return true }
            let gap = q - h
            return (gap * gap).sum() < 0.04
        })
    }
    private func go(to i: Int?) {
        guard let i, isOn else { return }
        moving?.cancel()
        moving = Task {
            let image = await picture(i)
            guard !Task.isCancelled, isOn, let image else { return }
            visit?.go(to: i)
            place(over: Self.glide); hang(image, over: Self.glide)
        }
    }

    /// L'image décodée hors de l'écran, pour que le glissement ne saccade pas.
    private func picture(_ i: Int) async -> UIImage? {
        let u = photo(i)
        return await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: u.path)?.preparingForDisplay() }.value
    }
    private func f(_ v: V3) -> F3 { F3(Float(v.x), Float(v.y), Float(v.z)) }
    private func place(over seconds: Double) {
        guard let visit, let view else { return }
        let c = visit.view.camera, up = f(visit.up(visit.at)), back = f(c.pose.z), right = simd_cross(up, back), isUpright = visit.isUpright(visit.at)
        // La photo couvre tout l'écran : ce qui dépasse est coupé, rien ne reste vide.
        let wide = isUpright ? c.cy / c.fy : c.cx / c.fx, tall = isUpright ? c.cx / c.fx : c.cy / c.fy
        let ratio = view.bounds.height > 0 ? Double(view.bounds.width / view.bounds.height) : 0.7
        SCNTransaction.begin()
        SCNTransaction.animationDuration = seconds
        camera.simdPosition = f(c.pose.center)
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: (right, up, back)))
        camera.camera?.fieldOfView = CGFloat(atan(min(tall, wide / ratio) * 0.97) * 360 / .pi)
        SCNTransaction.commit()
    }
    /// Pose la photo devant l'endroit où elle a été prise, à la distance de ce qu'elle montre.
    private func hang(_ image: UIImage, over seconds: Double) {
        guard let visit, let scene = view?.scene else { return }
        let v = visit.view, c = v.camera, eye = f(c.pose.center), ahead = f(visit.gaze(visit.at))
        let far = skin?.hit(from: eye, towards: ahead * 20).map { q in max(0.8, min(4, simd_length(q - eye))) } ?? 2
        let g = SCNPlane(width: CGFloat(Double(v.width) / c.fx) * CGFloat(far), height: CGFloat(Double(v.height) / c.fy) * CGFloat(far)), m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.diffuse.mipFilter = .linear
        m.isDoubleSided = false
        // Par-dessus le scan ; les mesures et les notes restent devant.
        m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
        g.materials = [m]
        let n = SCNNode(geometry: g), x = Float((Double(v.width) / 2 - c.cx) / c.fx) * far, y = Float((c.cy - Double(v.height) / 2) / c.fy) * far
        n.simdOrientation = simd_quatf(simd_float3x3(columns: (f(c.pose.x), f(c.pose.y), f(c.pose.z))))
        n.simdPosition = eye + ahead * far + f(c.pose.x) * x + f(c.pose.y) * y
        n.renderingOrder = 20
        n.opacity = seconds > 0 ? 0 : 1
        scene.rootNode.addChildNode(n)
        let old = sheet
        sheet = n
        // L'ancienne s'efface au départ, la nouvelle arrive à la fin : entre les deux, c'est le scan qu'on traverse.
        old?.runAction(.sequence([.fadeOut(duration: seconds * 0.45), .removeFromParentNode()]))
        if seconds > 0 { n.runAction(.sequence([.wait(duration: seconds * 0.55), .fadeIn(duration: seconds * 0.45)])) }
    }
}

struct VisitPad: View {
    let model: VisitModel, measure: (CGPoint) -> Void
    var body: some View {
        Color.clear.contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 24).onEnded { g in
                // L'image suit le doigt : glisser vers la droite montre ce qui est à gauche.
                if abs(g.translation.width) > abs(g.translation.height) { model.turn(isLeft: g.translation.width > 0) } else if g.translation.height > 0 { model.advance() }
            })
            .simultaneousGesture(SpatialTapGesture().onEnded { if model.isMeasuring { measure($0.location) } else { model.touch($0.location) } })
            .accessibilityElement().accessibilityLabel("Visite en photos").accessibilityHint("Les boutons du bas avancent et tournent.")
    }
}

struct VisitPanel: View {
    @Bindable var model: VisitModel
    let scene: SkinScene
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.isMeasuring, let m = scene.measure {
                HStack(alignment: .firstTextBaseline) {
                    Text(m.text).font(.title.monospacedDigit().bold()).foregroundStyle(CW.ink)
                    Text(m.marginText).font(.subheadline).foregroundStyle(CW.secondary)
                    Spacer()
                    Button("Effacer") { scene.clear() }
                }
            } else { Text(model.isMeasuring ? scene.hint : "Touchez un endroit pour le voir de plus près.").font(.callout).foregroundStyle(CW.secondary) }
            HStack(spacing: 10) {
                button("Tourner à gauche", "arrow.turn.up.left") { model.turn(isLeft: true) }
                button("Avancer", "arrow.up") { model.advance() }
                button("Tourner à droite", "arrow.turn.up.right") { model.turn(isLeft: false) }
                Toggle(isOn: $model.isMeasuring) { Image(systemName: "ruler").frame(width: 28, height: 28) }.toggleStyle(.button).controlSize(.large).accessibilityLabel("Mesurer")
                Spacer(minLength: 0)
                Button("Quitter") { scene.clear(); model.stop() }.buttonStyle(.bordered).controlSize(.large).fixedSize().accessibilityLabel("Quitter la visite")
            }
        }.padding().background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 28, height: 28) }.buttonStyle(.bordered).controlSize(.large).accessibilityLabel(title)
    }
}
