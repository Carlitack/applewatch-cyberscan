import CyberDesign
import Survey
import SwiftUI

/// Copie du plan en cours de modification. Rien n'est gardé avant « Enregistrer ».
@Observable
final class PlanEditModel {
    enum Choice: Equatable { case wall(UUID), opening(UUID), fixture(UUID), item(UUID), route(UUID) }
    /// Ligne dessinée point par point.
    enum Line: Equatable {
        case partition, route(FloorPlan.Route.Kind)
        var title: String { switch self { case .partition: "Cloison"; case .route(let k): k.title } }
    }

    private(set) var plan: FloorPlan
    private let original: FloorPlan.Edits
    private var past: [FloorPlan.Edits] = []
    private var future: [FloorPlan.Edits] = []
    private(set) var problem: String?
    var choice: Choice? { didSet { if choice != oldValue { problem = nil } } }
    /// Équipement à poser au prochain toucher.
    var adding: FloorPlan.Fixture.Kind?
    /// Meuble à poser au prochain toucher.
    var placing: FloorPlan.Model?
    /// Cloison ou trajet en cours, et ses points déjà posés.
    private(set) var line: Line?
    private(set) var path: [V2] = []
    /// Un mur entre deux pièces bouge d'un bloc, ou seulement cette face.
    var isWhole = true

    init(_ p: FloorPlan) { plan = p; original = p.edits }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var isChanged: Bool { plan.edits != original }
    var selected: UUID? { switch choice { case .wall(let i), .opening(let i), .fixture(let i), .item(let i), .route(let i): i; case nil: nil } }

    /// Une retouche de plus, ou un message si elle est impossible.
    func apply(_ body: (inout FloorPlan) throws -> Void) {
        let before = plan.edits
        attempt(body)
        if plan.edits != before { remember(before) }
    }
    private func attempt(_ body: (inout FloorPlan) throws -> Void) {
        do { try body(&plan); problem = nil } catch { problem = error.localizedDescription }
    }
    private func remember(_ e: FloorPlan.Edits) { past = past.suffix(99) + [e]; future = [] }
    func undo() { if let e = past.popLast() { future.append(plan.edits); show(e) } }
    func redo() { if let e = future.popLast() { past.append(plan.edits); show(e) } }
    private func show(_ e: FloorPlan.Edits) {
        plan.restore(e)
        problem = nil
        // Ce qui était choisi n'existe peut-être plus.
        switch choice {
        case .wall(let i) where !plan.walls.contains { $0.id == i }, .route(let i) where !plan.routes.contains { $0.id == i }: choice = nil
        case .opening(let i) where !plan.openings.contains { $0.id == i }, .fixture(let i) where !plan.fixtures.contains { $0.id == i }, .item(let i) where !plan.items.contains { $0.id == i }: choice = nil
        default: break
        }
    }
    func remove() {
        guard let id = selected else { return }
        if case .route = choice { apply { $0.remove(route: id) } } else { apply { $0.remove(id) } }
        choice = nil
    }

    // MARK: Cloisons et trajets

    func draw(_ l: Line) { line = l; path = []; choice = nil; adding = nil; placing = nil; problem = nil }
    func stopDrawing() { line = nil; path = []; problem = nil }
    func undoPoint() { _ = path.popLast(); problem = nil }
    /// Une cloison qui ne tient pas laisse ses points : on corrige le dernier au lieu de tout refaire.
    func endLine(storey: Int) {
        guard let line, path.count > 1 else { return }
        let p = path
        var made: Choice?
        switch line {
        case .partition:
            apply { plan in
                let id = try plan.build(p, storey: storey)
                if let w = plan.walls.first(where: { plan.work(of: $0.id)?.id == id }) { made = .wall(w.id) }
            }
        case .route(let k): apply { plan in if let id = plan.lay(k, along: p, storey: storey) { made = .route(id) } }
        }
        guard problem == nil else { return }
        guard let made else { problem = "Ajoutez un point plus loin."; return }
        stopDrawing()
        choice = made
    }
    /// Retire une cloison ajoutée, ou remet un mur enlevé.
    func demolish(_ work: UUID) { apply { $0.demolish(work) }; choice = nil }
    func open(_ wall: UUID, on back: UUID) { apply { try $0.open(wall, on: back) }; if problem == nil { choice = nil } }

    // MARK: Au doigt

