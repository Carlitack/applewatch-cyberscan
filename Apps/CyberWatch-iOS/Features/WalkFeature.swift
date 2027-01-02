import CyberDesign
import SceneKit
import Survey
import SwiftUI

/// Ce que commandent le doigt et les boutons d'une visite à pied.
@MainActor
protocol Walker: AnyObject {
    func drag(_ t: CGSize, in size: CGSize)
    func release()
    func touch(_ p: CGPoint)
    func advance()
    func turn(left: Float)
    func stop()
}

/// Visite à hauteur d'yeux d'un scan ou d'un plan.
@Observable
final class WalkModel: Walker {
    private(set) var isWalking = false
    private(set) var isPreparing = false
    var problem: String?
    private(set) var walk: Walk?
    @ObservationIgnored private var ground: Ground?
    @ObservationIgnored private var skin: Skin?
    @ObservationIgnored private weak var view: SCNView?
    @ObservationIgnored private let camera = SCNNode()
    @ObservationIgnored private var outside: SCNNode?
    @ObservationIgnored private var dragged = CGSize.zero

    /// Se place dans la surface montrée par la vue. `near` : endroit choisi, sinon le milieu du plus grand espace libre.
    func start(in v: SCNView, _ s: Skin, near spot: F3? = nil) async {
        guard !isPreparing, !isWalking else { return }
        isPreparing = true
        defer { isPreparing = false }
        let found = await Task.detached(priority: .userInitiated) { Ground(s).map { g in (g, Walk(on: g, near: spot)) } }.value
        guard let (g, w) = found else { problem = "Pas assez de sol relevé pour marcher ici. Complétez le scan en visant le sol."; return }
        ground = g; skin = s; view = v; walk = w; outside = v.pointOfView
        let lens = SCNCamera()
        lens.zNear = 0.05; lens.zFar = 200; lens.fieldOfView = 75
        camera.camera = lens
        v.scene?.rootNode.addChildNode(camera)
        v.allowsCameraControl = false
        v.pointOfView = camera
        place(over: 0)
        isWalking = true
    }
    func stop() {
        view?.pointOfView = outside
        view?.allowsCameraControl = true
        camera.removeFromParentNode()
        walk = nil; ground = nil; skin = nil; outside = nil; isWalking = false
    }
    private func place(over seconds: Double) {
        guard let w = walk else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = seconds
        camera.simdPosition = w.eye
        camera.simdOrientation = simd_quatf(angle: w.yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: w.pitch, axis: SIMD3(1, 0, 0))
        SCNTransaction.commit()
    }

    /// L'image suit le doigt.
    func drag(_ t: CGSize, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        walk?.look(left: Float((t.width - dragged.width) / size.width) * 1.1, up: Float((t.height - dragged.height) / size.height) * 1.5)
        dragged = t
        place(over: 0)
    }
    func release() { dragged = .zero }
    /// Va vers l'endroit touché.
    func touch(_ p: CGPoint) {
        guard let view, let skin else { return }
        let a = view.unprojectPoint(SCNVector3(p.x, p.y, 0)), b = view.unprojectPoint(SCNVector3(p.x, p.y, 1)), o = F3(a.x, a.y, a.z)
        guard let h = skin.hit(from: o, towards: F3(b.x, b.y, b.z) - o) else { return }
        guard let g = ground, let far = walk?.visit(h, on: g) else { return }
        glide(far)
    }
    func advance() {
        guard let w = walk, let g = ground, let far = walk?.go(to: w.feet + F3(-sin(w.yaw), 0, -cos(w.yaw)), on: g) else { return }
        glide(far)
    }
    func turn(left: Float) {
        walk?.look(left: left, up: 0)
        place(over: 0.3)
    }
    func jump(to p: F3) {
        guard let g = ground else { return }
        walk = Walk(on: g, near: p)
        place(over: 0)
    }
    private func glide(_ far: Float) { place(over: min(1.4, 0.3 + Double(far) * 0.3)) }
}

/// Par-dessus la vue 3D : un doigt pour regarder, une touche pour avancer.
struct WalkPad: View {
    let model: any Walker
    var body: some View {
        GeometryReader { g in
            Color.clear.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 6).onChanged { model.drag($0.translation, in: g.size) }.onEnded { _ in model.release() })
                .simultaneousGesture(SpatialTapGesture().onEnded { model.touch($0.location) })
        }
        .accessibilityElement().accessibilityLabel("Visite à pied").accessibilityHint("Les boutons du bas avancent et tournent.")
    }
}

struct WalkPanel: View {
    let model: any Walker
    var leave: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Glissez pour regarder. Touchez le sol pour y aller.").font(.callout).foregroundStyle(CW.secondary)
            HStack(spacing: 12) {
                button("Tourner à gauche", "arrow.turn.up.left") { model.turn(left: .pi / 6) }
                button("Avancer d'un pas", "arrow.up") { model.advance() }
                button("Tourner à droite", "arrow.turn.up.right") { model.turn(left: -.pi / 6) }
                Spacer()
                Button("Quitter") { model.stop(); leave() }.buttonStyle(.bordered).controlSize(.large).fixedSize().accessibilityLabel("Quitter la visite")
            }
        }.padding().background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 28, height: 28) }.buttonStyle(.bordered).controlSize(.large).buttonRepeatBehavior(.enabled).accessibilityLabel(title)
    }
}

/// Plan coté, visité de l'intérieur.
struct PlanWalkView: View {
    @Environment(\.dismiss) private var dismiss
    let plan: FloorPlan, storey: Int
    @State private var model = WalkModel()
    @State private var view = SCNView()

    private var here: FloorPlan.Room? { model.walk.flatMap { plan.room(at: $0.feet) } }
    var body: some View {
        ZStack {
            CW.background.ignoresSafeArea()
            Hosted(view: view).overlay { if model.isWalking { WalkPad(model: model) } }.ignoresSafeArea(edges: .horizontal)
            if let p = model.problem { ContentUnavailableView("Visite impossible", systemImage: "figure.walk", description: Text(p)) } else if !model.isWalking { ProgressView() }
        }
        .safeAreaInset(edge: .bottom) { if model.isWalking { WalkPanel(model: model) } }
        .navigationTitle(here?.name ?? "Visite").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            if plan.rooms.count > 1 { ToolbarItem(placement: .primaryAction) { Menu("Aller dans") { ForEach(plan.rooms) { r in Button(r.name) { model.jump(to: plan.middle(of: r)) } } } } }
        }
        .task { await open() }
        // « Quitter la visite » ferme l'écran.
        .onChange(of: model.isWalking) { _, on in if !on { dismiss() } }
    }
    private func open() async {
        let p = plan
        let house = await Task.detached(priority: .userInitiated) { Dollhouse(p, storey: nil) }.value, scene = HouseModel.scene()
        await HouseLook.prepare(house.matters)
        // Portes ouvertes : on passe d'une pièce à l'autre.
        for piece in house.pieces where piece.layer != .leaves { scene.rootNode.addChildNode(HouseModel.node(piece, isInside: true)) }
        HouseModel.brighten(scene)
        view.scene = scene
        view.backgroundColor = UIColor(red: 0.8, green: 0.88, blue: 0.95, alpha: 1)
        view.antialiasingMode = .multisampling4X
        await model.start(in: view, Skin(walking: plan), near: plan.rooms.filter { $0.storey == storey }.max { $0.area < $1.area }.map { plan.middle(of: $0) })
    }
}
