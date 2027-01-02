import CyberDesign
import QuickLook
import SceneKit
import Survey
import SwiftUI

/// La maquette dans la fiche du bâtiment.
struct HouseCard: View {
    let plan: FloorPlan, storey: Int?
    @State private var model = HouseModel()
    private struct Key: Equatable { var plan: FloorPlan, storey: Int? }
    var body: some View {
        Hosted(view: model.view).overlay { if !model.isReady { ProgressView() } }.clipShape(.rect(cornerRadius: 14))
            .task(id: Key(plan: plan, storey: storey)) { await model.show(plan, storey: storey) }
    }
}

/// Maquette plein écran : regarder, mesurer, meubler.
struct HouseView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let building: UUID
    @State var storey: Int?
    /// Affichée dans la fiche d'un scan : pas de bouton pour fermer, mais un chemin vers le plan 2D et ses fichiers.
    var isInScan = false
    @State private var model = HouseModel()
    @State private var past: [FloorPlan.Edits] = []
    @State private var isAdding = false
    @State private var isResizing = false
    @State private var isVisiting = false
    @State private var isFromAbove = false
    @State private var isWorking = false
    @State private var isFilming = false
    @State private var isListing = false
    @State private var isDecorating = false
    @State private var file: ExportFile?
    @State private var shot: MarkupShot?
    @State private var augmented: URL?

    /// Meubles et sols dans les couleurs du scan, ou dans celles de la maquette.
    @AppStorage("plan.hues") private var showsHues = true
    private var plan: FloorPlan? {
        var p = app.survey.building(building)?.plan
        if !showsHues { p?.hues = nil }
        return p
    }
    private struct Key: Equatable { var plan: FloorPlan?, storey: Int? }

    var body: some View {
        shown(ZStack {
            Hosted(view: model.view).ignoresSafeArea()
            if !model.isReady || isWorking { ProgressView().controlSize(.large) }
        })
        .overlay(alignment: .top) { if let p = plan, p.storeys.count > 1 { floors(p) } }
        .overlay(alignment: .trailing) { tools.padding(.trailing, 12) }
        .safeAreaInset(edge: .bottom) { if let p = plan { panel(p) } }
        .navigationTitle(app.survey.building(building)?.name ?? "Maquette").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isInScan { ToolbarItem(placement: .primaryAction) { NavigationLink { BuildingView(id: building) } label: { Label("Plan 2D et fichiers", systemImage: "doc.text") } } }
            else { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            if !past.isEmpty { ToolbarItem(placement: .primaryAction) { Button("Annuler la retouche", systemImage: "arrow.uturn.backward", action: undo) } }
            ToolbarItem(placement: .primaryAction) { share }
        }
        .task(id: Key(plan: plan, storey: storey)) { model.isFramed = true; if let p = plan { await model.show(p, storey: storey) } }
        .task { await app.survey.colour(building) }
        .onChange(of: kept, initial: true) { model.kept = kept }
        .onAppear { model.onMove = { id, p in edit { $0.move(item: id, to: p) } } }
        .quickLookPreview($augmented)
        .sensoryFeedback(.selection, trigger: model.choice)
        .sensoryFeedback(.impact, trigger: model.ruler.points.count)
    }

    /// Feuilles : à part, pour que le compilateur suive.
    private func shown(_ v: some View) -> some View {
        v
        .sheet(isPresented: $isAdding) { ModelPicker(title: "Ajouter un meuble") { add($0) } }
        .sheet(isPresented: $isResizing) { if case .item(let id) = model.choice { ItemSheet(plan: plan, item: id, change: edit) } }
        .sheet(item: $file) { ShareSheet(file: $0) }
        .sheet(isPresented: $isFilming) { if let p = plan { FilmSheet(name: name, moves: [.turn, .rooms]) { m, ratio in await Dollhouse.film(p, storey: storey, m, ratio: ratio) } } }
        .sheet(isPresented: $isListing) { KeptSheet(building: building) }
        .sheet(item: $shot) { MarkupSheet(shot: $0) }
        .sheet(isPresented: $isDecorating) { if case .room(let id) = model.choice, let p = plan { DecorSheet(plan: p, room: id, change: edit) } }
        // La pièce qu'on change reste entière au-dessus de la feuille.
        .onChange(of: isDecorating) { _, on in if on, case .room(let id) = model.choice { model.feature(room: id, covered: 420) } else { model.feature(room: nil) } }
        .onChange(of: isResizing) { _, on in if on, case .item(let id) = model.choice { model.feature(room: plan?.items.first { $0.id == id }?.room, covered: Double(model.view.bounds.height) / 2 + 12) } else { model.feature(room: nil) } }
        .fullScreenCover(isPresented: $isVisiting) { if let p = plan { NavigationStack { PlanWalkView(plan: p, storey: storey ?? p.storeys.first ?? 0) } } }
    }

    // MARK: Commandes

    private func floors(_ p: FloorPlan) -> some View {
        Picker("Niveau", selection: $storey) {
            Text("Tout").tag(Int?.none)
            ForEach(p.storeys, id: \.self) { Text("Niveau \($0 + 1)").tag(Int?.some($0)) }
        }.pickerStyle(.segmented).padding(8).background(.regularMaterial, in: .rect(cornerRadius: 14)).padding(.horizontal, 60).padding(.top, 8)
    }
    private var tools: some View {
        VStack(spacing: 10) {
            Menu {
                Toggle("Meubles", systemImage: "sofa", isOn: $model.showsFurniture)
                Toggle("Portes", systemImage: "door.left.hand.closed", isOn: $model.showsDoors)
                Toggle("Murs", systemImage: "square.split.2x1", isOn: $model.showsWalls)
                if app.survey.building(building)?.plan.hues != nil { Toggle("Vraies couleurs", systemImage: "paintpalette", isOn: $showsHues) }
                Toggle("Plafond", systemImage: "rectangle.tophalf.filled", isOn: $model.showsCeilings)
                if !kept.isEmpty { Toggle("Mesures gardées", systemImage: "ruler", isOn: $model.showsKept) }
            } label: { round("square.3.layers.3d", false) }.accessibilityLabel("Couches")
            button("Toutes les cotes", "arrow.left.and.right", model.showsSizes) { model.showsSizes.toggle() }
            button("Mesurer", "ruler", model.isMeasuring) { model.isMeasuring.toggle() }
            button("Ajouter un meuble", "plus", false) { isAdding = true }
            button(isFromAbove ? "Vue en perspective" : "Vue de dessus", isFromAbove ? "view.3d" : "view.2d", false) { isFromAbove.toggle(); model.aim(fromAbove: isFromAbove) }
            button("Visiter", "figure.walk", false) { isVisiting = true }
        }
    }
    private func button(_ title: String, _ symbol: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { round(symbol, isOn) }.accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
    private func round(_ symbol: String, _ isOn: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(isOn ? .white : CW.ink).frame(width: 46, height: 46)
            .background(isOn ? AnyShapeStyle(CW.tint) : AnyShapeStyle(.regularMaterial), in: .circle).shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
    private var share: some View {
        Menu("Partager", systemImage: "square.and.arrow.up") {
            Button("Photo à annoter", systemImage: "pencil.tip.crop.circle") { shot = MarkupShot(name: "\(name)-maquette", image: model.picture()) }
            Button("Vidéo", systemImage: "video") { isFilming = true }
            Button("Voir chez soi en réalité augmentée", systemImage: "arkit") { make(.usdz) { augmented = $0.url } }
            Button("Fichier USDZ", systemImage: "cube.transparent") { make(.usdz) { file = $0 } }
            Button("Fichier OBJ avec matières", systemImage: "cube") { make(.obj) { file = $0 } }
        }
    }
    private var name: String { app.survey.building(building)?.name ?? "Maquette" }
    private func make(_ k: HouseFile, _ then: @escaping (ExportFile) -> Void) {
        guard let p = plan, !isWorking else { return }
        isWorking = true
        Task {
            do { then(try await Dollhouse.file(p, as: k, name: name)) } catch { app.survey.report(error.localizedDescription) }
            isWorking = false
        }
    }

    // MARK: Fiche du bas

    private func panel(_ p: FloorPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.isMeasuring { measuring } else {
                switch model.choice {
                case .item(let id): if let i = p.items.first(where: { $0.id == id }) { item(p, i) }
                case .room(let id): if let r = p.rooms.first(where: { $0.id == id }) { room(p, r) }
                case .walls(let w): walls(p, w)
                case nil: Text(model.showsSizes ? "Touchez des cotes pour les additionner." : "Touchez un meuble, un mur ou un sol pour voir ses mesures et le changer.").font(.callout).foregroundStyle(CW.secondary)
                }
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom], 10)
    }
    private func head(_ t: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(t).font(.headline); Spacer(); Text(value).font(.title3.monospacedDigit().weight(.semibold)) }.accessibilityElement(children: .combine)
    }
    private func small(_ t: String) -> some View { Text(t).font(.subheadline.monospacedDigit()).foregroundStyle(CW.secondary) }
    @ViewBuilder private func item(_ p: FloorPlan, _ i: FloorPlan.Item) -> some View {
        let d = p.dimensions(of: i)
        head(p.title(of: i), p.rooms.first { $0.id == i.room }?.name ?? "")
        HStack {
            value("Largeur", d.width); Spacer(); value("Profondeur", d.depth); Spacer(); value("Hauteur", d.height)
        }
        HStack {
            Button("Tourner", systemImage: "rotate.right") { edit { $0.turn(item: i.id, by: .pi / 2) } }
            Button("Modifier", systemImage: "slider.horizontal.3") { isResizing = true }
            Spacer()
            Button("Effacer", systemImage: "trash", role: .destructive) { model.choice = nil; edit { $0.remove(i.id) } }.labelStyle(.iconOnly)
        }.buttonStyle(.bordered)
        small("Glissez le meuble pour le déplacer.")
    }
    private func value(_ t: String, _ v: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.caption).foregroundStyle(CW.secondary); Text(Units.metres(v)).font(.body.monospacedDigit().weight(.semibold)) }.accessibilityElement(children: .combine)
    }
    @ViewBuilder private func room(_ p: FloorPlan, _ r: FloorPlan.Room) -> some View {
        head(r.name, Units.squareMetres(r.area))
        HStack { value("Hauteur", r.height); Spacer(); value("Périmètre", r.perimeter); Spacer(); VStack(alignment: .leading, spacing: 2) { Text("Volume").font(.caption).foregroundStyle(CW.secondary); Text(Units.cubicMetres(p.volume(of: r))).font(.body.monospacedDigit().weight(.semibold)) }.accessibilityElement(children: .combine) }
        Button("Sol et murs", systemImage: "paintpalette") { isDecorating = true }.buttonStyle(.bordered)
    }
    @ViewBuilder private func walls(_ p: FloorPlan, _ ids: [UUID]) -> some View {
        let all = p.walls.filter { ids.contains($0.id) }
        if all.count == 1, let w = all.first {
            head(p.title(of: w.id), Units.metres(w.length))
            small("\(p.marginText(wall: w.id)) · hauteur \(Units.metres(w.height)) · \(Units.squareMetres(w.length * w.height)) avec les ouvertures")
            Button("Sol et murs", systemImage: "paintpalette") { model.choice = .room(w.room); isDecorating = true }.buttonStyle(.bordered)
        } else {
            head("Total, \(all.count) murs", Units.metres(all.reduce(0) { $0 + $1.length }))
            Button("Tout désélectionner") { model.choice = nil }.buttonStyle(.bordered)
        }
    }
    @ViewBuilder private var measuring: some View {
        let r = model.ruler
        if r.points.count < 2 {
            Text(r.points.isEmpty ? "Touchez un premier point. Les coins s'accrochent tout seuls." : "Touchez le point suivant.").font(.callout).foregroundStyle(CW.secondary)
        } else {
            head(r.legs.count > 1 ? "Total, \(r.legs.count) côtés" : "Distance", Units.metres(r.length))
            HStack {
                if let a = r.area { small("Surface : \(Units.squareMetres(a))") }
                Spacer()
                Menu("Signaler un dégât", systemImage: "exclamationmark.triangle") {
                    ForEach(KeptRuler.damages(for: r), id: \.self) { d in Button(d.title, systemImage: d.symbol) { keep(d) } }
                }.font(.callout)
            }
        }
        HStack {
            if !r.points.isEmpty { Button("Enlever le dernier point", systemImage: "arrow.uturn.backward") { model.undoPoint() }.labelStyle(.iconOnly) }
            if r.points.isEmpty, !kept.isEmpty { Button("Mesures gardées (\(kept.count))") { isListing = true } }
            if r.points.count > 2, !r.isClosed { Button("Fermer la surface") { model.closeRuler() } }
            Spacer()
            if r.points.count > 1 { Button("Garder") { keep(nil) } }
            Button(r.points.isEmpty ? "Terminer" : "Effacer") { if r.points.isEmpty { model.isMeasuring = false } else { model.clearRuler() } }
        }.buttonStyle(.bordered)
    }

    // MARK: Mesures gardées

    private var kept: [KeptRuler] { app.survey.building(building)?.rulers ?? [] }
    /// Gardée tout de suite, avec un numéro : le nom se change dans la liste.
    private func keep(_ d: Damage?) {
        let r = model.ruler, name = KeptRuler.name(d?.title ?? "Mesure", among: kept)
        app.survey.change(building) { $0.rulers = ($0.rulers ?? []) + [KeptRuler(name: name, ruler: r, storey: storey, damage: d)] }
        model.showsKept = true
        model.clearRuler()
    }

    // MARK: Retouches

    private func edit(_ body: (inout FloorPlan) throws -> Void) {
        guard let before = plan?.edits else { return }
        app.survey.change(building) { try body(&$0.plan) }
        if let after = plan?.edits, after != before { past = past.suffix(49) + [before] } else if let p = plan { Task { await model.show(p, storey: storey) } }
    }
    private func undo() {
        guard let e = past.popLast() else { return }
        app.survey.change(building) { $0.plan.restore(e) }
    }
    private func add(_ m: FloorPlan.Model) {
        guard let p = plan else { return }
        let level = storey ?? p.storeys.first ?? 0, rooms = p.rooms.filter { $0.storey == level }
        // Là où l'on regarde, sinon au milieu de la plus grande pièce.
        let seen = model.lookedAt().flatMap { q in rooms.contains { $0.contains(q) } ? q : nil }
        guard let spot = seen ?? rooms.max(by: { $0.area < $1.area })?.center else { return }
        var made: UUID?
        edit { made = $0.add(m, at: spot, storey: level) }
        if let made { model.showsFurniture = true; model.choice = .item(made) }
    }
}

