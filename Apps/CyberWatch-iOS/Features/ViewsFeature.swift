import CyberDesign
import SceneKit
import Survey
import SwiftUI

/// Vues droites et coupes d'un scan, à l'échelle : façade, sol, élévation. Un centimètre sur la feuille vaut toujours la même longueur.
@Observable
final class ViewsModel {
    enum Face: String, CaseIterable, Identifiable {
        case top = "Dessus", front = "Face", right = "Droite", back = "Arrière", left = "Gauche"
        var id: String { rawValue }
        /// Axe du regard, et sens de l'axe qui va vers la droite sur la feuille.
        var axis: Int { switch self { case .top: 1; case .front, .back: 2; case .left, .right: 0 } }
        /// Direction du regard, puis haut de la feuille.
        var look: (way: SIMD3<Float>, up: SIMD3<Float>) {
            switch self {
            case .top: (SIMD3(0, -1, 0), SIMD3(0, 0, -1)); case .front: (SIMD3(0, 0, -1), SIMD3(0, 1, 0)); case .back: (SIMD3(0, 0, 1), SIMD3(0, 1, 0))
            case .right: (SIMD3(-1, 0, 0), SIMD3(0, 1, 0)); case .left: (SIMD3(1, 0, 0), SIMD3(0, 1, 0))
            }
        }
    }
    let capture: Capture
    let scene = SkinScene()
    var face = Face.top { didSet { if face != oldValue { depth = start; draw() } } }
    /// Part du scan enlevée du côté de l'œil : au-delà, on voit l'intérieur, et le trait de coupe apparaît.
    var depth = 0.0
    var scale: Double?
    private(set) var picture: UIImage?
    private(set) var slice: Slice?
    private(set) var isWorking = false
    @ObservationIgnored private var drawing: Task<Void, Never>?
    init(_ c: Capture) { capture = c }

    func open(_ archive: SurveyArchive) async {
        await scene.load(archive, capture)
        guard scene.isReady else { return }
        depth = start
        draw()
    }
    /// Une pièce vue du dessus se coupe à 1,50 m : sinon, on ne verrait que le plafond.
    private var start: Double { face == .top && size3.y > 1.9 ? 1 - 1.5 / size3.y : 0 }
    private var box: (min: SIMD3<Float>, max: SIMD3<Float>) { scene.skin?.bounds ?? (.zero, .zero) }
    private var size3: V3 { let d = box.max - box.min; return V3(Double(d.x), Double(d.y), Double(d.z)) }
    /// Côtés de la vue, en mètres.
    var size: V2 { switch face.axis { case 1: V2(size3.x, size3.z); case 2: V2(size3.x, size3.y); default: V2(size3.z, size3.y) } }
    /// Coin haut gauche de la vue, dans le repère des coupes de cette face.
    private var corner: V2 {
        let a = box.min, b = box.max
        return switch face {
        case .top: V2(Double(a.x), Double(a.z)); case .front: V2(Double(a.x), Double(-b.y)); case .back: V2(Double(-b.x), Double(-b.y))
        case .right: V2(Double(-b.z), Double(-b.y)); case .left: V2(Double(a.z), Double(-b.y))
        }
    }
    private var isReversed: Bool { face == .back || face == .left }
    /// Place du plan de coupe le long du regard, dans le repère du scan.
    private var cutAt: Double {
        let k = face.axis, a = Double(box.min[k]), b = Double(box.max[k])
        return isReversed ? a + (b - a) * depth : b - (b - a) * depth
    }
    var cutText: String {
        guard depth > 0 else { return "Sans coupe" }
        return face == .top ? "Coupe à \(Units.metres((1 - depth) * size3.y)) du point le plus bas" : "Coupe à \(Units.metres(depth * size3[face.axis])) du bord"
    }
    var paper: Paper? { scale.map { Paper(size, scale: $0) } ?? Paper.best(size) }
    var scales: [Double] { Paper.scales.filter { Paper(size, scale: $0) != nil } }

    /// Regroupe les changements d'un curseur qui glisse.
    func draw() {
        drawing?.cancel()
        drawing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            await render()
        }
    }
    private func render() async {
        guard let skin = scene.skin else { return }
        isWorking = true
        defer { isWorking = false }
        let grain = capture.voxel, at = cutAt, isTop = face == .top, axis = face.axis
        let made = depth > 0 ? await Task.detached(priority: .userInitiated) { Slice(skin, isTop ? .level(at) : axis == 2 ? .front(at) : .side(at), grain: grain) }.value : nil
        guard !Task.isCancelled else { return }
        slice = made
        picture = scene.picture(face, cutAt: depth > 0 ? at : nil, size: size)
    }
    /// Traits de coupe, depuis le coin haut gauche de la vue. Vu de derrière ou de gauche, la droite et la gauche s'échangent.
    var lines: [Slice.Line] {
        (slice?.lines ?? []).map { l in Slice.Line(points: l.points.map { p in (isReversed ? V2(-p.x, p.y) : p) - corner }, isClosed: l.isClosed) }
    }
}

