import CyberDesign
import SceneKit
import Survey
import SwiftUI

/// Comparaison de deux scans du même endroit : ce qui a été ajouté, enlevé ou déplacé entre les deux.
@Observable
final class CompareModel {
    enum Step { case choose, working, first, second, result }
    enum Side: String, CaseIterable, Identifiable { case changes = "Différences", before = "Avant", after = "Après"; var id: String { rawValue } }
    let base: Capture
    private(set) var old: Capture?
    private(set) var fresh: Capture?
    private(set) var step = Step.choose
    private(set) var stage = ""
    private(set) var problem: String?
    private(set) var result: Comparison?
    private(set) var match: Joiner.Match?
    var side = Side.changes { didSet { if side != oldValue { turn() } } }
    private(set) var left = SkinScene()
    private(set) var right = SkinScene()
    private(set) var whole = SkinScene()
    init(_ c: Capture) { base = c }

    var scene: SkinScene? { switch step { case .first: left; case .second: right; case .result: whole; default: nil } }
    /// Le plus ancien des deux est « avant ».
    func choose(_ c: Capture, _ archive: SurveyArchive) async {
        let isBaseOld = base.createdAt <= c.createdAt
        old = isBaseOld ? base : c; fresh = isBaseOld ? c : base
        await start(archive)
    }
    func swap(_ archive: SurveyArchive) async { (old, fresh) = (fresh, old); await start(archive) }
    private func start(_ archive: SurveyArchive) async {
        guard let old, let fresh else { return }
        problem = nil; result = nil; match = nil
        stage = "Ouverture des deux scans…"; step = .working
        left = SkinScene(); right = SkinScene()
        await left.load(archive, old)
        await right.load(archive, fresh)
        guard let a = left.skin, let b = right.skin else { problem = left.problem ?? right.problem ?? "Scan illisible."; step = .choose; return }
        stage = "Mise en place d'après les murs…"
        if let m = await Task.detached(priority: .userInitiated, operation: { Joiner(a, b).guessed() }).value { return await finish(m, a, b) }
        problem = "Les murs ne suffisent pas à placer ces deux scans l'un sur l'autre. Montrez deux endroits qui n'ont pas bougé."
        step = .first
    }
    func back() {
        problem = nil
        switch step { case .second: step = .first; case .first, .result: step = .choose; default: break }
    }
    /// Les murs se sont mal placés : la personne montre deux endroits.
    func point() { problem = nil; left.clear(); right.clear(); step = .first }
    func next() async {
        problem = nil
        if step == .first { step = .second; return }
        guard step == .second, let a = left.skin, let b = right.skin else { return }
        let p = left.points, q = right.points
        stage = "Ajustement des deux scans…"; step = .working
        do {
            let m = try await Task.detached(priority: .userInitiated) { try Joiner(a, b).refined(Joiner.start(p, q)) }.value
            await finish(m, a, b)
        } catch { problem = error.localizedDescription; step = .first }
    }
    private func finish(_ m: Joiner.Match, _ a: Skin, _ b: Skin) async {
        guard let old, let fresh else { return }
        stage = "Recherche des changements…"
        let c = await Task.detached(priority: .userInitiated) {
            let moved = b.moved(by: m.motion)
            return Comparison(a, moved, quality: Quality(a, voxel: old.voxel), Quality(moved, voxel: fresh.voxel), shapes: (old.shape, fresh.shape))
        }.value
        match = m; result = c; side = .changes
        let w = SkinScene()
        w.isShaded = true
        w.show(c.painted, voxel: max(old.voxel, fresh.voxel))
        w.show(pins: c.changes.map(\.centre))
        whole = w
        step = .result
    }
    private func turn() {
        guard let result else { return }
        switch side {
        case .changes: whole.replace(result.painted)
        case .before: if let a = left.skin { whole.replace(a) }
        case .after: whole.replace(result.after)
        }
    }
}