/// Mesures gardées avec le bâtiment : les renommer, les effacer.
struct KeptSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let building: UUID
    private var kept: [KeptRuler] { app.survey.building(building)?.rulers ?? [] }
    var body: some View {
        NavigationStack {
            List {
                let hurt = kept.filter { $0.damage != nil }, plain = kept.filter { $0.damage == nil }
                if !hurt.isEmpty { Section("Dégâts") { rows(hurt) }.cyberRow() }
                if !plain.isEmpty { Section("Mesures") { rows(plain) }.cyberRow() }
                if !kept.isEmpty { Section {} footer: { Text("Touchez un nom pour le changer. Tout figure aussi dans le dossier PDF, et un dégât peut être chiffré dans l'estimation.") } }
            }
            .overlay { if kept.isEmpty { ContentUnavailableView("Aucune mesure gardée", systemImage: "ruler") } }
            .navigationTitle("Mesures gardées").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }; ToolbarItem(placement: .primaryAction) { EditButton() } }
        }.presentationDetents([.medium, .large]).cyberSheet()
    }
    private func rows(_ list: [KeptRuler]) -> some View {
        ForEach(list) { k in
            HStack(spacing: 12) {
                if let d = k.damage { Image(systemName: d.symbol).foregroundStyle(CW.orange).frame(width: 24).accessibilityLabel(d.title) }
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Nom", text: name(k))
                    if let r = app.survey.building(building)?.plan.room(of: k) { Text(r.name).font(.footnote).foregroundStyle(CW.secondary) }
                }
                Text(k.value).font(.body.monospacedDigit().weight(.semibold)).foregroundStyle(CW.ink)
            }
        }
        .onDelete { i in
            let gone = Set(i.map { list[$0].id })
            app.survey.change(building) { $0.rulers?.removeAll { gone.contains($0.id) } }
        }
    }
    private func name(_ k: KeptRuler) -> Binding<String> {
        Binding { kept.first { $0.id == k.id }?.name ?? k.name } set: { v in
            app.survey.change(building) { if let i = $0.rulers?.firstIndex(where: { $0.id == k.id }) { $0.rulers?[i].name = String(v.prefix(60)) } }
        }
    }
}