extension SkinScene {
    /// Vue droite, sans perspective. `size` : côtés en mètres ; l'image les remplit exactement.
    func picture(_ f: ViewsModel.Face, cutAt: Double?, size: V2) -> UIImage? {
        guard let s = skin, size.x > 0.01, size.y > 0.01, let device = MTLCreateSystemDefaultDevice(), let scene = view.scene else { return nil }
        let b = s.bounds, middle = (b.min + b.max) / 2, span = (b.max - b.min).max(), k = min(4096 / max(size.x, size.y), 400)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        // La moitié de la hauteur de l'image, en mètres.
        camera.camera?.orthographicScale = size.y / 2
        camera.camera?.zNear = 0.01
        camera.camera?.zFar = Double(span) * 4 + 1
        camera.simdPosition = middle - f.look.way * (span + 0.5)
        camera.simdLook(at: middle, up: f.look.up, localFront: SIMD3(0, 0, -1))
        // La coupe et les cotes de l'écran ne changent que le temps de l'image.
        let kept = (low, high, scene.background.contents), axis = f.axis, from = Double(b.min[axis]), wide = Double(b.max[axis] - b.min[axis])
        low = [0, 0, 0]; high = [1, 1, 1]
        if let cutAt, wide > 0 { let t = (cutAt - from) / wide; if f == .back || f == .left { low[axis] = t } else { high[axis] = t } }
        scene.background.contents = UIColor.white
        hidesMarks(true)
        scene.rootNode.addChildNode(camera)
        defer { camera.removeFromParentNode(); hidesMarks(false); low = kept.0; high = kept.1; scene.background.contents = kept.2 }
        let r = SCNRenderer(device: device, options: nil)
        r.scene = scene
        r.pointOfView = camera
        r.autoenablesDefaultLighting = true
        return r.snapshot(atTime: 0, with: CGSize(width: (size.x * k).rounded(), height: (size.y * k).rounded()), antialiasingMode: .multisampling4X)
    }
}

struct ViewsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: ViewsModel
    @State private var file: ExportFile?
    init(_ c: Capture) { _model = State(initialValue: ViewsModel(c)) }

    var body: some View {
        ZStack {
            CW.background.ignoresSafeArea()
            if let p = model.scene.problem { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(p)) }
            else if model.picture == nil { ProgressView("Dessin de la vue…") }
            else { sheet.padding() }
        }
        .safeAreaInset(edge: .bottom) { if model.scene.isReady { panel } }
        .navigationTitle("Vues à l'échelle").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { share }
        }
        .task { await model.open(app.survey.archive) }
        .sheet(item: $file) { ShareSheet(file: $0) }
    }
    private var sheet: some View {
        let picture = model.picture, lines = model.lines, size = model.size
        return Canvas { g, area in
            g.withCGContext { c in
                UIGraphicsPushContext(c)
                defer { UIGraphicsPopContext() }
                let k = min(area.width / size.x, area.height / size.y), box = CGRect(x: (area.width - size.x * k) / 2, y: (area.height - size.y * k) / 2, width: size.x * k, height: size.y * k)
                PlanDrawing.view(picture, lines, in: box, perMetre: k)
            }
        }
        .accessibilityElement().accessibilityLabel("Vue \(model.face.rawValue)").accessibilityValue("\(Units.metres(size.x)) de large, \(Units.metres(size.y)) de haut")
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Vue", selection: $model.face) { ForEach(ViewsModel.Face.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Slider(value: $model.depth, in: 0...0.95) { Text("Coupe") }.onChange(of: model.depth) { model.draw() }.accessibilityLabel("Coupe").accessibilityValue(model.cutText)
            HStack { Text(model.cutText).font(.callout); Spacer(); if model.isWorking { ProgressView() } }
            HStack {
                Picker("Échelle", selection: $model.scale) {
                    Text("Échelle automatique").tag(Double?.none)
                    ForEach(model.scales, id: \.self) { Text("1/\(Units.number($0, 0))").tag(Double?.some($0)) }
                }
                Spacer()
                if let p = model.paper { Text("1/\(Units.number(p.scale, 0)) sur une feuille \(p.name)").font(.callout).foregroundStyle(CW.green) } else { Text("Trop grand pour un A0").font(.callout).foregroundStyle(CW.orange) }
            }
        }.padding().frame(maxWidth: .infinity, alignment: .leading).background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    private var share: some View {
        let name = "\(model.capture.name) - \(model.face.rawValue.lowercased())"
        return Menu {
            if let p = model.paper { Button { file = app.survey.export("\(name).pdf", PlanDrawing.sheet(p, model.picture, model.lines, size: model.size, title: model.capture.name, detail: "\(model.face.rawValue) · \(model.cutText)")) } label: { Text("Feuille à l'échelle (PDF)"); Text("1/\(Units.number(p.scale, 0)), à imprimer sans ajuster à la page") } }
            if let d = model.picture?.pngData() { Button("Image (PNG)") { file = app.survey.export("\(name).png", d) } }
            if let s = model.slice, !s.lines.isEmpty { Button { file = app.survey.export("\(name) - coupe.dxf", Data(s.dxf.utf8)) } label: { Text("Trait de coupe (DXF)"); Text("AutoCAD, LibreCAD, QGIS") } }
        } label: { Label("Partager", systemImage: "square.and.arrow.up") }.disabled(model.picture == nil)
    }
}

