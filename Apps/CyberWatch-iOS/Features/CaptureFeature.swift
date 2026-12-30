import CyberDesign
import SceneKit
import Survey
import SwiftUI

// MARK: Scan en cours

struct FreeScanView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: FreeScanModel
    @State private var isLeaving = false
    init(survey: SurveyModel) { _model = State(initialValue: FreeScanModel(survey)) }

    var body: some View {
        if let id = model.finished { CaptureView(id: id) }
        else if FreeScanModel.isSupported || model.isDemonstration { camera }
        else { NoLiDAR(what: "Le scan 3D") }
    }
    private var camera: some View {
        @Bindable var model = model
        return ZStack {
            Color.black.ignoresSafeArea()
            Hosted(view: model.view).ignoresSafeArea()
            TopShade()
            VStack {
                AdviceBanner(text: model.advice?.text, isUrgent: model.advice?.isUrgent ?? false)
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
                    controls($model.fineness)
                }.padding().overCamera(.rect(cornerRadius: 22)).padding()
            }.animation(.snappy, value: model.advice?.text)
        }
        .navigationTitle("Scan 3D").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
        // Un retour par mégarde perdrait le scan.
        .navigationBarBackButtonHidden(model.hasStarted)
        .toolbar { if model.hasStarted, model.phase == .scanning || model.phase == .paused { ToolbarItem(placement: .topBarLeading) { Button("Abandonner") { model.pause(); isLeaving = true } } } }
        .confirmationDialog("Abandonner ce scan ? Il ne sera pas gardé.", isPresented: $isLeaving, titleVisibility: .visible) { Button("Abandonner le scan", role: .destructive) { dismiss() } }
        .task { await model.appear() }
        .onDisappear { model.disappear() }
        .sensoryFeedback(.warning, trigger: model.advice?.text) { _, new in new != nil && model.advice?.isUrgent == true }
    }
    @ViewBuilder private func controls(_ fineness: Binding<FreeScanModel.Fineness>) -> some View {
        switch model.phase {
        case .ready:
            Picker("Taille", selection: fineness) { ForEach(FreeScanModel.Fineness.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            Text(model.fineness.advice).font(.callout).foregroundStyle(CW.secondary)
            main("Commencer", "viewfinder") { Task { await model.start() } }
        case .scanning:
            progress
            Text("Vert : bien relevé. Orange : à revoir de plus près. Sans couleur : pas encore vu.").font(.caption).foregroundStyle(CW.secondary)
            HStack {
                side("Pause", "pause.fill") { model.pause() }
                main("Terminer", "checkmark") { Task { await model.finish() } }
            }
        case .paused:
            progress
            HStack {
                side("Reprendre", "play.fill") { Task { await model.start() } }
                main("Terminer", "checkmark") { Task { await model.finish() } }
            }
        case .working(let what):
            HStack(spacing: 12) { ProgressView(); Text("\(what)…").font(.headline) }.frame(maxWidth: .infinity).padding(.vertical, 8)
        }
    }
    private var progress: some View {
        HStack {
            Text("\(Units.squareMetres(model.area)) relevés").font(.headline).contentTransition(.numericText())
            Spacer()
            Text(Duration.seconds(model.elapsed), format: .time(pattern: .minuteSecond)).monospacedDigit().foregroundStyle(CW.secondary)
        }
    }
    private func main(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).foregroundStyle(.black)
    }
    private func side(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
    }
}

// MARK: Scan gardé

extension Capture {
    /// Largeur × profondeur × hauteur, la plus grande des deux premières d'abord.
    var dimensions: String { "\(Units.number(max(size.x, size.z), 2)) × \(Units.number(min(size.x, size.z), 2)) × \(Units.metres(size.y))" }
}