/// Sol et couleur des murs d'une pièce. La feuille reste basse : la maquette change derrière, sous les yeux.
struct DecorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let plan: FloorPlan, room: UUID
    let change: ((inout FloorPlan) throws -> Void) -> Void
    @State private var isReady = false
    var body: some View {
        NavigationStack {
            ScrollView {
                if let r = plan.rooms.first(where: { $0.id == room }) {
                    VStack(alignment: .leading, spacing: 18) {
                        row("Sol", Dollhouse.Matter.floors, plan.floor(of: r)) { m in change { $0.decorate([room], floor: m) } }
                        row("Murs", Dollhouse.Matter.paints, plan.paint(of: r)) { m in change { $0.decorate([room], wall: m) } }
                        HStack {
                            if plan.rooms.count > 1 { Button("Partout pareil") { let f = plan.floor(of: r), w = plan.paint(of: r), all = plan.rooms.map(\.id); change { $0.decorate(all, floor: f, wall: w) } } }
                            Spacer()
                            if !plan.decor(of: room).isEmpty { Button("Automatique") { change { $0.undecorate([room]) } } }
                        }.buttonStyle(.bordered).padding(.horizontal)
                    }.padding(.vertical)
                }
            }
            .navigationTitle(plan.rooms.first { $0.id == room }?.name ?? "Pièce").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
        .presentationDetents([.height(400), .large]).presentationBackgroundInteraction(.enabled(upThrough: .height(400))).cyberSheet()
        .task { await HouseLook.prepare(Set(Dollhouse.Matter.floors + Dollhouse.Matter.paints)); isReady = true }
        .sensoryFeedback(.selection, trigger: plan.decor(of: room))
    }
    private func row(_ title: String, _ all: [Dollhouse.Matter], _ now: Dollhouse.Matter, _ pick: @escaping (Dollhouse.Matter) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) { ForEach(all, id: \.self) { m in swatch(m, m == now) { pick(m) } } }.padding(.horizontal).padding(.vertical, 3)
            }
        }
    }
    private func swatch(_ m: Dollhouse.Matter, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if isReady, let i = HouseLook.swatch(m) { Image(uiImage: i).resizable().scaledToFill() } else { Color(uiColor: .secondarySystemFill) }
                }
                .frame(width: 68, height: 68).clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isOn ? CW.tint : Color(uiColor: .separator), lineWidth: isOn ? 3 : 0.5) }
                Text(m.title).font(.caption).foregroundStyle(isOn ? CW.ink : CW.secondary).multilineTextAlignment(.center).lineLimit(2).frame(width: 78)
            }
        }.buttonStyle(.plain).accessibilityLabel(m.title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Le meuble tel qu'il sera posé.
private struct ModelPortrait: View {
    let model: FloorPlan.Model
    @State private var image: UIImage?
    var body: some View {
        ZStack { if let image { Image(uiImage: image).resizable().scaledToFit().transition(.opacity) } }
            .frame(width: 52, height: 52).background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 10)).accessibilityHidden(true)
            .task { let i = await HouseLook.portrait(model); withAnimation(.easeOut(duration: 0.2)) { image = i } }
    }
}

