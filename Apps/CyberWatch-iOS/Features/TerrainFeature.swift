import CyberDesign
import Survey
import SwiftUI

/// Volume d'un tas ou d'un trou, pente et courbes de niveau, à partir d'un scan 3D.
@Observable
final class TerrainModel {
    let capture: Capture
    let scene = SkinScene()
    private(set) var terrain: Terrain?
    private(set) var picture: UIImage?
    private(set) var isWorking = false
    private(set) var problem: String?
    var base = Terrain.Base.edge { didSet { measure() } }
    /// Écart entre deux courbes, en mètres.
    var step = 0.1 { didSet { if step != oldValue { draw() } } }
    private(set) var heap: Terrain.Heap?
    private(set) var slope: Terrain.Slope?
    private(set) var lines: [Terrain.Contour] = []
    init(_ c: Capture) { capture = c }

    static let steps = [0.01, 0.02, 0.05, 0.1, 0.2, 0.25, 0.5, 1, 2, 5]
    /// `isWhole` : tout le scan au lieu du tour touché.
    func compute(isWhole: Bool) async {
        guard let s = scene.skin, !isWorking else { return }
        let ring = isWhole ? [] : scene.points
        isWorking = true; problem = nil
        defer { isWorking = false }
        guard let t = await Task.detached(priority: .userInitiated, operation: { Terrain(s, outline: ring) }).value else {
            problem = isWhole ? "Ce scan ne montre pas assez de sol vu du dessus." : "Cette zone est trop petite, ou le scan n'y voit pas assez de sol. Touchez le tour dans l'ordre, sans croiser."
            return
        }
        picture = Self.image(t)
        terrain = t
        step = Self.steps.contains(t.interval) ? t.interval : 0.1
        measure(); draw()
    }
    func restart() { terrain = nil; picture = nil; heap = nil; slope = nil; lines = []; scene.clear() }
    private func measure() { heap = terrain?.heap(base); slope = terrain?.slope }
    private func draw() { lines = terrain?.contours(every: step) ?? [] }
    private static func image(_ t: Terrain) -> UIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let p = CGDataProvider(data: Data(t.picture) as CFData),
              let i = CGImage(width: t.columns, height: t.rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: t.columns * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: i)
    }
}