extension PlanDrawing {
    static func view(_ picture: UIImage?, _ lines: [Slice.Line], in box: CGRect, perMetre k: Double) {
        UIColor.white.setFill(); UIRectFill(box)
        picture?.draw(in: box)
        UIColor.black.setStroke()
        for l in lines {
            let path = UIBezierPath()
            for (i, p) in l.points.enumerated() { let q = CGPoint(x: box.minX + p.x * k, y: box.minY + p.y * k); if i == 0 { path.move(to: q) } else { path.addLine(to: q) } }
            if l.isClosed { path.close() }
            path.lineWidth = 1.2; path.lineJoinStyle = .round
            path.stroke()
        }
    }
    /// Feuille où un mètre du scan mesure exactement un mètre divisé par l'échelle.
    static func sheet(_ paper: Paper, _ picture: UIImage?, _ lines: [Slice.Line], size: V2, title: String, detail: String) -> Data {
        let mm = 72 / 25.4, page = CGRect(x: 0, y: 0, width: paper.width * mm, height: paper.height * mm), k = perMetre(scale: paper.scale)
        let head = UIFont.systemFont(ofSize: 13, weight: .bold), body = UIFont.systemFont(ofSize: 9), small = UIFont.systemFont(ofSize: 7)
        func put(_ s: String, _ f: UIFont, _ p: CGPoint, _ c: UIColor = .black) { s.draw(at: p, withAttributes: [.font: f, .foregroundColor: c]) }
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        UIGraphicsBeginPDFPageWithInfo(page, nil)
        let wide = size.x * k, high = size.y * k, top = Paper.margin * mm, room = page.height - (Paper.margin * 2 + Paper.foot) * mm
        view(picture, lines, in: CGRect(x: (page.width - wide) / 2, y: top + (room - high) / 2, width: wide, height: high), perMetre: k)
        let x = Paper.margin * mm, y = page.height - (Paper.margin + Paper.foot) * mm + 8
        put(title, head, CGPoint(x: x, y: y))
        put("\(detail) · Échelle 1/\(Units.number(paper.scale, 0)) sur \(paper.name)", body, CGPoint(x: x, y: y + 17))
        put("Relevé au LiDAR d'un iPhone. Imprimer à 100 %, sans ajuster à la page. Ne remplace pas un relevé de géomètre.", small, CGPoint(x: x, y: y + 31), .darkGray)
        // La barre vérifie l'impression : elle doit mesurer ce qu'elle annonce.
        let metres = [0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 20].last { $0 * k < 60 * mm } ?? 0.05, bar = UIBezierPath(), right = page.width - Paper.margin * mm
        bar.move(to: CGPoint(x: right - metres * k, y: y + 12)); bar.addLine(to: CGPoint(x: right, y: y + 12)); bar.lineWidth = 2; UIColor.black.setStroke(); bar.stroke()
        put("\(metres < 1 ? Units.number(metres * 100, 0) + " cm" : Units.number(metres, 0) + " m") : \(Units.number(metres * 1000 / paper.scale, 0)) mm sur la feuille", small, CGPoint(x: right - metres * k, y: y + 16), .darkGray)
        UIGraphicsEndPDFContext()
        return data as Data
    }
}