struct CompareView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: CompareModel
    @State private var file: ExportFile?
    init(_ c: Capture) { _model = State(initialValue: CompareModel(c)) }

    var body: some View {
        ZStack {
            CW.background.ignoresSafeArea()
            if model.step == .choose { choices }
            else if model.step == .working { ProgressView(model.stage) }
            else if let s = model.scene {
                if s.isReady { Hosted(view: s.view).id(ObjectIdentifier(s)).gesture(SpatialTapGesture().onEnded { touch($0.location, s) }).ignoresSafeArea(edges: .horizontal) }
                else { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(s.problem ?? "")) }
            }
        }
        .safeAreaInset(edge: .bottom) { if model.scene != nil { panel } }
        .navigationTitle("Comparer deux scans").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            if model.step == .result { ToolbarItem(placement: .primaryAction) { share } }
        }
        .sheet(item: $file) { ShareSheet(file: $0) }
    }
    private var choices: some View {
        let others = app.survey.captures.filter { $0.id != model.base.id }
        return List {
            Section {
                if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(CW.orange) }
                if others.isEmpty { Text("Il faut un second scan 3D du même endroit, fait avant ou après.").foregroundStyle(CW.secondary) }
                ForEach(others) { c in Button { Task { await model.choose(c, app.survey.archive) } } label: { CaptureRow(capture: c, thumbnail: app.survey.archive.thumbnail(c.id)) }.buttonStyle(.plain) }
            } header: { Text("Comparer « \(model.base.name) » avec") } footer: { Text("L'app place les deux scans l'un sur l'autre, puis cherche ce qui a été ajouté, enlevé ou déplacé. Les deux scans ne sont pas modifiés.") }.cyberRow()
        }.cyberScreen()
    }
    private var share: some View {
        Menu {
            Button("Rapport (PDF)") { report() }
            Button("Tableau des changements (CSV)") { export("csv") { Data(("\u{FEFF}" + $0.csv).utf8) } }
            Button { export("ply") { $0.painted.data(.ply) } } label: { Text("Surface aux couleurs des changements (PLY)"); Text("MeshLab, CloudCompare, Blender") }
        } label: { Label("Partager", systemImage: "square.and.arrow.up") }
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
            if model.step == .result, let r = model.result { result(r) } else if let s = model.scene { pointing(s) }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    @ViewBuilder private func pointing(_ s: SkinScene) -> some View {
        let isFirst = model.step == .first
        Text(isFirst ? "Avant : \(model.old?.name ?? "")" : "Après : \(model.fresh?.name ?? "")").font(.headline)
        Text(isFirst ? "Touchez deux endroits qui n'ont pas bougé, le plus loin possible l'un de l'autre : des coins de murs, par exemple." : "Touchez les deux mêmes endroits, dans le même ordre.").font(.callout).foregroundStyle(CW.secondary)
        HStack {
            Button("Retour") { model.back() }.buttonStyle(.bordered)
            Text("\(s.points.count) sur 2").font(.callout.monospacedDigit()).foregroundStyle(CW.secondary)
            Spacer()
            Button(isFirst ? "Suivant" : "Comparer") { Task { await model.next() } }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(s.points.count < 2)
        }
    }
    @ViewBuilder private func result(_ r: Comparison) -> some View {
        Picker("Vue", selection: $model.side) { ForEach(CompareModel.Side.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
        if model.side == .changes { legend }
        if r.changes.isEmpty { Text("Aucun changement au-dessus de la marge.").font(.headline).foregroundStyle(CW.green) }
        else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(r.changes) { c in
                        Button { model.whole.approach(c.centre, span: c.size.max()) } label: { row(c) }.buttonStyle(.plain)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 150)
        }
        if r.compared < 0.6 { Label("Seulement \(Units.number(r.compared * 100, 0)) % du second scan se voit aussi dans le premier.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(CW.orange) }
        Text("Un déplacement de moins de 3 à 6 cm n'est pas annoncé : deux scans du même endroit diffèrent déjà d'autant.").font(.caption).foregroundStyle(CW.secondary)
        HStack {
            Button("Inverser") { Task { await model.swap(app.survey.archive) } }.buttonStyle(.bordered).accessibilityHint("Échange avant et après")
            Spacer()
            Button("Mal placés ?") { model.point() }.buttonStyle(.bordered).accessibilityHint("Montrer deux endroits qui n'ont pas bougé")
        }.font(.callout)
    }
    private var legend: some View {
        HStack(spacing: 14) {
            ForEach([Comparison.State.added, .removed, .unknown]) { s in
                let c = Comparison.colour(s)
                HStack(spacing: 5) { Circle().fill(Color(red: Double(c.x) / 255, green: Double(c.y) / 255, blue: Double(c.z) / 255)).frame(width: 10, height: 10); Text(s.title).font(.caption2) }
            }
        }.foregroundStyle(CW.secondary)
    }
    private func row(_ c: Comparison.Change) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(c.id)").font(.caption.bold()).foregroundStyle(.black).frame(width: 22, height: 22).background(CW.orange, in: .circle)
            VStack(alignment: .leading, spacing: 2) { Text(c.title).font(.callout.weight(.semibold)); Text(c.detail).font(.caption).foregroundStyle(CW.secondary) }
            Spacer(minLength: 0)
        }.contentShape(.rect).accessibilityElement(children: .combine)
    }
    private func touch(_ p: CGPoint, _ s: SkinScene) {
        guard model.step == .result else { return s.touch(p) }
        if let i = s.pin(at: p), let c = model.result?.changes, c.indices.contains(i) { s.approach(c[i].centre, span: c[i].size.max()) }
    }
    private var title: String { "\(model.old?.name ?? "") - \(model.fresh?.name ?? "") - changements" }
    private func export(_ ending: String, _ make: @escaping @Sendable (Comparison) -> Data) {
        guard let r = model.result else { return }
        Task { let d = await Task.detached(priority: .userInitiated) { make(r) }.value; file = app.survey.export("\(title).\(ending)", d) }
    }
    private func report() {
        guard let r = model.result, let a = model.old, let b = model.fresh else { return }
        file = app.survey.export("\(title).pdf", PlanDrawing.changes(r, before: a, after: b, picture: model.whole.view.snapshot()))
    }
}

extension SkinScene {
    /// Avance la caméra vers un endroit, sans changer de côté.
    func approach(_ p: V3, span: Double) {
        guard let eye = view.pointOfView else { return }
        let to = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)), way = eye.simdWorldPosition - to, l = simd_length(way)
        guard l > 0.01 else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.5
        eye.simdWorldPosition = to + way / l * Float(max(1.2, span * 2.2))
        eye.simdLook(at: to)
        SCNTransaction.commit()
        view.defaultCameraController.target = SCNVector3(to.x, to.y, to.z)
    }
}