struct CaptureRow: View {
    let capture: Capture, thumbnail: URL
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let i = UIImage(contentsOfFile: thumbnail.path) { Image(uiImage: i).resizable().scaledToFill() }
                else { Image(systemName: "cube.transparent").font(.title).foregroundStyle(CW.green) }
            }.frame(width: 76, height: 76).background(CW.background).clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(capture.name).font(.headline).lineLimit(2)
                Text(capture.dimensions).font(.subheadline.monospacedDigit()).foregroundStyle(CW.green)
                Text(capture.createdAt.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(CW.secondary)
            }
        }
    }
}

struct CaptureView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var scene = SkinScene()
    @State private var name = ""
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var isKeeping = false
    @State private var file: ExportFile?
    @State private var isExporting = false

    var body: some View {
        if let c = app.survey.capture(id) { content(c) } else { ContentUnavailableView("Scan supprimé", systemImage: "cube.transparent").background(CW.background) }
    }
    private func content(_ c: Capture) -> some View {
        ZStack {
            CW.background.ignoresSafeArea()
            if scene.isReady { Hosted(view: scene.view).ignoresSafeArea(edges: .horizontal).gesture(SpatialTapGesture().onEnded { scene.touch($0.location) }) }
            else if let p = scene.problem { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(p)) }
            else { ProgressView("Ouverture du scan…") }
        }
        .safeAreaInset(edge: .bottom) { if scene.isReady { panel(c) } }
        .navigationTitle(c.name).navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
        .toolbar {
            Menu {
                Section("En mètres, prêt pour un ordinateur") { ForEach(Skin.Format.allCases) { f in Button { export(c, f) } label: { Text(f.title); Text(f.detail) } } }
            } label: { if isExporting { ProgressView() } else { Label("Partager", systemImage: "square.and.arrow.up") } }.disabled(!scene.isReady || isExporting)
            Menu {
                Button("Renommer", systemImage: "pencil") { name = c.name; isRenaming = true }
                Button("Supprimer", systemImage: "trash", role: .destructive) { isDeleting = true }
            } label: { Label("Plus", systemImage: "ellipsis") }
        }
        .task { await scene.load(app.survey.archive, c) }
        .sheet(item: $file) { ShareSheet(file: $0) }
        .alert("Nom du scan", isPresented: $isRenaming) {
            TextField("Nom", text: $name)
            Button("Enregistrer") { app.survey.renameCapture(id, to: name) }
            Button("Annuler", role: .cancel) {}
        }
        .alert("Garder cette mesure", isPresented: $isKeeping) {
            TextField("Nom, par exemple Largeur du lit", text: $name)
            Button("Garder") { if let m = scene.measure { app.survey.keep(m, name: name); scene.clear() } }
            Button("Annuler", role: .cancel) {}
        }
        .confirmationDialog("Supprimer ce scan ? Il n'existe que sur cet iPhone.", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { app.survey.deleteCapture(id); dismiss() }
        }
    }
    private func panel(_ c: Capture) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                if let m = scene.measure {
                    Text(m.text).font(.title.monospacedDigit().bold()).foregroundStyle(CW.green)
                    Text(m.marginText).font(.subheadline).foregroundStyle(CW.secondary)
                    Spacer()
                    Button("Garder") { name = ""; isKeeping = true }
                    Button("Effacer") { scene.clear() }
                } else {
                    Text(c.dimensions).font(.headline.monospacedDigit()).foregroundStyle(CW.green)
                    Spacer()
                    Text(scene.points.isEmpty ? "Touchez deux points pour mesurer" : "Touchez le second point").font(.caption).foregroundStyle(CW.secondary)
                }
            }.frame(minHeight: 36)
            Picker("Aspect", selection: $scene.look) { ForEach(SkinScene.Look.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            HStack(spacing: 12) {
                Image(systemName: "scissors").foregroundStyle(CW.secondary).accessibilityHidden(true)
                Slider(value: $scene.cut, in: 0.02...1).accessibilityLabel("Hauteur de coupe")
                Text(scene.cut >= 1 ? "Entier" : Units.metres(c.size.y * scene.cut)).font(.caption.monospacedDigit()).foregroundStyle(CW.secondary).frame(width: 56, alignment: .trailing)
            }
        }.padding().background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    private func export(_ c: Capture, _ f: Skin.Format) {
        guard let skin = scene.skin else { return }
        isExporting = true
        Task {
            // Jusqu'à une centaine de mégaoctets : l'écran reste libre pendant la conversion.
            let d = await Task.detached(priority: .userInitiated) { skin.data(f) }.value
            file = app.survey.export("\(c.name).\(f.rawValue)", d)
            isExporting = false
        }
    }
}