    /// Ce qui est sous le doigt, du plus petit au plus grand. `reach` : en mètres.
    func find(_ p: V2, storey: Int, reach: Double) -> Choice? {
        func gap(_ a: V2, _ b: V2) -> Double {
            let d = b - a, l = (d * d).sum(), t = l > 0 ? min(1, max(0, ((p - a) * d).sum() / l)) : 0, e = p - a - d * t
            return (e * e).sum().squareRoot()
        }
        if let f = plan.fixtures.filter({ $0.storey == storey }).min(by: { gap($0.position, $0.position) < gap($1.position, $1.position) }), gap(f.position, f.position) < reach { return .fixture(f.id) }
        if let o = plan.openings.filter({ $0.storey == storey }).min(by: { gap($0.start, $0.end) < gap($1.start, $1.end) }), gap(o.start, o.end) < reach * 0.8 { return .opening(o.id) }
        if let w = plan.walls.filter({ $0.storey == storey && !$0.isCurved }).min(by: { gap($0.start, $0.end) < gap($1.start, $1.end) }), gap(w.start, w.end) < reach { return .wall(w.id) }
        if let r = plan.route(at: p, storey: storey, reach: reach * 0.8) { return .route(r) }
        return plan.items.first { i in
            let d = p - i.center, u = V2(cos(i.angle), sin(i.angle)), v = V2(-sin(i.angle), cos(i.angle))
            return i.storey == storey && abs((d * u).sum()) < i.size.x / 2 && abs((d * v).sum()) < i.size.y / 2
        }.map { .item($0.id) }
    }
    func touch(_ p: V2, storey: Int, reach: Double) {
        if line != nil {
            // Le même endroit touché deux fois ne fait qu'un point.
            if let q = path.last, ((q - p) * (q - p)).sum() < 0.0025 { return }
            path.append(p); problem = nil
            return
        }
        if let m = placing {
            var made: UUID?
            apply { made = $0.add(m, at: p, storey: storey) }
            placing = nil
            if let made { choice = .item(made) } else { problem = "Touchez l'intérieur d'une pièce." }
            return
        }
        guard let kind = adding else { choice = find(p, storey: storey, reach: reach); return }
        var made: UUID?
        apply { made = $0.add(kind, at: p, storey: storey) }
        adding = nil
        choice = made.map { .fixture($0) }
        if made == nil { problem = "Touchez l'intérieur d'une pièce." }
    }

    /// Plan et départ du glissement en cours.
    @ObservationIgnored private var drag: (edits: FloorPlan.Edits, from: V2, wall: FloorPlan.Wall?, hole: FloorPlan.Hole?, last: Int)?
    /// Vrai si le doigt tient ce qui est choisi : sinon, c'est la vue qui bouge.
    func grab(_ p: V2, storey: Int, reach: Double) -> Bool {
        guard let choice, find(p, storey: storey, reach: reach) == choice else { return false }
        switch choice {
        case .wall(let i): drag = (plan.edits, p, plan.walls.first { $0.id == i }, nil, 0)
        case .opening(let i): let h = plan.hole(i); drag = (plan.edits, p, plan.walls.first { $0.id == h?.wall }, h, 0)
        case .fixture: drag = (plan.edits, p, nil, nil, 0)
        case .item: drag = (plan.edits, p, nil, nil, 0)
        case .route: return false
        }
        return true
    }
    func pull(to p: V2) {
        guard var d = drag, let id = selected else { return }
        if case .fixture = choice { return attempt { $0.move(id, to: p) } }
        if case .item = choice { return attempt { $0.move(item: id, to: p) } }
        guard let w = d.wall, w.length > 0 else { return }
        let u = (w.end - w.start) / w.length, move = p - d.from
        // Au centimètre : c'est ce qu'on lit sur un mètre.
        if let h = d.hole {
            let k = Int((((move * u).sum()) * 100).rounded())
            guard k != d.last else { return }
            d.last = k; drag = d
            var n = h
            n.along = min(max(0, h.along + Double(k) / 100), w.length - h.width)
            attempt { try $0.place(n, as: id) }
        } else {
            guard let out = plan.outward(of: id) else { return }
            let k = Int(((move * out).sum() * 100).rounded())
            guard k != d.last else { return }
            let back = plan.edits
            attempt { $0.restore(d.edits); try $0.push(id, by: Double(k) / 100, whole: isWhole) }
            if problem == nil { d.last = k; drag = d } else { plan.restore(back) }
        }
    }
    func release() {
        if let d = drag, d.edits != plan.edits { remember(d.edits) }
        drag = nil
    }
}

