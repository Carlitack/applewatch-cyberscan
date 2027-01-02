import ARKit
import CyberCore
import CyberDesign
import QuickLook
import Survey
import SwiftUI

/// Tout ce qui a été gardé : plans et mesures.
struct ProjectsView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    var body: some View {
        let s = app.survey, found = search.isEmpty ? s.buildings : s.buildings.filter { $0.name.localizedStandardContains(search) }
        List {
            Section("Mes plans") {
                ForEach(found) { b in NavigationLink { BuildingView(id: b.id) } label: { ProjectRow(building: b) }.cyberRow() }
                if s.buildings.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Aucun plan pour l'instant.").foregroundStyle(CW.secondary)
                        Button("Scanner un bâtiment", systemImage: "viewfinder") { app.page = .scanner }.buttonStyle(.borderedProminent)
                    }.padding(.vertical, 6).cyberRow()
                } else if found.isEmpty { Text("Aucun plan ne porte ce nom.").foregroundStyle(CW.secondary).cyberRow() }
            }
            let scans = search.isEmpty ? s.captures : s.captures.filter { $0.name.localizedStandardContains(search) }
            if !scans.isEmpty {
                Section("Mes scans 3D") { ForEach(scans) { c in NavigationLink { CaptureView(id: c.id) } label: { CaptureRow(capture: c, thumbnail: s.archive.thumbnail(c.id)) }.cyberRow() } }
            }
            if !s.measures.isEmpty { measures(s) }
        }
        .searchable(text: $search, prompt: "Nom d'un plan ou d'un scan")
        .navigationTitle("Projets").cyberScreen()
        .toolbar { NavigationLink { SettingsView() } label: { Label("Réglages", systemImage: "gearshape") } }
    }
    private func measures(_ s: SurveyModel) -> some View {
        Section {
            ForEach(s.measures) { m in
                HStack {
                    Label(m.name, systemImage: m.measure.kind.symbol)
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(m.measure.text).font(.body.monospacedDigit().bold()).foregroundStyle(CW.ink)
                        Text(m.measure.marginText).font(.caption2).foregroundStyle(CW.secondary)
                    }
                }.accessibilityElement(children: .combine).cyberRow()
            }.onDelete { s.deleteMeasures($0) }
        } header: {
            HStack {
                Text("Mes mesures")
                Spacer()
                ShareLink(item: s.measures.map { "\($0.name) : \($0.measure.text) (\($0.measure.marginText))" }.joined(separator: "\n")) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Partager les mesures")
            }
        }
    }
}

/// La maquette en petit. Le dessin à plat tient sa place le temps de la calculer.
struct PlanPicture: View {
    let id: UUID, plan: FloorPlan
    @State private var image: UIImage?
    private static var made: [UUID: (plan: FloorPlan, image: UIImage)] = [:]
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { PlanCanvas(plan: plan, storey: plan.storeys.first ?? 0, style: .thumbnail) }
        }
        .task(id: plan) {
            if let m = Self.made[id], m.plan == plan { image = m.image; return }
            guard let i = await Dollhouse.picture(plan, size: CGSize(width: 312, height: 252), on: .clear), !Task.isCancelled else { return }
            if Self.made.count > 40 { Self.made = [:] }
            Self.made[id] = (plan, i); image = i
        }
    }
}

private struct ProjectRow: View {
    let building: Building
    var body: some View {
        HStack(spacing: 14) {
            PlanPicture(id: building.id, plan: building.plan).frame(width: 104, height: 84).background(CW.background).clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(building.name).font(.headline).lineLimit(2)
                Text(building.plan.summary).font(.subheadline.monospacedDigit()).foregroundStyle(CW.ink)
                Text(building.createdAt.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(CW.secondary)
            }
        }
    }
}