/// Vue 3D d'un scan. Les faces vues de dos ne sont pas dessinées : de l'extérieur, une pièce s'ouvre comme une maison de poupée.
@Observable
final class SkinScene {
    enum Look: String, CaseIterable, Identifiable {
        case colours, relief, points
        var id: String { rawValue }
        var title: String { switch self { case .colours: "Couleurs"; case .relief: "Relief"; case .points: "Points" } }
    }
    var look = Look.colours { didSet { if look != oldValue { dress() } } }
    /// Part de la hauteur gardée, en partant du bas.
    var cut = 1.0 { didSet { slice() } }
    private(set) var points: [V3] = []
    private(set) var isReady = false
    private(set) var problem: String?
    @ObservationIgnored private(set) var skin: Skin?
    @ObservationIgnored private(set) lazy var view = SCNView()
    @ObservationIgnored private let body = SCNNode()
    @ObservationIgnored private let marks = SCNNode()
    @ObservationIgnored private var forms: [Look: SCNGeometry] = [:]
    @ObservationIgnored private var bounds: (min: F3, max: F3) = (.zero, .zero)
    @ObservationIgnored private var voxel = 0.01

    func load(_ archive: SurveyArchive, _ c: Capture) async {
        guard skin == nil else { return }
        do {
            let s = try await Task.detached(priority: .userInitiated) { try archive.loadSkin(c.id) }.value
            skin = s; voxel = c.voxel; bounds = s.bounds
            let (scene, camera, middle) = Self.stage(s, body)
            scene.rootNode.addChildNode(marks)
            view.backgroundColor = .clear
            view.allowsCameraControl = true
            view.autoenablesDefaultLighting = true
            view.antialiasingMode = .multisampling4X
            view.defaultCameraController.interactionMode = .orbitTurntable
            view.isAccessibilityElement = true
            view.accessibilityLabel = "Vue 3D du scan"
            view.scene = scene
            view.pointOfView = camera
            view.defaultCameraController.target = middle
            dress()
            isReady = true
        } catch { problem = error.localizedDescription }
    }

    // MARK: Mesure

    /// Deux points touchés donnent une longueur ; un troisième recommence.
    func touch(_ p: CGPoint) {
        guard let skin else { return }
        let a = view.unprojectPoint(SCNVector3(p.x, p.y, 0)), b = view.unprojectPoint(SCNVector3(p.x, p.y, 1))
        let o = F3(a.x, a.y, a.z), d = F3(b.x, b.y, b.z) - o
        guard let h = skin.hit(from: o, towards: d, below: height) else { return }
        if points.count == 2 { points = [] }
        points.append(V3(Double(h.x), Double(h.y), Double(h.z)))
        mark()
    }
    func clear() { points = []; mark() }
    /// Marge calée sur les scans comparés au laser : 5 cm sur un mur de 4 m, 9 fois sur 10, et au moins la finesse du scan.
    var measure: Measure? {
        guard points.count == 2 else { return nil }
        let e = points[1] - points[0], range = max(1.5, (e * e).sum().squareRoot() / 2)
        return Measure(.distance, points.map { Shot(position: $0, spread: voxel / 2, range: range) })
    }
    private func mark() {
        marks.childNodes.forEach { $0.removeFromParentNode() }
        let green = UIColor(CW.green)
        for p in points { marks.addChildNode(MeterModel.ball(p, green)) }
        if points.count == 2 { marks.addChildNode(MeterModel.rod(points[0], points[1], green)) }
    }

