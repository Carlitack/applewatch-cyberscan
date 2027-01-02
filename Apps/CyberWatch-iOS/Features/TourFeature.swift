import CyberDesign
import SceneKit
import Survey
import SwiftUI

/// Visite en photos à 360° : on regarde tout autour de soi, et on passe d'un endroit à l'autre.
@Observable
final class TourModel: Walker {
    enum Stage: Equatable { case opening, waiting, making(Int, Int), ready, empty, failed(String) }
    private(set) var state = Stage.opening
    private(set) var tour: Tour?
    private(set) var here = 0
    @ObservationIgnored let view = SCNView()
    @ObservationIgnored private let camera = SCNNode()
    @ObservationIgnored private var ball: SCNNode?
    @ObservationIgnored private var marks: [(index: Int, node: SCNNode)] = []
    @ObservationIgnored private var dragged = CGSize.zero
    @ObservationIgnored private var pinched = 1.0
    @ObservationIgnored private(set) var yaw: Float = 0
    @ObservationIgnored private(set) var pitch: Float = 0
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private var picture: (Int) -> URL? = { _ in nil }
    nonisolated static let width = 6144

    // MARK: Ouverture

    /// Une fois faite, la visite est gardée avec le scan. `width` : plus petite pour les essais.
    func open(_ survey: SurveyModel, _ c: Capture, width: Int = TourModel.width) async {
        // Le scan se redresse peut-être encore : ses photos changeraient de place juste après.
        while survey.improving != nil { state = .waiting; do { try await Task.sleep(for: .seconds(1)) } catch { return } }
        let archive = survey.archive, id = c.id, shape = survey.capture(id)?.shape ?? c.shape
        picture = { archive.panorama(id, shape, $0) }
        if let t = await Task.detached(priority: .userInitiated, operation: { archive.tour(id, shape) }).value { return await show(t) }
        state = .making(0, 0)
        let (steps, report) = AsyncStream.makeStream(of: (Int, Int).self)
        let work = Task.detached(priority: .userInitiated) { () throws -> Tour? in
            defer { report.finish() }
            return try Self.make(archive, id, shape, width: width) { report.yield(($0, $1)) }
        }
        await withTaskCancellationHandler {
            for await (i, n) in steps { state = .making(i, n) }
        } onCancel: { work.cancel() }
        do {
            if let t = try await work.value { await show(t) } else { state = .empty }
        } catch is CancellationError {} catch { state = .failed(error.localizedDescription) }
    }
    nonisolated private static func make(_ archive: SurveyArchive, _ id: UUID, _ shape: Capture.Shape, width: Int, step: (Int, Int) -> Void) throws -> Tour? {
        let views = archive.viewpoints(id, shape)
        guard !views.isEmpty else { return nil }
        let skin = try archive.loadSkin(id, shape), sights = Panorama.Sights(views, skin: skin), found = Panorama.stations(sights)
        var kept: [Station] = []
        for (i, s) in found.enumerated() {
            try Task.checkCancellation()
            step(i + 1, found.count)
            try autoreleasepool {
                guard let rgb = Panorama.assemble(s, sights, width: width, picture: { i in autoreleasepool { Pixels.read(archive.photo(id, i)) } }), let d = Pixels.jpeg(rgb, width, width / 2) else { return }
                try archive.save(panorama: d, id, shape, kept.count)
                kept.append(s)
            }
        }
        guard !kept.isEmpty else { return nil }
        let t = Tour(floor: Panorama.floor(skin), mark: Tour.mark(views), stations: kept)
        try archive.save(t, for: id, shape)
        return t
    }
    private func show(_ t: Tour) async {
        guard let image = await load(0) else { state = .failed("L'image de la visite est illisible."); return }
        tour = t; here = 0
        yaw = t.stations[0].yaw; pitch = 0
        let scene = SCNScene(), lens = SCNCamera()
        lens.zNear = 0.01; lens.zFar = 100; lens.fieldOfView = 80; lens.projectionDirection = .vertical
        camera.camera = lens
        scene.rootNode.addChildNode(camera)
        scene.background.contents = UIColor.black
        view.scene = scene; view.pointOfView = camera; view.backgroundColor = .black; view.allowsCameraControl = false
        ball = Self.sphere(image)
        ball.map(scene.rootNode.addChildNode)
        mark(); aim(over: 0)
        state = .ready
    }
    private func load(_ i: Int) async -> UIImage? {
        guard let u = picture(i), let raw = UIImage(contentsOfFile: u.path) else { return nil }
        return await raw.byPreparingForDisplay()
    }
    /// Sphère vue du dedans. L'image fait un tour complet, son milieu vers -Z.
    private static func sphere(_ image: UIImage) -> SCNNode {
        let across = 96, down = 48
        var at: [SCNVector3] = [], uv: [CGPoint] = [], faces: [Int32] = []
        for j in 0...down { for i in 0...across {
            let u: Double = Double(i) / Double(across), v: Double = Double(j) / Double(down), lo: Double = (u - 0.5) * 2 * Double.pi, la: Double = (0.5 - v) * Double.pi
            let x: Double = sin(lo) * cos(la), z: Double = -cos(lo) * cos(la)
            at.append(SCNVector3(x, sin(la), z)); uv.append(CGPoint(x: u, y: v))
        } }
        for j in 0..<down { for i in 0..<across {
            let a = Int32(j * (across + 1) + i), b = a + Int32(across + 1)
            faces += [a, b, a + 1, a + 1, b, b + 1]
        } }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: at), SCNGeometrySource(textureCoordinates: uv)], elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)]), m = SCNMaterial()
        m.lightingModel = .constant; m.isDoubleSided = true; m.writesToDepthBuffer = false; m.readsFromDepthBuffer = false
        m.diffuse.contents = image; m.diffuse.mipFilter = .linear; m.diffuse.maxAnisotropy = 4
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.simdScale = SIMD3(repeating: 20)
        return n
    }
    /// Un rond blanc au sol pour chaque endroit voisin.
    private func mark() {
        marks.forEach { $0.node.removeFromParentNode() }
        marks = []
        guard let t = tour else { return }
        let c: V3 = t.stations[here].center
        for (i, s) in t.stations.enumerated() where i != here {
            let d: V3 = s.center - c, far: Double = d.x * d.x + d.z * d.z
            guard far < 36 else { continue }
            let ring = SCNTorus(ringRadius: 0.2, pipeRadius: 0.018), disc = SCNCylinder(radius: 0.15, height: 0.004), n = SCNNode()
            for (g, a) in [(ring as SCNGeometry, 0.95), (disc as SCNGeometry, 0.45)] {
                let m = SCNMaterial()
                m.lightingModel = .constant; m.diffuse.contents = UIColor.white; m.transparency = a; m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
                g.materials = [m]
                let part = SCNNode(geometry: g)
                part.renderingOrder = 10
                n.addChildNode(part)
            }
            n.simdPosition = SIMD3(Float(d.x), Float(min(-0.6, t.floor - c.y)), Float(d.z))
            view.scene?.rootNode.addChildNode(n)
            marks.append((i, n))
        }
    }
    private func aim(over seconds: Double) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = seconds
        camera.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
        SCNTransaction.commit()
    }

    // MARK: Gestes

    func drag(_ t: CGSize, in size: CGSize) {
        guard size.height > 0 else { return }
        let k = Float(camera.camera?.fieldOfView ?? 80) * .pi / 180 / Float(size.height)
        yaw += Float(t.width - dragged.width) * k
        pitch = max(-1.5, min(1.5, pitch + Float(t.height - dragged.height) * k))
        dragged = t
        aim(over: 0)
    }
    func lift() { dragged = .zero }
    func pinch(_ k: Double) {
        guard let lens = camera.camera, k > 0 else { return }
        lens.fieldOfView = max(30, min(95, lens.fieldOfView * pinched / k))
        pinched = k
    }
    func unpinch() { pinched = 1 }
    /// Un rond touché, ou l'endroit le plus proche dans cette direction.
    func touch(_ p: CGPoint) {
        guard let t = tour else { return }
        let a = view.unprojectPoint(SCNVector3(p.x, p.y, 0)), b = view.unprojectPoint(SCNVector3(p.x, p.y, 1)), d = simd_normalize(SIMD3(b.x - a.x, b.y - a.y, b.z - a.z))
        let aimed = marks.map { (index: $0.index, off: simd_dot(simd_normalize($0.node.simdPosition), d)) }.max { $0.off < $1.off }
        if let aimed, aimed.off > 0.985 { return go(aimed.index) }
        if let n = t.next(from: here, towards: V3(Double(d.x), 0, Double(d.z))) { go(n) }
    }
    func advance() { if let n = tour?.next(from: here, towards: V3(Double(-sin(yaw)), 0, Double(-cos(yaw)))) { go(n) } }
    func turn(left: Float) { yaw += left; aim(over: 0.3) }
    func stop() {}
    func step(_ k: Int) {
        guard let n = tour?.stations.count, n > 1 else { return }
        go((here + k + n) % n)
    }
    func go(_ i: Int) {
        guard let t = tour, !isMoving, i != here, t.stations.indices.contains(i) else { return }
        isMoving = true
        Task {
            defer { isMoving = false }
            guard let image = await load(i), let old = ball, let root = view.scene?.rootNode else { return }
            let w = t.stations[i].center - t.stations[here].center, d = SIMD3(Float(w.x), Float(w.y), Float(w.z)), fresh = Self.sphere(image)
            marks.forEach { $0.node.removeFromParentNode() }
            marks = []
            // On avance dans l'ancienne image pendant que la nouvelle apparaît derrière elle.
            old.simdScale = SIMD3(repeating: max(3, simd_length(d) * 1.8)); old.renderingOrder = 1
            fresh.simdPosition = d
            root.addChildNode(fresh)
            let seconds = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.7
            SCNTransaction.begin()
            SCNTransaction.animationDuration = seconds
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            camera.simdPosition = d
            old.opacity = 0
            SCNTransaction.commit()
            try? await Task.sleep(for: .seconds(seconds + 0.05))
            old.removeFromParentNode()
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0
            fresh.simdPosition = .zero; camera.simdPosition = .zero
            SCNTransaction.commit()
            ball = fresh; here = i
            mark()
        }
    }
}