/// Choix de ce qu'on scanne.
struct ScannerView: View {
    @Environment(AppModel.self) private var app
    @State private var isErasing = false
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let d = app.survey.draft { interrupted(d) }
                card("Bâtiment", "Plan coté, pièce par pièce, étage par étage", "house.lodge", .plan)
                card("Scan 3D libre", "Pièce, meuble ou objet en couleurs, à regarder sous tous les angles", "cube.transparent", .scan)
                card("Mesurer", "Longueur, hauteur, surface, volume, angle", "ruler", .meter)
                Text(ScanModel.isSupported ? "La marge d'erreur est toujours affichée : de l'ordre du centimètre pour un objet proche, de quelques centimètres pour un mur. Plans et mesures gardés se retrouvent dans Projets." : "Il faut un iPhone avec LiDAR : modèles Pro. Les plans déjà gardés restent lisibles dans Projets.")
                    .font(.caption).foregroundStyle(CW.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }.padding()
        }
        .background(CW.background).navigationTitle("Scanner")
        .navigationDestination(for: Door.self) { d in
            Group {
                switch d.kind {
                case .plan: ScanView(survey: app.survey)
                case .scan: FreeScanView(survey: app.survey)
                case .resume: FreeScanView(survey: app.survey, isResuming: true)
                case .meter: MeterView(survey: app.survey)
                }
            }.id(d.id)
        }
        .confirmationDialog("Effacer ce scan interrompu ?", isPresented: $isErasing, titleVisibility: .visible) { Button("Effacer", role: .destructive) { app.survey.deleteDraft() } }
    }
    private func interrupted(_ d: Draft) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Scan interrompu", systemImage: "pause.circle.fill").font(.title3.bold()).foregroundStyle(CW.orange)
            Text("\(Units.squareMetres(d.area)) relevés, commencé le \(d.startedAt.formatted(.dateTime.day().month().hour().minute())). Rien n'est perdu.").font(.subheadline).foregroundStyle(CW.secondary)
            HStack {
                Button("Effacer", role: .destructive) { isErasing = true }.buttonStyle(.bordered)
                Button { app.scannerPath.append(Door(.resume)) } label: { Text("Reprendre ce scan").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(CW.surface, in: .rect(cornerRadius: 22))
    }
    private func card(_ title: String, _ detail: String, _ symbol: String, _ kind: Door.Kind) -> some View {
        Button { app.scannerPath.append(Door(kind)) } label: {
            HStack(spacing: 18) {
                Image(systemName: symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(CW.ink)
                    .frame(width: 64, height: 64).background(CW.ink.opacity(0.07), in: .rect(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title3.weight(.semibold)).foregroundStyle(CW.ink)
                    Text(detail).font(.subheadline).foregroundStyle(CW.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(CW.secondary.opacity(0.6))
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 96)
            .background(CW.surface, in: .rect(cornerRadius: 22))
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }
}

// MARK: Bâtiment

struct BuildingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var storey = 0
    @State private var is3D = false
    @State private var isVisiting = false
    @State private var isExploring = false
    @State private var file: ExportFile?
    @State private var preview: URL?
    @State private var name = ""
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var isEditing = false
    @State private var isPlacing = false
    @State private var isReporting = false
    @State private var isFilming = false
    @State private var notes = 0

    var body: some View {
        if let b = app.survey.building(id) { content(b) } else { ContentUnavailableView("Plan supprimé", systemImage: "square.dashed").background(CW.background) }
    }

    private func content(_ b: Building) -> some View {
        shown(List {
            drawing(b.plan).cyberRow()
            summary(b.plan).cyberRow()
            rooms(b.plan).cyberRow()
            Section("Fiche du bâtiment") { AssistantText(title: "Rédiger la fiche") { try await Assistant.sheet(b.plan) }.id(Assistant.figures(b.plan)) }.cyberRow()
            placing(b).cyberRow()
            sharing(b).cyberRow()
            actions(b).cyberRow()
        }, b)
        .navigationTitle(b.name).navigationBarTitleDisplayMode(.inline).cyberScreen()
        .onAppear { notes = app.survey.archive.pins(on: .plan(id)).count }
        .quickLookPreview($preview)
        .alert("Nom du bâtiment", isPresented: $isRenaming) {
            TextField("Nom", text: $name)
            Button("Enregistrer") { let n = name.trimmingCharacters(in: .whitespacesAndNewlines); if !n.isEmpty { app.survey.change(id) { $0.name = String(n.prefix(60)) } } }
            Button("Annuler", role: .cancel) {}
        }
        .confirmationDialog("Supprimer ce plan ? Il n'existe que sur cet iPhone.", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { app.survey.delete(id); dismiss() }
        }
    }
    /// Feuilles et écrans ouverts depuis la fiche : à part, pour que le compilateur suive.
    private func shown(_ v: some View, _ b: Building) -> some View {
        v
        .sheet(item: $file) { ShareSheet(file: $0) }
        .sheet(isPresented: $isReporting) { ReportSheet(building: b) }
        .sheet(isPresented: $isFilming) { FilmSheet(name: b.name, moves: [.turn, .rooms]) { m, ratio in await Dollhouse.film(b.plan, storey: nil, m, ratio: ratio) } }
        .fullScreenCover(isPresented: $isEditing) { NavigationStack { PlanEditView(building: b, storey: storey) } }
        .fullScreenCover(isPresented: $isExploring) { NavigationStack { HouseView(building: b.id, storey: b.plan.storeys.count > 1 ? storey : nil) } }
        .fullScreenCover(isPresented: $isVisiting) { NavigationStack { PlanWalkView(plan: b.plan, storey: storey) } }
        .fullScreenCover(isPresented: $isPlacing) {
            NavigationStack { GeoEditor(footprint: Footprint(b.plan), place: b.plan.place) { g in app.survey.change(id) { if let g { $0.plan.setPlace(g) } else { $0.plan.forgetPlace() } } } }
        }
    }
    private func drawing(_ p: FloorPlan) -> some View {
        Section {
            Picker("Vue", selection: $is3D) { Text("Plan").tag(false); Text("3D").tag(true) }.pickerStyle(.segmented).listRowSeparator(.hidden)
            if p.storeys.count > 1 { Picker("Niveau", selection: $storey) { ForEach(p.storeys, id: \.self) { Text("Niveau \($0 + 1)").tag($0) } }.pickerStyle(.segmented).listRowSeparator(.hidden) }
            Group { if is3D { HouseCard(plan: p, storey: p.storeys.count > 1 ? storey : nil) } else { PlanCanvas(plan: p, storey: storey) } }.frame(height: 340).listRowSeparator(.hidden)
            Button { isExploring = true } label: { HStack { Image(systemName: "cube").accessibilityHidden(true); Text("Ouvrir la maquette") }.frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).listRowSeparator(.hidden)
            HStack {
                Button { isEditing = true } label: { Label("Modifier", systemImage: "pencil.and.ruler").frame(maxWidth: .infinity) }.accessibilityLabel("Modifier le plan")
                Button { isVisiting = true } label: { Label("Visiter", systemImage: "figure.walk").frame(maxWidth: .infinity) }
            }.buttonStyle(.bordered).controlSize(.large)
        }
    }
    private func summary(_ p: FloorPlan) -> some View {
        Section {
            fact("Surface", Units.squareMetres(p.area), p.areaMarginText)
            if p.tallArea().low >= 0.05 { fact("Sans le sol sous 1,80 m", Units.squareMetres(p.tallArea().area), "indicatif : ne remplace pas un mesurage loi Carrez") }
            ForEach(p.storeys.dropFirst(), id: \.self) { s in
                climb(p, to: s)
            }
            NavigationLink { PrecisionSheet(plan: p) } label: { fact("Fiche de précision", p.sheet[0].value, "murs remesurés au LiDAR") }
            NavigationLink { TakeoffView(plan: p) } label: { fact("Métré", Units.squareMetres(p.takeoffs.reduce(0) { $0 + $1.walls }) + " de murs", "peinture, sol, plinthes, ouvertures") }
            NavigationLink { QuoteView(building: id) } label: { LabeledContent { if let b = app.survey.building(id), let t = b.quote?.totals(b).all, t > 0 { Text(Units.euros(t)).monospacedDigit() } } label: { Label("Estimer des travaux", systemImage: "eurosign") } }
            NavigationLink { PlanNotesView(building: id, storey: storey) } label: { Label("Notes et photos", systemImage: "mappin.and.ellipse").badge(notes) }
            NavigationLink { FitView(plan: p, storey: storey) } label: { Label("Ce meuble passe-t-il ?", systemImage: "sofa") }
            ForEach(p.checks) { c in
                check(p, c)
            }
            if !p.checks.isEmpty { Button("Annuler mes mesures", systemImage: "arrow.uturn.backward") { app.survey.change(id) { $0.plan.removeChecks() } } }
        } header: { Text("Ensemble") } footer: { Text(tip(p)) }
    }
    private func check(_ p: FloorPlan, _ c: FloorPlan.Check) -> some View {
        HStack {
            Label(p.title(of: c.target), systemImage: c.isDoubtful ? "exclamationmark.triangle" : "checkmark.seal").foregroundStyle(c.isDoubtful ? CW.orange : CW.ink)
            Spacer()
            VStack(alignment: .trailing) {
                Text(Units.metres(c.actual)).font(.body.monospacedDigit().bold()).foregroundStyle(CW.ink)
                Text(c.isDoubtful ? "contredit le reste : remesurez" : "scanné : \(Units.metres(c.measured))").font(.caption2).foregroundStyle(c.isDoubtful ? CW.orange : CW.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
    private func tip(_ p: FloorPlan) -> String {
        let source = p.precision == nil ? "Murs tels que relevés par Apple, sans remesure au LiDAR. " : ""
        return source + "La marge tient dans environ 9 cas sur 10. " + (!p.isScaled ? "Pour plus de précision, mesurez un grand mur au laser ou au mètre, puis indiquez sa longueur dans sa pièce : tout le plan s'ajuste, et les scans suivants aussi." : "Une deuxième vraie mesure, dans l'autre sens ou dans une autre pièce, réduit encore les marges.")
    }
    private func rooms(_ p: FloorPlan) -> some View {
        Section("Pièces") {
            ForEach(p.rooms) { r in
                NavigationLink { RoomView(building: id, room: r.id) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(r.name)
                            if !r.isComplete { Label("Contour incomplet", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(CW.orange) }
                        }
                        Spacer()
                        Text(Units.squareMetres(r.area)).monospacedDigit().foregroundStyle(CW.ink)
                    }
                }
            }
        }
    }
    private func placing(_ b: Building) -> some View {
        Section {
            if let g = b.plan.place {
                PlaceMap(footprint: Footprint(b.plan), place: g).frame(height: 200).clipShape(.rect(cornerRadius: 12)).id("\(g.latitude) \(g.longitude) \(g.heading ?? 0)").accessibilityLabel("Le plan sur la photo aérienne")
                Text(g.summary).font(.callout).foregroundStyle(CW.secondary)
            }
            Button(b.plan.place == nil ? "Poser le plan sur la carte" : "Corriger l'endroit", systemImage: "map") { isPlacing = true }
        } header: { Text("Endroit") } footer: { if b.plan.place != nil { Text("L'IFC, le GeoJSON et le KML portent cet endroit : ils disent où se trouve le bâtiment.") } }
    }
    private func model(_ b: Building, _ k: HouseFile) {
        Task { do { file = try await Dollhouse.file(b.plan, as: k, name: b.name) } catch { app.survey.report(error.localizedDescription) } }
    }
    private func sharing(_ b: Building) -> some View {
        Section("Partager") {
            Button("Dossier complet (PDF)", systemImage: "doc.richtext") { isReporting = true }
            Button("Vidéo de la maquette", systemImage: "video") { isFilming = true }
            export("Plan coté (PDF)", "doc.text") {
                let board = PinBoard(app.survey.archive, .plan(id))
                return app.survey.export("\(b.name).pdf", PlanDrawing.pdf(b, pins: board.pins, picture: board.picture))
            }
            export("Dessin technique (DXF)", "ruler") { app.survey.export("\(b.name).dxf", Data(b.plan.dxf.utf8)) }
            export("Plan vectoriel (SVG)", "scribble.variable") { app.survey.export("\(b.name)-niveau-\(storey + 1).svg", Data(b.plan.svg(storey: storey, name: b.name).utf8)) }
            export("Maquette d'architecte (IFC)", "building.2") { app.survey.export("\(b.name).ifc", b.ifc) }
            export("Sweet Home 3D (SH3D)", "house") { app.survey.exportSweetHome(b) }
            if b.plan.place != nil {
                export("Carte (GeoJSON)", "map") { app.survey.export("\(b.name).geojson", b.plan.geojson(name: b.name) ?? Data()) }
                export("Google Earth (KML)", "globe.europe.africa") { app.survey.export("\(b.name).kml", b.plan.kml(name: b.name) ?? Data()) }
            }
            export("Tableau des mesures (CSV)", "tablecells") { app.survey.export("\(b.name).csv", Data("\u{FEFF}\(b.plan.csv)".utf8)) }
            export("Plan en image (PNG)", "photo") { PlanDrawing.picture(b.plan, storey: storey, name: b.name).flatMap { d in app.survey.export("\(b.name)-niveau-\(storey + 1).png", d) } }
            Button("Maquette meublée (OBJ)", systemImage: "cube") { model(b, .obj) }
            Button("Maquette meublée (USDZ)", systemImage: "cube.transparent") { model(b, .usdz) }
            if app.survey.archive.hasRecording(id) { export("Relevé brut du LiDAR (sans photo)", "point.3.connected.trianglepath.dotted") { app.survey.exportRecording(b) } }
            if app.survey.archive.hasModel(id) {
                export("Modèle 3D d'Apple (USDZ)", "cube.transparent") { app.survey.exportModel(b) }
                Button("Voir le modèle chez vous, en vrai", systemImage: "arkit") { preview = app.survey.archive.model(id) }
            }
        }
    }
    private func actions(_ b: Building) -> some View {
        Section {
            Button("Placer ici sur la carte", systemImage: "mappin.and.ellipse") { Task { await app.map.dropHere(name: b.name, note: "Plan 3D, \(Units.squareMetres(b.plan.area))") } }
            Button("Renommer", systemImage: "pencil") { name = b.name; isRenaming = true }
            Button("Supprimer", systemImage: "trash", role: .destructive) { isDeleting = true }
        } footer: { Text("Ce plan reste sur cet iPhone. Il décrit l'intérieur d'un lieu : ne le partagez qu'avec des personnes de confiance.") }
    }
    @ViewBuilder private func climb(_ p: FloorPlan, to s: Int) -> some View {
        if let c = p.climb(to: s) {
            let margin = "± " + Units.centimetres(p.margin(length: c.scan))
            fact("Du niveau \(s) au \(s + 1)", Units.metres(c.scan), c.barometer.map { "\(margin) · baromètre : \(Units.number($0, 1)) m" } ?? margin)
        }
    }
    private func fact(_ title: String, _ value: String, _ detail: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            VStack(alignment: .trailing) {
                Text(value).font(.body.monospacedDigit().bold()).foregroundStyle(CW.ink)
                Text(detail).font(.caption2).foregroundStyle(CW.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
    private func export(_ title: String, _ symbol: String, _ make: @escaping () -> ExportFile?) -> some View { Button(title, systemImage: symbol) { file = make() } }
}

struct RoomView: View {
    @Environment(AppModel.self) private var app
    let building: UUID, room: UUID
    @State private var selected: UUID?
    @State private var name = ""
    @State private var actual = ""
    /// Mur ou pièce dont la vraie mesure est demandée.
    @State private var target: UUID?
    @State private var isCorrecting = false

    var body: some View {
        if let p = app.survey.building(building)?.plan, let r = p.rooms.first(where: { $0.id == room }) { content(p, r) }
    }
    private func content(_ p: FloorPlan, _ r: FloorPlan.Room) -> some View {
        List {
            Section { PlanCanvas(plan: p, storey: r.storey, selected: selected).frame(height: 260) }.cyberRow()
            Section("Pièce") {
                HStack {
                    TextField("Nom", text: $name).onSubmit(rename)
                    Menu { ForEach(Self.names, id: \.self) { n in Button(n) { name = n; rename() } } } label: { Image(systemName: "list.bullet") }.accessibilityLabel("Choisir un nom")
                }
                LabeledContent("Surface", value: "\(Units.squareMetres(r.area)) \(p.marginText(area: r.id))")
                LabeledContent("Hauteur", value: "\(Units.metres(r.height)) ± \(Units.centimetres(p.margin(height: r.id)))")
                LabeledContent("Périmètre", value: Units.metres(r.perimeter))
                LabeledContent("Volume", value: Units.cubicMetres(p.volume(of: r)))
                if let h = p.headroom(of: r.id) {
                    LabeledContent("Plafond", value: "de \(Units.metres(h.lowest)) à \(Units.metres(h.highest))" + (h.slope.map { ", pente \(Units.number($0, 0))°" } ?? ""))
                    LabeledContent("Sol sous 1,80 m", value: "\(Units.squareMetres(h.low)) ± \(Units.squareMetres(max(0.1, h.margin)))")
                    LabeledContent("Surface restante", value: Units.squareMetres(r.area - h.low))
                }
                Button("J'ai mesuré la hauteur", systemImage: "arrow.up.and.down") { ask(r.id) }.accessibilityHint("Scannée : \(Units.metres(r.height))")
                if !r.isComplete { Text("Il manque un mur : la surface est approchée. Rescannez la pièce pour un contour fermé.").font(.caption).foregroundStyle(CW.orange) }
            }.cyberRow()
            Section {
                ForEach(Array(p.walls(of: room).enumerated()), id: \.element.id) { i, w in
                    Button { selected = w.id } label: {
                        HStack {
                            Text("Mur \(i + 1)").foregroundStyle(CW.ink)
                            if let n = note(p, w) { Text(n).font(.caption).foregroundStyle(CW.orange) }
                            if let f = p.flaws(of: w.id).first { Text(f).font(.caption).foregroundStyle(CW.orange) }
                            if p.checks.contains(where: { $0.target == w.id }) { Image(systemName: "checkmark.seal").foregroundStyle(CW.tint).accessibilityLabel("vérifié") }
                            Spacer()
                            Text(Units.metres(w.length)).monospacedDigit().foregroundStyle(CW.ink)
                            Text(p.marginText(wall: w.id)).font(.caption).foregroundStyle(CW.secondary)
                        }
                    }.listRowBackground(selected == w.id ? CW.tint.opacity(0.15) : CW.surface)
                }
                if let w = p.walls.first(where: { $0.id == selected && $0.room == room }), let f = p.front(of: w.id) { FrontCard(front: f) }
                if let w = p.walls.first(where: { $0.id == selected && $0.room == room }), let r = p.reliefs[w.id] { ReliefCard(relief: r, notes: p.flaws(of: w.id), holes: p.holes(in: w.id)) }
                if let w = p.walls.first(where: { $0.id == selected && !$0.isCurved }) { Button("J'ai mesuré ce mur", systemImage: "ruler") { ask(w.id) }.accessibilityHint("Scanné : \(Units.metres(w.length))"); LaserRow() }
            } header: { Text("Murs") } footer: { Text("Touchez un mur pour le repérer sur le plan et voir ses défauts. « Deux surfaces » : un meuble ou un renfoncement cache peut-être le vrai mur, sa marge est plus large.") }.listRowSeparatorTint(CW.stroke)
            if p.precision != nil || p.reliefs[room] != nil {
                Section {
                    if let r = p.reliefs[room] { ReliefCard(relief: r, notes: p.flaws(of: room), outline: p.rooms.first { $0.id == room }?.outline ?? []) }
                    else { Text("Sol pas assez vu. Au prochain scan, visez aussi le sol en marchant.").font(.caption).foregroundStyle(CW.secondary) }
                } header: { Text("Sol") } footer: { Text("Creux et bosses d'au moins 1 cm, à confirmer avec une grande règle. Un meuble ou un tapis peut se voir comme une bosse.") }.cyberRow()
            }
            let holes = p.openings.filter { $0.room == room }
            let fixtures = p.fixtures.filter { $0.room == room }
            if !fixtures.isEmpty {
                Section("Équipements") {
                    ForEach(fixtures) { f in
                        LabeledContent { Text("à \(Units.metres(f.height)) du sol").monospacedDigit() } label: { Text(f.kind.title); if !f.note.isEmpty { Text(f.note) } }
                    }
                }.cyberRow()
            }
            if !holes.isEmpty {
                Section {
                    ForEach(holes) { o in
                        Button { ask(o.id) } label: {
                            HStack {
                                Text(o.kind.title).foregroundStyle(CW.ink)
                                if p.checks.contains(where: { $0.target == o.id }) { Image(systemName: "checkmark.seal").foregroundStyle(CW.tint).accessibilityLabel("vérifié") }
                                Spacer()
                                Text("\(Units.metres(o.width)) × \(Units.metres(o.height))").monospacedDigit().foregroundStyle(CW.ink)
                                Text(p.marginText(opening: o)).font(.caption).foregroundStyle(CW.secondary)
                            }
                        }.accessibilityHint("Saisir sa vraie largeur")
                    }
                } header: { Text("Ouvertures") } footer: { Text("Largeur × hauteur, relevées par le scan d'Apple. Touchez une ouverture pour saisir sa vraie largeur.") }.cyberRow()
            }
            let items = Dictionary(grouping: p.items.filter { $0.room == room }, by: { p.title(of: $0) }), names = items.keys.sorted()
            if !items.isEmpty { Section("Reconnu par l'iPhone") { ForEach(names, id: \.self) { LabeledContent($0, value: "\(items[$0]?.count ?? 0)") } }.cyberRow() }
        }
        .navigationTitle(r.name).navigationBarTitleDisplayMode(.inline).cyberScreen()
        .onAppear { name = r.name }
        .onDisappear(perform: rename)
        // Un mur est choisi, ou une mesure est demandée : le télémètre la remplit.
        .onChange(of: app.laser.reading) { _, r in
            guard let r, let id = isCorrecting ? target : p.walls.first(where: { $0.id == selected && $0.room == room && !$0.isCurved })?.id else { return }
            target = id; actual = LaserModel.text(r.metres); isCorrecting = true
        }
        .alert("Longueur vérifiée", isPresented: $isCorrecting) {
            TextField("En mètres, par exemple 4,25", text: $actual).keyboardType(.decimalPad)
            Button("Corriger", action: correct)
            Button("Annuler", role: .cancel) {}
        } message: { Text(p.openings.contains { $0.id == target } ? "Mesurez la largeur de l'ouverture, d'un bord à l'autre. Seule cette ouverture change." : "Mesurez d'une face à l'autre, sans la plinthe. Tout le plan s'ajustera à cette longueur.") }
    }
    private static let names = ["Entrée", "Salon", "Séjour", "Cuisine", "Salle à manger", "Chambre", "Bureau", "Salle de bain", "Salle d'eau", "WC", "Couloir", "Dressing", "Cellier", "Buanderie", "Garage", "Cave", "Combles", "Terrasse"]
    private func rename() {
        guard let old = app.survey.building(building)?.plan.rooms.first(where: { $0.id == room })?.name, old != name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        app.survey.change(building) { $0.plan.rename(room, to: name) }
    }
    private func ask(_ id: UUID) { target = id; actual = ""; isCorrecting = true }
    private func note(_ p: FloorPlan, _ w: FloorPlan.Wall) -> String? {
        if !w.isSure { return "incertain" }
        guard p.precision != nil else { return nil }
        return switch p.survey(of: w.id) { case .asScanned: "peu vu"; case .ambiguous: "deux surfaces"; case .remeasured: nil }
    }
    private func correct() {
        guard let target else { return }
        guard let v = Double(actual.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) else { return app.survey.report("Longueur illisible. Écrivez-la en mètres, par exemple 4,25.") }
        app.survey.change(building) { try $0.plan.check(target, actual: v) }
    }
}

// MARK: Scan

struct Hosted<V: UIView>: UIViewRepresentable {
    let view: V
    func makeUIView(context: Context) -> V { view }
    func updateUIView(_ v: V, context: Context) {}
}

/// Consigne en cours, au-dessus de l'image.
/// L'image derrière est souvent un mur blanc éclairé : les textes restent lisibles dessus.
extension View {
    func overCamera(_ shape: some Shape) -> some View { background(.black.opacity(0.62), in: shape).background(.ultraThinMaterial, in: shape).environment(\.colorScheme, .dark) }
    /// Bouton principal posé sur l'image : blanc, comme dans les apps Appareil photo et Mesures.
    func cameraButton() -> some View { buttonStyle(.borderedProminent).controlSize(.large).tint(.white).foregroundStyle(.black) }
    /// Écran de caméra : barre du haut lisible sur l'image, quel que soit le réglage clair ou sombre.
    func cameraScreen() -> some View { toolbarColorScheme(.dark, for: .navigationBar).toolbar(.hidden, for: .tabBar) }
}
struct TopShade: View {
    var body: some View {
        LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom).frame(height: 200)
            .frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct AdviceBanner: View {
    let text: String?, isUrgent: Bool
    var body: some View {
        if let text {
            Label(text, systemImage: isUrgent ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.headline).padding(.horizontal, 16).padding(.vertical, 10)
                .foregroundStyle(isUrgent ? .black : .white).background(isUrgent ? .yellow : .black.opacity(0.7), in: .capsule)
                .padding(.horizontal).transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

struct ScanView: View {
    @State private var model: ScanModel
    @State private var voice = VoiceGuide()
    init(survey: SurveyModel) { _model = State(initialValue: ScanModel(survey)) }

    var body: some View {
        if let id = model.finished { BuildingView(id: id) }
        else if ScanModel.isSupported || model.isDemonstration { camera }
        else { NoLiDAR(what: "Le scan") }
    }
    private var isWorking: Bool { if case .working = model.phase { true } else { false } }
    private var camera: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            #if canImport(RoomPlan) && !targetEnvironment(simulator)
            Hosted(view: model.view).ignoresSafeArea()
            #endif
            TopShade()
            VStack {
                AdviceBanner(text: model.advice?.text, isUrgent: model.advice?.isUrgent ?? false)
                Spacer()
                panel
            }.animation(.snappy, value: model.advice?.text)
        }
        .navigationTitle("Pièce \(model.rooms.count + 1)").navigationBarTitleDisplayMode(.inline).cameraScreen()
        .navigationBarBackButtonHidden(isWorking)
        .onAppear { model.appear() }
        .onDisappear { model.disappear(); voice.stop() }
        .onChange(of: model.advice) { _, a in voice.say(a) }
        .sensoryFeedback(.warning, trigger: model.advice?.text) { _, new in new != nil && model.advice?.isUrgent == true }
        .sensoryFeedback(.success, trigger: model.rooms.count)
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
            switch model.phase {
            case .ready where model.rooms.isEmpty:
                Text("Avant de commencer").font(.headline)
                Text("Allumez les lumières et ouvrez les portes. Tenez l'iPhone debout, faites lentement deux tours de la pièce en visant les murs du sol au plafond : le second corrige le premier. 9 × 9 m et 5 minutes au plus par pièce.").font(.callout).foregroundStyle(CW.secondary)
                VoiceToggle()
                PlaceToggle(finder: model.survey.finder)
                main("Scanner la pièce", "viewfinder") { Task { await model.startRoom() } }
            case .ready:
                Text("\(model.rooms.count) pièce\(model.rooms.count > 1 ? "s" : "") sur le plan").font(.headline)
                Text("Gardez l'app ouverte et marchez jusqu'à la pièce suivante, iPhone devant vous : c'est ainsi que les pièces s'assemblent.").font(.callout).foregroundStyle(CW.secondary)
                main("Scanner la pièce suivante", "viewfinder") { Task { await model.startRoom() } }
                Button { Task { await model.finishBuilding() } } label: { Label("Terminer le plan", systemImage: "flag.checkered").frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
            case .scanning:
                HStack {
                    Text(model.summary).font(.headline).contentTransition(.numericText())
                    Spacer()
                    PlaceBadge(finder: model.survey.finder)
                    if let s = model.startedAt { Text(s, style: .timer).monospacedDigit().foregroundStyle(CW.secondary) }
                }
                main("Pièce finie", "checkmark") { model.finishRoom() }
                Button("Recommencer cette pièce", systemImage: "arrow.counterclockwise") { model.restartRoom() }.font(.callout).frame(maxWidth: .infinity)
            case .working(let what):
                HStack(spacing: 12) { ProgressView(); Text("\(what)…").font(.headline) }.frame(maxWidth: .infinity).padding(.vertical, 8)
            }
        }
        .padding().overCamera(.rect(cornerRadius: 22)).padding()
    }
    private func main(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).fontWeight(.semibold).frame(maxWidth: .infinity) }.cameraButton()
    }
}

struct NoLiDAR: View {
    let what: String
    var body: some View {
        ContentUnavailableView("LiDAR absent", systemImage: "viewfinder", description: Text("\(what) demande un iPhone Pro, avec son LiDAR.")).background(CW.background)
    }
}

// MARK: Mètre

struct MeterView: View {
    @State private var model: MeterModel
    @State private var name = ""
    @State private var isKeeping = false
    init(survey: SurveyModel) { _model = State(initialValue: MeterModel(survey)) }

    var body: some View {
        if MeterModel.isSupported || model.isDemonstration { camera } else { NoLiDAR(what: "Le mètre") }
    }
    private var camera: some View {
        ZStack {
            // Le viseur est centré sur l'image, pas sur la zone sûre : c'est ce point-là que le LiDAR lit.
            Hosted(view: model.view).overlay { crosshair }.ignoresSafeArea()
            TopShade()
            VStack {
                kinds
                AdviceBanner(text: advice, isUrgent: model.problem != nil)
                Spacer()
                panel
            }
        }
        .navigationTitle("Mesurer").navigationBarTitleDisplayMode(.inline).cameraScreen()
        .task {
            await model.appear()
            #if DEBUG
            model.demonstrate()
            #endif
        }
        .onDisappear { model.disappear() }
        .sensoryFeedback(.success, trigger: model.shots.count) { $1 > $0 }
        .sensoryFeedback(.error, trigger: model.problem) { $1 != nil }
        .alert("Garder cette mesure", isPresented: $isKeeping) {
            TextField("Nom, par exemple Porte d'entrée", text: $name)
            Button("Garder") { if let r = model.result { model.survey.keep(r, name: name); model.reset() } }
            Button("Annuler", role: .cancel) {}
        }
    }
    private var isReady: Bool { if case .ready = model.aim { true } else { false } }
    private var advice: String? {
        if let p = model.problem ?? model.aim.advice { return p }
        return model.isOnEdge ? "Bord : visez un peu à l'intérieur" : nil
    }
    private var ring: Color {
        guard isReady else { return Color.white.opacity(0.5) }
        return model.isOnEdge ? CW.orange : .white
    }
    private var crosshair: some View {
        ZStack {
            Circle().stroke(ring, lineWidth: 2).frame(width: model.isTaking ? 26 : 44)
            Circle().fill(.white).frame(width: 5)
        }.shadow(radius: 3).animation(.snappy, value: model.isTaking).accessibilityHidden(true)
    }
    private var kinds: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(MeasureKind.allCases) { k in
                    chip(k)
                }
            }.padding(.horizontal)
        }.scrollIndicators(.hidden).padding(.top, 8)
    }
    private func chip(_ k: MeasureKind) -> some View {
        let isOn = model.kind == k
        return Button { model.kind = k } label: {
            Label(k.title, systemImage: k.symbol).font(.callout).padding(.horizontal, 12).padding(.vertical, 8)
                .foregroundStyle(isOn ? Color.black : Color.white)
                .background(isOn ? .white : .black.opacity(0.62), in: .capsule)
        }.buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
    private func taken(at distance: Double) -> String {
        let n = model.shots.count
        return "Point visé à \(Units.metres(distance)) · \(n) point\(n > 1 ? "s" : "") pris"
    }
    private var trigger: some View {
        let isFull = model.isFull, isBlocked = !isFull && (!isReady || model.isTaking)
        return Button { if isFull { model.reset() } else { model.take() } } label: {
            Image(systemName: isFull ? "arrow.counterclockwise" : "plus").font(.title.bold()).foregroundStyle(.black).frame(width: 76, height: 76).background(.white, in: .circle)
        }.disabled(isBlocked).opacity(isBlocked ? 0.4 : 1).accessibilityLabel(isFull ? "Nouvelle mesure" : "Prendre le point")
    }
    private var panel: some View {
        // Plus pâle : ce que serait la mesure si l'on prenait le point visé.
        let color: Color = model.preview == nil ? .white : .white.opacity(0.7)
        return VStack(spacing: 12) {
            if let shown = model.preview ?? model.result {
                Text(shown.text).font(.system(size: 46, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
                Text(shown.marginText).font(.headline.monospacedDigit()).foregroundStyle(CW.secondary)
            } else { Text(model.kind.advice).font(.headline).multilineTextAlignment(.center).frame(minHeight: 60) }
            if case .ready(let d) = model.aim { Text(taken(at: d)).font(.caption).foregroundStyle(CW.secondary) }
            HStack {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").font(.title2).frame(width: 56, height: 56) }.disabled(model.shots.isEmpty).accessibilityLabel("Annuler le point")
                Spacer()
                trigger
                Spacer()
                Button { name = ""; isKeeping = true } label: { Image(systemName: "square.and.arrow.down").font(.title2).frame(width: 56, height: 56) }.disabled(model.result == nil).accessibilityLabel("Garder la mesure")
            }
        }
        .padding().frame(maxWidth: .infinity).overCamera(.rect(cornerRadius: 22)).padding()
    }
}