    // MARK: Aspect

    private var height: Float { cut >= 1 ? .greatestFiniteMagnitude : bounds.min.y + (bounds.max.y - bounds.min.y) * Float(cut) }
    private func dress() {
        guard let skin else { return }
        if forms[look] == nil { forms[look] = Self.form(skin, look) }
        body.geometry = forms[look]
        slice()
    }
    private func slice() { body.geometry?.firstMaterial?.setValue(NSNumber(value: height), forKey: "cut") }

    static func source(_ d: Data, _ s: SCNGeometrySource.Semantic, _ n: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: d, semantic: s, vectorCount: n, usesFloatComponents: true, componentsPerVector: s == .color ? 4 : 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
    }
    static func form(_ s: Skin, _ look: Look) -> SCNGeometry {
        let n = s.positions.count
        var sources = [source(s.positions.withUnsafeBytes { Data($0) }, .vertex, n)]
        if look == .relief { sources.append(source(s.normals.withUnsafeBytes { Data($0) }, .normal, n)) }
        else {
            // SceneKit attend des couleurs proportionnelles à la lumière, pas celles d'une image.
            let linear = (0..<256).map { i in let v = Float(i) / 255; return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
            sources.append(source(s.colours.map { SIMD4<Float>(linear[Int($0.x)], linear[Int($0.y)], linear[Int($0.z)], 1) }.withUnsafeBytes { Data($0) }, .color, n))
        }
        let e: SCNGeometryElement
        if look == .points {
            e = SCNGeometryElement(indices: (0..<UInt32(n)).map { $0 }, primitiveType: .point)
            e.pointSize = 0.01; e.minimumPointScreenSpaceRadius = 1; e.maximumPointScreenSpaceRadius = 6
        } else { e = SCNGeometryElement(data: s.triangles.withUnsafeBytes { Data($0) }, primitiveType: .triangles, primitiveCount: s.triangles.count / 3, bytesPerIndex: 4) }
        let g = SCNGeometry(sources: sources, elements: [e]), m = SCNMaterial()
        m.lightingModel = look == .relief ? .lambert : .constant
        m.diffuse.contents = look == .relief ? UIColor(white: 0.75, alpha: 1) : UIColor.white
        m.shaderModifiers = [.surface: """
        #pragma arguments
        float cut;
        #pragma body
        float4 place = scn_frame.inverseViewTransform * float4(_surface.position, 1.0);
        if (place.y > cut) { discard_fragment(); }
        """]
        m.setValue(NSNumber(value: Float.greatestFiniteMagnitude), forKey: "cut")
        g.materials = [m]
        return g
    }
    static func stage(_ s: Skin, _ body: SCNNode) -> (SCNScene, SCNNode, SCNVector3) {
        let scene = SCNScene(), b = s.bounds, m = (b.min + b.max) / 2, c = SCNVector3(m.x, m.y, m.z), r = max((b.max - b.min).max(), 0.1), camera = SCNNode()
        scene.rootNode.addChildNode(body)
        camera.camera = SCNCamera()
        camera.camera?.zNear = Double(r) * 0.01
        camera.camera?.zFar = Double(r) * 20
        camera.position = SCNVector3(m.x + r * 0.55, m.y + r * 1.1, m.z + r * 0.95)
        camera.look(at: c)
        scene.rootNode.addChildNode(camera)
        return (scene, camera, c)
    }
    static func image(_ s: Skin, side: CGFloat) -> UIImage {
        let (scene, camera, _) = stage(s, SCNNode(geometry: form(s, .colours))), r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        scene.background.contents = UIColor(CW.background)
        r.scene = scene
        r.pointOfView = camera
        return r.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }
    static func thumbnail(_ s: Skin) -> Data? { image(s, side: 320).jpegData(compressionQuality: 0.8) }
}