struct PlanEditView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    private let building: UUID
    @State private var model: PlanEditModel
    @State private var storey: Int
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var base: (zoom: CGFloat, offset: CGSize)?
    @State private var isPulling = false
    @State private var isLeaving = false
    @State private var note = ""
    @FocusState private var field: String?

    init(building b: Building, storey: Int) {
        building = b.id
        _model = State(initialValue: PlanEditModel(b.plan))
        _storey = State(initialValue: storey)
        _bounds = State(initialValue: b.plan.bounds(storey: storey))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.plan.storeys.count > 1 {
                Picker("Niveau", selection: $storey) { ForEach(model.plan.storeys, id: \.self) { Text("Niveau \($0 + 1)").tag($0) } }.pickerStyle(.segmented).padding([.horizontal, .top])
                    .onChange(of: storey) { model.choice = nil; zoom = 1; offset = .zero; bounds = model.plan.bounds(storey: storey) }
            }
            GeometryReader { g in canvas(g.size) }.clipped()
                .overlay(alignment: .topTrailing) {
                    HStack {
                        Button("Annuler la retouche", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo)
                        Button("Rétablir", systemImage: "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo)
                    }.labelStyle(.iconOnly).buttonStyle(.bordered).padding(10)
                }
        }
        .background(CW.background)
        .safeAreaInset(edge: .bottom) { panel }
        .navigationTitle("Modifier le plan").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fermer") { if model.isChanged { isLeaving = true } else { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { Button("Enregistrer", action: save).disabled(!model.isChanged) }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("OK") { field = nil } }
        }
        .confirmationDialog("Quitter sans enregistrer ?", isPresented: $isLeaving, titleVisibility: .visible) { Button("Perdre les retouches", role: .destructive) { dismiss() } }
        .sensoryFeedback(.selection, trigger: model.selected)
    }

    // MARK: Dessin

    /// Cadrage choisi à l'ouverture : il ne suit pas les murs qu'on déplace.
    @State private var bounds: (min: V2, max: V2)
    private func canvas(_ size: CGSize) -> some View {
        let centre = (bounds.min + bounds.max) / 2, extent = bounds.max - bounds.min
        let k = max(1, min((size.width - 70) / max(extent.x, 0.5), (size.height - 110) / max(extent.y, 0.5))) * zoom, reach = Double(24 / k)
        func place(_ p: CGPoint) -> V2 { centre + V2(Double((p.x - size.width / 2 - offset.width) / k), Double((p.y - size.height / 2 - offset.height) / k)) }
        return PlanCanvas(plan: model.plan, storey: storey, selected: model.selected, view: (centre, k, offset))
            .overlay { if model.line != nil { sketch { CGPoint(x: size.width / 2 + offset.width + ($0.x - centre.x) * k, y: size.height / 2 + offset.height + ($0.y - centre.y) * k) } } }
            .contentShape(.rect)
            .gesture(SpatialTapGesture().onEnded { field = nil; model.touch(place($0.location), storey: storey, reach: reach) })
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { d in
                if base == nil, !isPulling {
                    isPulling = model.grab(place(d.startLocation), storey: storey, reach: reach)
                    if !isPulling { base = (zoom, offset) }
                }
                if isPulling { model.pull(to: place(d.location)) } else if let base { offset = CGSize(width: base.offset.width + d.translation.width, height: base.offset.height + d.translation.height) }
            }.onEnded { _ in model.release(); isPulling = false; base = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { m in
                if isPulling { model.release(); isPulling = false }
                if base == nil { base = (zoom, offset) }
                guard let base else { return }
                zoom = min(8, max(0.6, base.zoom * m.magnification))
                offset = CGSize(width: base.offset.width * zoom / base.zoom, height: base.offset.height * zoom / base.zoom)
            }.onEnded { _ in base = nil })
    }

    /// Points déjà posés d'une cloison ou d'un trajet.
    private func sketch(_ at: @escaping (V2) -> CGPoint) -> some View {
        let points = model.path
        return Canvas { g, _ in
            var line = Path()
            line.addLines(points.map(at))
            g.stroke(line, with: .color(CW.orange), style: StrokeStyle(lineWidth: 3, dash: [7, 5]))
            for p in points { let c = at(p); g.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(CW.orange)) }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: Réglages

    @ViewBuilder private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
            if let line = model.line { drawing(line) }
            else if let kind = model.adding {
                HStack { Text(kind.isFree ? "Touchez l'endroit : \(kind.title.lowercased())." : "Touchez le mur : \(kind.title.lowercased())."); Spacer(); Button("Annuler") { model.adding = nil } }
            } else if let m = model.placing {
                HStack { Text("Touchez l'endroit : \(m.title.lowercased())."); Spacer(); Button("Annuler") { model.placing = nil } }
            } else {
                switch model.choice {
                case .wall(let id): if let w = model.plan.walls.first(where: { $0.id == id }) { wall(w) }
                case .opening(let id): if let h = model.plan.hole(id) { opening(id, h) }
                case .fixture(let id): if let f = model.plan.fixtures.first(where: { $0.id == id }) { fixture(f) }
                case .item(let id): if let i = model.plan.items.first(where: { $0.id == id }) { furniture(i) }
                case .route(let id): if let r = model.plan.routes.first(where: { $0.id == id }) { route(r) }
                case nil: Text("Touchez un mur, une porte ou un meuble pour le modifier. Écartez deux doigts pour agrandir.").font(.callout).foregroundStyle(CW.secondary)
                }
                HStack {
                    Menu("Choisir", systemImage: "list.bullet") { list }
                    Spacer()
                    Menu("Ajouter", systemImage: "plus") {
                        Menu("Meuble", systemImage: "sofa") { ForEach(FloorPlan.Model.Family.allCases, id: \.self) { f in Menu(f.rawValue) { ForEach(FloorPlan.Model.all.filter { $0.family == f }) { m in Button(m.title) { model.placing = m } } } } }
                        Button("Cloison", systemImage: "square.split.2x1") { model.draw(.partition) }
                        Menu("Câble ou tuyau", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { ForEach(FloorPlan.Route.Kind.allCases, id: \.self) { k in Button(k.title) { model.draw(.route(k)) } } }
                        Menu("Équipement", systemImage: "powerplug") { ForEach(FloorPlan.Fixture.Kind.allCases, id: \.self) { k in Button(k.title) { model.adding = k } } }
                    }
                    if case .wall = model.choice {} else if model.choice != nil { Spacer(); Button("Effacer", systemImage: "trash", role: .destructive) { model.remove() } }
                }.buttonStyle(.bordered)
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom], 10)
    }
    /// Le même choix qu'au doigt, pour VoiceOver et les petits éléments.
    @ViewBuilder private var list: some View {
        let p = model.plan
        ForEach(p.rooms.filter { $0.storey == storey }) { r in
            Menu(r.name) {
                ForEach(p.walls(of: r.id)) { w in if !w.isCurved { Button("\(p.title(of: w.id)), \(Units.metres(w.length))") { model.choice = .wall(w.id) } } }
                ForEach(p.openings.filter { $0.room == r.id }) { o in Button("\(p.title(of: o.id)), \(Units.metres(o.width))") { model.choice = .opening(o.id) } }
                ForEach(p.fixtures.filter { $0.room == r.id }) { f in Button("\(f.kind.title), \(r.name)") { model.choice = .fixture(f.id) } }
                ForEach(p.items.filter { $0.room == r.id }) { i in Button("\(p.title(of: i)), \(r.name)") { model.choice = .item(i.id) } }
            }
        }
        let own = p.routes.filter { $0.storey == storey }, opened = p.works.filter { $0.partition == nil }
        if !own.isEmpty { Menu("Câbles et tuyaux") { ForEach(own) { r in Button("\(p.title(route: r)), \(Units.metres(p.run(of: r).total))") { model.choice = .route(r.id) } } } }
        // Un mur enlevé ne se touche plus : c'est ici qu'on le remet.
        if !opened.isEmpty { Menu("Murs enlevés") { ForEach(opened) { w in Button("Remettre : \(w.title)", systemImage: "arrow.uturn.backward") { model.demolish(w.id) } } } }
    }
    @ViewBuilder private func drawing(_ line: PlanEditModel.Line) -> some View {
        Text(line == .partition ? "Touchez le mur de départ, puis chaque angle, jusqu'au mur d'arrivée. Une cloison peut aussi s'arrêter en route." : "\(line.title) : touchez le départ, chaque coin, puis l'arrivée. Le trajet s'accroche aux équipements qu'il touche.").font(.callout)
        HStack {
            Button("Annuler") { model.stopDrawing() }
            Button("Dernier point", systemImage: "arrow.uturn.backward") { model.undoPoint() }.disabled(model.path.isEmpty)
            Spacer()
            Button("Terminer") { model.endLine(storey: storey) }.buttonStyle(.borderedProminent).disabled(model.path.count < 2)
        }.buttonStyle(.bordered)
    }
    @ViewBuilder private func route(_ r: FloorPlan.Route) -> some View {
        let l = model.plan.run(of: r)
        title(model.plan.title(route: r), Units.metres(l.total))
        Text("\(Units.metres(l.flat)) à l'horizontale, \(Units.metres(l.vertical)) de montées et descentes. Prévoyez \(Units.metres(l.total * 1.1)) avec les chutes.").font(.caption).foregroundStyle(CW.secondary)
        Picker("Type", selection: Binding(get: { r.kind }, set: { k in model.apply { $0.set(route: r.id, kind: k) } })) { ForEach(FloorPlan.Route.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
        LengthRow(title: "Hauteur du passage", value: r.height, field: $field) { v in model.apply { $0.set(route: r.id, height: v) } }
        TextField("Note, par exemple Gaine de 20 mm", text: $note).textFieldStyle(.roundedBorder).focused($field, equals: "note").submitLabel(.done)
            .onAppear { note = r.note }.onChange(of: r.id) { note = r.note }
            .onChange(of: field) { old, _ in if old == "note", note != r.note { model.apply { $0.set(route: r.id, note: note) } } }
    }
    private func title(_ t: String, _ value: String) -> some View { HStack { Text(t).font(.headline); Spacer(); Text(value).font(.headline.monospacedDigit()).foregroundStyle(CW.ink) }.accessibilityElement(children: .combine) }

    @ViewBuilder private func furniture(_ i: FloorPlan.Item) -> some View {
        let d = model.plan.dimensions(of: i)
        title(model.plan.title(of: i), "h. " + Units.metres(d.height))
        LengthRow(title: "Largeur", value: d.width, field: $field) { v in model.apply { try $0.resize(item: i.id, width: v) } }
        LengthRow(title: "Profondeur", value: d.depth, field: $field) { v in model.apply { try $0.resize(item: i.id, depth: v) } }
        HStack {
            Button("Tourner", systemImage: "rotate.right") { model.apply { $0.turn(item: i.id, by: .pi / 2) } }
            Spacer()
            Menu("Remplacer", systemImage: "arrow.triangle.2.circlepath") { ForEach(FloorPlan.Model.Family.allCases, id: \.self) { f in Menu(f.rawValue) { ForEach(FloorPlan.Model.all.filter { $0.family == f }) { m in Button(m.title) { model.apply { $0.replace(item: i.id, with: m) } } } } } }
        }.buttonStyle(.bordered)
    }
    @ViewBuilder private func wall(_ w: FloorPlan.Wall) -> some View {
        title(model.plan.title(of: w.id), Units.metres(w.length))
        HStack(spacing: 8) {
            ForEach([-10, -1, 1, 10], id: \.self) { c in
                Button { model.apply { try $0.push(w.id, by: Double(c) / 100, whole: model.isWhole) } } label: { Text(c > 0 ? "+\(c) cm" : "−\(-c) cm").font(.callout.monospacedDigit()).frame(maxWidth: .infinity) }
                    .accessibilityLabel(c > 0 ? "Agrandir la pièce de \(c) centimètre\(c > 1 ? "s" : "")" : "Réduire la pièce de \(-c) centimètre\(c < -1 ? "s" : "")")
            }
        }.buttonStyle(.bordered)
        if model.plan.faces(of: w.id).count > 1, model.plan.work(of: w.id) == nil { Toggle("Déplacer aussi l'autre côté", isOn: Bindable(model).isWhole) }
        if let t = model.plan.thickness(of: w.id) {
            LengthRow(title: "Épaisseur", value: t, field: $field) { v in model.apply { try $0.setThickness(w.id, v) } }
        } else {
            Button("Indiquer l'épaisseur des murs extérieurs", systemImage: "square.split.1x2") { model.apply { try $0.setOuterThickness(0.2) } }.font(.callout)
        }
        HStack {
            add("Porte", w, 0.83, 0, 2.04, .door); add("Fenêtre", w, 1.2, 0.95, 1.15, .window); add("Passage", w, 0.9, 0, 2.1, .opening)
        }.buttonStyle(.bordered)
        if let work = model.plan.work(of: w.id) {
            Button("Retirer cette cloison", systemImage: "trash", role: .destructive) { model.demolish(work.id) }.buttonStyle(.bordered)
        } else {
            ForEach(model.plan.neighbours(of: w.id)) { n in Button("Enlever ce mur, ouvrir sur \(n.room.name)", systemImage: "rectangle.portrait.and.arrow.right") { model.open(w.id, on: n.wall) }.buttonStyle(.bordered) }
        }
    }
    /// Pose une ouverture courante dans le premier espace libre, à partir du milieu.
    private func add(_ name: String, _ w: FloorPlan.Wall, _ width: Double, _ sill: Double, _ height: Double, _ kind: FloorPlan.Opening.Kind) -> some View {
        Button("+ \(name)") {
            let width = min(width, w.length), taken = model.plan.openings.filter { $0.wall == w.id }.compactMap { model.plan.hole($0.id) }, middle = (w.length - width) / 2
            let free = stride(from: 0.0, through: w.length - width, by: 0.05).filter { a in taken.allSatisfy { a + width <= $0.along || a >= $0.along + $0.width } }.min { abs($0 - middle) < abs($1 - middle) }
            var made: UUID?
            model.apply { made = try $0.place(.init(wall: w.id, kind: kind, along: free ?? middle, width: width, sill: sill, height: min(height, max(0.2, w.height - sill)))) }
            if let made { model.choice = .opening(made) }
        }.frame(maxWidth: .infinity).accessibilityLabel("Ajouter : \(name.lowercased())")
    }
    private func replace(_ id: UUID, _ h: FloorPlan.Hole, _ change: (inout FloorPlan.Hole) -> Void) {
        var n = h
        change(&n)
        model.apply { try $0.place(n, as: id) }
    }
    @ViewBuilder private func opening(_ id: UUID, _ h: FloorPlan.Hole) -> some View {
        let p = model.plan
        let put = { (change: (inout FloorPlan.Hole) -> Void) in self.replace(id, h, change) }
        title(p.title(of: id), Units.metres(h.width))
        Picker("Type", selection: Binding(get: { h.kind }, set: { k in put { $0.kind = k } })) { ForEach(FloorPlan.Opening.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
        LengthRow(title: "Depuis le coin gauche", value: p.fromLeft(h), field: $field) { v in put { $0 = p.moved($0, fromLeft: v) } }
        LengthRow(title: "Largeur", value: h.width, field: $field) { v in put { $0.along += p.fromLeft(h) == h.along ? 0 : h.width - v; $0.width = v } }
        LengthRow(title: "Hauteur", value: h.height, field: $field) { v in put { $0.height = v } }
        LengthRow(title: "Bas, depuis le sol", value: h.sill, field: $field) { v in put { $0.sill = v } }
    }
    @ViewBuilder private func fixture(_ f: FloorPlan.Fixture) -> some View {
        title(f.kind.title, model.plan.corner(of: f).map { "à \(Units.metres($0)) du coin" } ?? "")
        LengthRow(title: "Hauteur du sol", value: f.height, field: $field) { v in model.apply { $0.set(f.id, height: v) } }
        TextField("Note, par exemple Circuit cuisine", text: $note).textFieldStyle(.roundedBorder).focused($field, equals: "note").submitLabel(.done)
            .onAppear { note = f.note }.onChange(of: f.id) { note = f.note }
            .onChange(of: field) { old, _ in if old == "note", note != f.note { model.apply { $0.set(f.id, note: note) } } }
    }

    private func save() {
        field = nil
        let e = model.plan.edits
        app.survey.change(building) { $0.plan.restore(e) }
        dismiss()
    }
}

/// Longueur en mètres, au clavier ou centimètre par centimètre.
struct LengthRow: View {
    let title: String, value: Double
    var field: FocusState<String?>.Binding
    let set: (Double) -> Void
    @State private var text = ""
    var body: some View {
        HStack {
            Text(title).font(.callout)
            Spacer()
            TextField(title, text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().foregroundStyle(CW.tint)
                .frame(width: 64).focused(field, equals: title).accessibilityLabel(title).accessibilityValue(Units.metres(value))
            Text("m").foregroundStyle(CW.secondary).accessibilityHidden(true)
            Stepper(title, onIncrement: { set(value + 0.01) }, onDecrement: { set(value - 0.01) }).labelsHidden()
        }
        .onAppear { text = Units.number(value, 2) }
        .onChange(of: value) { text = Units.number(value, 2) }
        .onChange(of: field.wrappedValue) { old, _ in
            guard old == title else { return }
            if let v = Double(text.replacingOccurrences(of: ",", with: ".")), abs(v - value) > 0.004 { set(v) }
            text = Units.number(value, 2)
        }
    }
}