/// Onglet « Visite » d'un scan.
struct TourView: View {
    @Environment(AppModel.self) private var app
    let capture: Capture, leave: () -> Void, complete: () -> Void
    @State private var model = TourModel()

    private var canAdd: Bool { capture.voxel >= 0.008 && app.survey.archive.canExtend(capture.id) }
    var body: some View {
        ZStack {
            switch model.state {
            case .ready:
                Color.black.ignoresSafeArea()
                Hosted(view: model.view).overlay { WalkPad(model: model).simultaneousGesture(MagnifyGesture().onChanged { model.pinch($0.magnification) }.onEnded { _ in model.unpinch() }) }.ignoresSafeArea(edges: .horizontal)
            case .opening: ProgressView("Ouverture de la visite…")
            case .waiting: ProgressView("Le scan finit de s'améliorer…")
            case .making(let i, let n):
                VStack(spacing: 14) {
                    ProgressView(value: n > 0 ? Double(i - 1) / Double(n) : 0).frame(width: 220)
                    Text(n > 0 ? "Assemblage des photos : endroit \(i) sur \(n)" : "Choix des meilleurs endroits…").font(.headline)
                    Text("Une seule fois. La visite s'ouvrira ensuite tout de suite.").font(.caption).foregroundStyle(CW.secondary)
                }.padding()
            case .empty:
                ContentUnavailableView {
                    Label("Pas encore de visite", systemImage: "pano")
                } description: { Text("Il faut des photos. Pendant un scan, touchez « Photo 360° » au milieu de chaque pièce.") } actions: { if canAdd { Button("Ajouter une photo 360°", systemImage: "pano", action: complete).buttonStyle(.borderedProminent) } }
            case .failed(let p): ContentUnavailableView("Visite impossible", systemImage: "exclamationmark.triangle", description: Text(p))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(CW.background)
        .safeAreaInset(edge: .bottom) { if model.state == .ready, let t = model.tour { panel(t) } }
        .navigationTitle(capture.name).navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
        .task { await model.open(app.survey, capture) }
    }
    private func panel(_ t: Tour) -> some View {
        let s = t.stations[model.here]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(t.stations.count > 1 ? "Endroit \(model.here + 1) sur \(t.stations.count)" : "Un seul endroit").font(.headline)
                Spacer()
                Text("\(Int((s.share * 100).rounded())) % en photo").font(.subheadline.monospacedDigit()).foregroundStyle(s.share < 0.8 ? CW.orange : CW.secondary)
            }
            Text(t.stations.count > 1 ? "Glissez pour regarder, pincez pour zoomer. Touchez un rond blanc pour y aller." : "Glissez pour regarder, pincez pour zoomer.").font(.callout).foregroundStyle(CW.secondary)
            if s.share < 0.8, canAdd {
                Button(action: complete) { Label("Ce qui est flou n'a pas été photographié. Ajouter une photo 360°", systemImage: "pano").font(.callout).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(.bordered)
            }
            HStack(spacing: 12) {
                if t.stations.count > 1 {
                    button("Endroit précédent", "chevron.left") { model.step(-1) }
                    button("Avancer", "arrow.up") { model.advance() }
                    button("Endroit suivant", "chevron.right") { model.step(1) }
                }
                Spacer()
                Button("Quitter", action: leave).buttonStyle(.bordered).controlSize(.large).fixedSize().accessibilityLabel("Quitter la visite")
            }
        }.padding().background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 28, height: 28) }.buttonStyle(.bordered).controlSize(.large).accessibilityLabel(title)
    }
}