struct TerrainView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: TerrainModel
    @State private var file: ExportFile?
    init(_ c: Capture) { _model = State(initialValue: TerrainModel(c)) }

    var body: some View {
        Group { if let t = model.terrain { result(t) } else { choosing } }
            .navigationTitle("Volume et relief").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
                if let t = model.terrain { ToolbarItem(placement: .primaryAction) { share(t) } }
            }
            .task { model.scene.kind = .area; await model.scene.load(app.survey.archive, model.capture) }
            .sheet(item: $file) { ShareSheet(file: $0) }
    }
    private var choosing: some View {
        let s = model.scene
        return ZStack {
            CW.background.ignoresSafeArea()
            if s.isReady { Hosted(view: s.view).ignoresSafeArea(edges: .horizontal).gesture(SpatialTapGesture().onEnded { s.touch($0.location) }) }
            else if let p = s.problem { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(p)) }
            else { ProgressView("Ouverture du scan…") }
        }
        .safeAreaInset(edge: .bottom) {
            if s.isReady {
                VStack(alignment: .leading, spacing: 12) {
                    if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
                    Text("Touchez le sol tout autour du tas ou du trou, dans l'ordre. Restez sur le sol intact, juste à côté.").font(.callout).foregroundStyle(CW.secondary)
                    HStack {
                        Button("Effacer") { s.clear() }.buttonStyle(.bordered).disabled(s.points.isEmpty)
                        Text("\(s.points.count) point\(s.points.count > 1 ? "s" : "")").font(.callout.monospacedDigit()).foregroundStyle(CW.secondary)
                        Spacer()
                        if model.isWorking { ProgressView() }
                        else if s.points.isEmpty { Button("Tout le scan") { Task { await model.compute(isWhole: true) } }.buttonStyle(.bordered) }
                        else { Button("Calculer") { Task { await model.compute(isWhole: false) } }.buttonStyle(.borderedProminent).disabled(s.points.count < 3) }
                    }
                }.padding().frame(maxWidth: .infinity, alignment: .leading).background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
            }
        }
    }
    private func result(_ t: Terrain) -> some View {
        List {
            Section { TerrainMap(terrain: t, picture: model.picture, lines: model.lines, step: model.step).frame(height: 300) } footer: { Text("Vu du dessus. Plus c'est clair, plus c'est haut. Courbes tous les \(Self.gap(model.step)), à partir du point le plus bas.") }.cyberRow()
            if let h = model.heap {
                Section {
                    LabeledContent(h.isHole ? "Volume du trou" : "Volume du tas") { Text("\(h.text) \(h.marginText)").foregroundStyle(h.isSure ? CW.tint : CW.orange) }
                    if min(h.above, h.below) > h.margin { LabeledContent(h.isHole ? "Au-dessus du sol" : "En dessous du sol", value: Units.cubicMetres(min(h.above, h.below))) }
                    LabeledContent("Surface au sol", value: Units.squareMetres(h.area))
                    LabeledContent(h.isHole ? "Profondeur la plus grande" : "Hauteur la plus grande", value: Units.metres(h.isHole ? h.deepest : h.highest))
                    Picker("Sol de départ", selection: $model.base) { ForEach(Terrain.Base.allCases) { Text($0.title).tag($0) } }
                } header: { Text("Volume") } footer: { Text(model.base.detail + (h.isSure ? "." : ". Le volume ne dépasse pas la marge : il ne veut rien dire ici.")) }.cyberRow()
            }
            if let s = model.slope {
                Section {
                    LabeledContent("Pente d'ensemble", value: "\(Units.number(s.percent, 1)) %, soit \(Units.number(s.degrees, 1))°")
                    LabeledContent("Du plus bas au plus haut", value: Units.metres(t.highest - t.lowest))
                    Picker("Courbes tous les", selection: $model.step) { ForEach(TerrainModel.steps, id: \.self) { Text(Self.gap($0)).tag($0) } }
                } header: { Text("Relief") } footer: { Text("La flèche sur la vue montre vers où l'eau coule.") }.cyberRow()
            }
            Section {
                if t.filled > 0.02 { Label("\(Units.number(t.filled * 100, 0)) % de la zone n'avait pas été vu : l'app l'a comblé d'après les bords.", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
                Button("Choisir une autre zone", systemImage: "arrow.uturn.backward") { model.restart() }
            } footer: { Text("Le LiDAR voit à 5 m. Pour un grand tas, tournez tout autour et montez le téléphone au-dessus. Ne remplace pas un relevé de géomètre.") }.cyberRow()
        }.cyberScreen()
    }
    static func gap(_ v: Double) -> String { v < 1 ? "\(Units.number(v * 100, 0)) cm" : "\(Units.number(v, 0)) m" }
    private func share(_ t: Terrain) -> some View {
        let name = "\(model.capture.name) - relief", step = model.step
        return Menu {
            Button("Rapport (PDF)") { if let h = model.heap { file = app.survey.export("\(name).pdf", PlanDrawing.terrain(t, h, model.slope, model.base, model.lines, step, name: model.capture.name, picture: model.picture)) } }
            Button { file = app.survey.export("\(name).dxf", Data(t.dxf(every: step).utf8)) } label: { Text("Courbes de niveau (DXF)"); Text("AutoCAD, LibreCAD, QGIS") }
            Button { file = app.survey.export("\(name).asc", Data(t.asc.utf8)) } label: { Text("Grille de hauteurs (ASC)"); Text("QGIS, Surfer, CloudCompare") }
            if let g = model.capture.place, let d = t.geojson(every: step, at: g) { Button { file = app.survey.export("\(name).geojson", d) } label: { Text("Courbes sur la carte (GeoJSON)"); Text("Contient l'endroit du scan") } }
        } label: { Label("Partager", systemImage: "square.and.arrow.up") }
    }
}

/// Vue du dessus : relief ombré, courbes, sens de la pente et barre d'échelle.
struct TerrainMap: View {
    let terrain: Terrain, picture: UIImage?, lines: [Terrain.Contour], step: Double
    var body: some View {
        Canvas { g, size in
            g.withCGContext { c in
                UIGraphicsPushContext(c)
                defer { UIGraphicsPopContext() }
                PlanDrawing.relief(terrain, picture, lines, in: CGRect(origin: .zero, size: size), ink: UIColor(CW.secondary))
            }
        }
        .accessibilityElement().accessibilityLabel("Relief vu du dessus")
        .accessibilityValue("\(lines.count) courbes de niveau, \(Units.metres(terrain.highest - terrain.lowest)) entre le plus bas et le plus haut")
    }
}

extension PlanDrawing {
    static func relief(_ t: Terrain, _ picture: UIImage?, _ lines: [Terrain.Contour], in area: CGRect, ink: UIColor) {
        let wide = Double(t.columns) * t.side, high = Double(t.rows) * t.side, box = area.insetBy(dx: 4, dy: 14), k = min(box.width / wide, box.height / high)
        let o = CGPoint(x: box.midX - wide * k / 2, y: box.midY - high * k / 2)
        func at(_ p: V2) -> CGPoint { CGPoint(x: o.x + (p.x - t.low.x) * k, y: o.y + (p.y - t.low.y) * k) }
        picture?.draw(in: CGRect(x: o.x, y: o.y, width: wide * k, height: high * k))
        let ring = UIBezierPath()
        for (i, p) in t.outline.enumerated() { if i == 0 { ring.move(to: at(p)) } else { ring.addLine(to: at(p)) } }
        ring.close(); ring.lineWidth = 1; ink.setStroke(); ring.stroke()
        let dark = UIColor(red: 0.04, green: 0.12, blue: 0.14, alpha: 0.85)
        var taken: [CGPoint] = []
        for (n, c) in lines.enumerated() where c.line.count > 1 {
            let path = UIBezierPath()
            for (i, p) in c.line.enumerated() { if i == 0 { path.move(to: at(p)) } else { path.addLine(to: at(p)) } }
            if c.isClosed { path.close() }
            path.lineWidth = 0.9; path.lineJoinStyle = .round
            dark.setStroke(); path.stroke()
            // Une cote par courbe assez longue, sans en poser deux au même endroit.
            let i = c.line.count * (n % 3 + 1) / 4, p = at(c.line[i])
            guard path.bounds.width + path.bounds.height > 90, taken.allSatisfy({ hypot($0.x - p.x, $0.y - p.y) > 34 }) else { continue }
            taken.append(p)
            write([(Units.number(c.height, 2), .monospacedDigitSystemFont(ofSize: 8, weight: .semibold), dark)], at: p, halo: UIColor(red: 0.86, green: 0.94, blue: 0.93, alpha: 1))
        }
        if let s = t.slope, s.percent > 1 {
            // Vers le bas de la pente.
            let c = CGPoint(x: area.maxX - 24, y: area.minY + 26), d = CGPoint(x: s.way.x * 14, y: s.way.y * 14), tip = CGPoint(x: c.x + d.x, y: c.y + d.y), arrow = UIBezierPath()
            arrow.move(to: CGPoint(x: c.x - d.x, y: c.y - d.y)); arrow.addLine(to: tip)
            for turn: CGFloat in [2.6, -2.6] {
                let dx: CGFloat = d.x * cos(turn) - d.y * sin(turn), dy: CGFloat = d.x * sin(turn) + d.y * cos(turn)
                arrow.move(to: tip); arrow.addLine(to: CGPoint(x: tip.x + dx * 0.5, y: tip.y + dy * 0.5))
            }
            arrow.lineWidth = 2; arrow.lineCapStyle = .round; UIColor(CW.orange).setStroke(); arrow.stroke()
        }
        let steps: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50], widest = Double(area.width) * 0.4 / Double(k)
        let metres: Double = steps.last(where: { $0 < widest }) ?? 0.1, y = area.maxY - 3, left = area.minX + 4, right = left + CGFloat(metres) * k, bar = UIBezierPath()
        bar.move(to: CGPoint(x: left, y: y)); bar.addLine(to: CGPoint(x: right, y: y)); bar.lineWidth = 2; ink.setStroke(); bar.stroke()
        let label = metres < 1 ? "\(Units.number(metres * 100, 0)) cm" : "\(Units.number(metres, 0)) m"
        write([(label, .monospacedDigitSystemFont(ofSize: 9, weight: .regular), ink)], at: CGPoint(x: right + 20, y: y - 4))
    }
    static func terrain(_ t: Terrain, _ h: Terrain.Heap, _ s: Terrain.Slope?, _ base: Terrain.Base, _ lines: [Terrain.Contour], _ step: Double, name: String, picture: UIImage?) -> Data {
        let head = UIFont.systemFont(ofSize: 16, weight: .bold), strong = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), body = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), small = UIFont.systemFont(ofSize: 7.5)
        func put(_ s: String, _ f: UIFont, _ p: CGPoint, _ c: UIColor = .black) { s.draw(at: p, withAttributes: [.font: f, .foregroundColor: c]) }
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        UIGraphicsBeginPDFPageWithInfo(CGRect(x: 0, y: 0, width: 595, height: 842), nil)
        put("Volume et relief · \(name)", head, CGPoint(x: 36, y: 30))
        relief(t, picture, lines, in: CGRect(x: 36, y: 62, width: 523, height: 480), ink: .darkGray)
        var y: CGFloat = 562
        func row(_ a: String, _ b: String, _ f: UIFont) { put(a, f, CGPoint(x: 36, y: y)); put(b, f, CGPoint(x: 240, y: y)); y += 17 }
        row(h.isHole ? "Volume du trou" : "Volume du tas", "\(h.text) \(h.marginText)", strong)
        row("Sol de départ", base.detail, body)
        row("Surface au sol", Units.squareMetres(h.area), body)
        row(h.isHole ? "Profondeur la plus grande" : "Hauteur la plus grande", Units.metres(h.isHole ? h.deepest : h.highest), body)
        if let s { row("Pente d'ensemble", "\(Units.number(s.percent, 1)) %, soit \(Units.number(s.degrees, 1))°", body) }
        row("Courbes de niveau", "tous les \(TerrainView.gap(step)), à partir du point le plus bas", body)
        if t.filled > 0.02 { row("Partie non vue", "\(Units.number(t.filled * 100, 0)) % de la zone, comblée d'après les bords", body) }
        put("Relevé au LiDAR d'un iPhone. Ne remplace pas un relevé de géomètre.", small, CGPoint(x: 36, y: 815), .darkGray)
        UIGraphicsEndPDFContext()
        return data as Data
    }
}