extension PlanDrawing {
    /// Rapport d'une comparaison : la vue 3D telle qu'à l'écran, puis chaque changement.
    static func changes(_ r: Comparison, before: Capture, after: Capture, picture: UIImage) -> Data {
        let head = UIFont.systemFont(ofSize: 16, weight: .bold), strong = UIFont.systemFont(ofSize: 11, weight: .semibold), body = UIFont.systemFont(ofSize: 9.5), small = UIFont.systemFont(ofSize: 7.5)
        func put(_ s: String, _ f: UIFont, _ p: CGPoint, _ c: UIColor = .black) { s.draw(at: p, withAttributes: [.font: f, .foregroundColor: c]) }
        func day(_ d: Date) -> String { d.formatted(.dateTime.locale(Locale(identifier: "fr_FR")).day().month(.wide).year().hour().minute()) }
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        func page() {
            UIGraphicsBeginPDFPageWithInfo(CGRect(x: 0, y: 0, width: 595, height: 842), nil)
            put("Changements entre deux scans", head, CGPoint(x: 36, y: 30))
            put("Relevé au LiDAR d'un iPhone. Un déplacement de moins de 3 à 6 cm n'est pas annoncé. Ne remplace pas un relevé de géomètre.", small, CGPoint(x: 36, y: 815), .darkGray)
        }
        page()
        put("Avant : \(before.name), \(day(before.createdAt))", body, CGPoint(x: 36, y: 56)); put("Après : \(after.name), \(day(after.createdAt))", body, CGPoint(x: 36, y: 70))
        var y: CGFloat = 92
        if picture.size.width > 0, picture.size.height > 0 {
            let k = min(523 / picture.size.width, 360 / picture.size.height), box = CGRect(x: 36, y: y, width: picture.size.width * k, height: picture.size.height * k)
            UIColor(white: 0.1, alpha: 1).setFill(); UIRectFill(box)
            picture.draw(in: box)
            y = box.maxY + 12
        }
        put("Orange : avancé ou ajouté. Bleu : reculé ou enlevé. Gris clair : pareil. Gris foncé : vu une seule fois.", small, CGPoint(x: 36, y: y), .darkGray)
        put("\(Units.number(r.compared * 100, 0)) % du second scan comparé. Écart habituel là où rien n'a bougé : \(Units.number(r.noise * 1000, 0)) mm.", small, CGPoint(x: 36, y: y + 11), .darkGray)
        y += 32
        if r.changes.isEmpty { put("Aucun changement au-dessus de la marge.", strong, CGPoint(x: 36, y: y)) }
        for c in r.changes {
            if y > 780 { page(); y = 64 }
            badge(c.id, at: CGPoint(x: 46, y: y + 8), side: 9)
            put(c.title, strong, CGPoint(x: 64, y: y))
            put("\(c.detail). Volume approché : \(c.volume < 0.1 ? Units.number(c.volume * 1000, 0) + " L" : Units.number(c.volume, 2) + " m³").", body, CGPoint(x: 64, y: y + 14), .darkGray)
            y += 34
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }
}