/// Meubles à poser, rangés par pièce.
struct ModelPicker: View {
    @Environment(\.dismiss) private var dismiss
    let title: String, pick: (FloorPlan.Model) -> Void
    var body: some View {
        NavigationStack {
            List {
                ForEach(FloorPlan.Model.Family.allCases, id: \.self) { f in
                    Section(f.rawValue) {
                        ForEach(FloorPlan.Model.all.filter { $0.family == f }) { m in
                            Button { pick(m); dismiss() } label: {
                                HStack(spacing: 14) {
                                    ModelPortrait(model: m)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(m.title).foregroundStyle(CW.ink)
                                        Text("\(Units.number(m.width * 100, 0)) × \(Units.number(m.depth * 100, 0)) × \(Units.number(m.height * 100, 0)) cm").font(.footnote.monospacedDigit()).foregroundStyle(CW.secondary)
                                    }
                                }
                            }
                        }
                    }.cyberRow()
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }.presentationDetents([.medium, .large]).cyberSheet()
    }
}

/// Dimensions exactes d'un meuble, et son type si le scan s'est trompé.
struct ItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    let plan: FloorPlan?, item: UUID
    let change: ((inout FloorPlan) throws -> Void) -> Void
    @State private var isReplacing = false
    @FocusState private var field: String?
    var body: some View {
        NavigationStack {
            Form {
                if let p = plan, let i = p.items.first(where: { $0.id == item }) {
                    let d = p.dimensions(of: i)
                    Section { Button { isReplacing = true } label: { LabeledContent("Type", value: p.title(of: i)) }.foregroundStyle(CW.ink) }.cyberRow()
                    Section("Dimensions") {
                        LengthRow(title: "Largeur", value: d.width, field: $field) { v in change { try $0.resize(item: item, width: v) } }
                        LengthRow(title: "Profondeur", value: d.depth, field: $field) { v in change { try $0.resize(item: item, depth: v) } }
                        LengthRow(title: "Hauteur", value: d.height, field: $field) { v in change { try $0.resize(item: item, height: v) } }
                    }.cyberRow()
                    Section("Orientation") {
                        HStack { ForEach([-90, -15, 15, 90], id: \.self) { a in Button("\(a > 0 ? "+" : "−")\(abs(a))°") { change { $0.turn(item: item, by: Double(a) * .pi / 180) } }.frame(maxWidth: .infinity) } }.buttonStyle(.bordered)
                    }.cyberRow()
                }
            }
            .navigationTitle("Modifier le meuble").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { field = nil; dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("OK") { field = nil } }
            }
            .sheet(isPresented: $isReplacing) { ModelPicker(title: "Remplacer par") { m in change { $0.replace(item: item, with: m) } } }
        }.presentationDetents([.medium, .large]).cyberSheet()
    }
}
