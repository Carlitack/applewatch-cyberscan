import CyberDesign
import QuickLook
import SceneKit
import Survey
import SwiftUI

// MARK: Scan en cours

struct FreeScanView: View {
    let survey: SurveyModel
    /// Continue le brouillon au lieu d'en commencer un.
    var isResuming = false
    @State private var model: FreeScanModel?
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model { FreeScanScreen(model: model) }
        }
        // La caméra ne s'allume qu'à l'ouverture de l'écran, une seule fois.
        .onAppear { if model == nil { model = FreeScanModel(survey, resuming: isResuming ? survey.draft : nil) } }
    }
}

private struct FreeScanScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let model: FreeScanModel
    @State private var isLeaving = false
    @State private var isReplacing = false
    @State private var voice = VoiceGuide()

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
            if model.ring != nil { Circle().stroke(.white, lineWidth: 3).frame(width: 64, height: 64).shadow(radius: 4).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
            VStack {
                AdviceBanner(text: model.advice?.text, isUrgent: model.advice?.isUrgent ?? false)
                HStack(alignment: .top) {
                    if let w = model.way {
                        Image(systemName: "arrow.up").font(.system(size: 54, weight: .heavy)).foregroundStyle(CW.orange).shadow(radius: 6)
                            .rotationEffect(.degrees(w.turn)).animation(.snappy, value: w.turn).accessibilityLabel("Il manque un mur \(w.words)")
                    }
                    Spacer()
                    LiveRoomView(model: model)
                }.padding(.horizontal)
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
                    controls($model.fineness, $model.keepsPhotos)
                }.padding().overCamera(.rect(cornerRadius: 22)).padding()
            }.animation(.snappy, value: model.advice?.text)
        }
        .navigationTitle("Scan 3D").navigationBarTitleDisplayMode(.inline).cameraScreen()
        .navigationBarBackButtonHidden(model.hasStarted)
        .toolbar { if model.hasStarted, model.phase == .scanning || model.phase == .paused { ToolbarItem(placement: .topBarLeading) { Button("Quitter") { model.pause(); isLeaving = true }.tint(.white) } } }
        .confirmationDialog(model.isCompletion ? "Le scan d'origine est gardé dans tous les cas." : "Quitter ce scan ?", isPresented: $isLeaving, titleVisibility: .visible) {
            Button("Continuer plus tard") { dismiss() }
            Button(model.isCompletion ? "Effacer les ajouts" : "Effacer ce scan", role: .destructive) { model.abandon(); dismiss() }
            Button("Rester", role: .cancel) {}
        }
        .confirmationDialog("Un scan interrompu attend. En commencer un autre l'effacera.", isPresented: $isReplacing, titleVisibility: .visible) {
            Button("Effacer et commencer", role: .destructive) { Task { await model.start() } }
            Button("Annuler", role: .cancel) {}
        }
        // Avant de passer à une autre app : iOS peut fermer celle-ci à tout moment.
        .onChange(of: scenePhase) { if scenePhase != .active { model.leaveFront(); shelter() } }
        .task { await model.appear() }
        .onDisappear { model.disappear(); voice.stop() }
        .onChange(of: model.advice) { _, a in voice.say(a) }
        .sensoryFeedback(.impact, trigger: model.ring?.done.count ?? 0) { a, b in b > a }
        .sensoryFeedback(.success, trigger: model.rounds)
        .sensoryFeedback(.warning, trigger: model.advice?.text) { _, new in new != nil && model.advice?.isUrgent == true }
    }
    private func shelter() {
        let app = UIApplication.shared, id = app.beginBackgroundTask(withName: "Scan en cours")
        Task { await model.save(); app.endBackgroundTask(id) }
    }
    @ViewBuilder private func controls(_ fineness: Binding<FreeScanModel.Fineness>, _ photos: Binding<Bool>) -> some View {
        switch model.phase {
        case .ready:
            Picker("Taille", selection: fineness) { ForEach(FreeScanModel.Fineness.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            Text(model.fineness.advice).font(.callout).foregroundStyle(CW.secondary)
            Toggle(isOn: photos) { VStack(alignment: .leading) { Text("Garder les photos"); Text("Pour un rendu net. Elles restent sur cet iPhone.").font(.caption).foregroundStyle(CW.secondary) } }
            VoiceToggle()
            PlaceToggle(finder: model.survey.finder)
            main("Commencer", "viewfinder") { if model.survey.draft != nil { isReplacing = true } else { Task { await model.start() } } }
        case .scanning where model.ring != nil: turning
        case .scanning:
            progress
            Text(model.isPlacing ? "Je cherche l'endroit exact dans le scan déjà fait. Rien ne s'ajoute avant d'être sûr." : "Orange ou sombre : pas encore vu. Clair : relevé. Avec le quadrillage : relevé avec précision.").font(.caption).foregroundStyle(CW.secondary)
            if model.keepsPhotos, model.fineness != .object, !model.isPlacing {
                side(model.rounds == 0 ? "Photo 360° pour la visite" : "Encore une photo 360° (\(model.rounds) faite\(model.rounds > 1 ? "s" : ""))", "pano") { model.beginRing() }.tint(.white)
            }
            HStack {
                side("Pause", "pause.fill") { model.pause() }
                main("Terminer", "checkmark") { Task { await model.finish() } }
            }
        case .paused:
            progress
            if let r = model.room, let s = r.share, !r.holes.isEmpty, !model.isPlacing { Label("\(Int((s * 100).rounded(.down))) % des murs et du sol sont vus. Il reste \(Units.squareMetres(Double(r.holes.count) * LiveRoom.tile * LiveRoom.tile)) en orange.", systemImage: "square.dashed").font(.caption).foregroundStyle(CW.secondary) }
            else if let m = model.map, m.missing >= 1, !model.isPlacing { Label("Environ \(Units.number(m.missing, 0)) m sans mur vu, en orange sur le plan : un mur oublié, ou un passage.", systemImage: "square.dashed").font(.caption).foregroundStyle(CW.secondary) }
            if model.keepsPhotos, !model.isPlacing, let g = model.gallery { Label("\(Int((g.share * 100).rounded(.down))) % de la surface a assez de photos pour un beau rendu.", systemImage: "camera").font(.caption).foregroundStyle(CW.secondary) }
            if model.isPlacing { Text("Pour continuer, revenez là où le scan a déjà été fait, avec la même lumière.").font(.caption).foregroundStyle(CW.secondary) }
            HStack {
                side("Reprendre", "play.fill") { Task { await model.start() } }
                main("Terminer", "checkmark") { Task { await model.finish() } }
            }
        case .working(let what):
            HStack(spacing: 12) { ProgressView(); Text("\(what)…").font(.headline) }.frame(maxWidth: .infinity).padding(.vertical, 8)
        }
    }
    /// Photo 360° : viser les points l'un après l'autre, sans changer de place.
    @ViewBuilder private var turning: some View {
        if let r = model.ring {
            HStack { Text("Photo 360°").font(.headline); Spacer(); Text("\(r.done.count) sur \(r.targets.count)").font(.headline.monospacedDigit()).contentTransition(.numericText()) }
            ProgressView(value: Double(r.done.count), total: Double(r.targets.count)).tint(CW.orange)
            switch r.advice {
            case .aim: Text("Visez le point orange avec le cercle. La photo part toute seule. Tournez autour du téléphone, sans vous déplacer.").font(.callout).foregroundStyle(CW.secondary)
            case .steady: Text("Ne bougez plus…").font(.callout.bold())
            case .back: Text("Revenez au point de départ : le téléphone s'est trop éloigné.").font(.callout.bold()).foregroundStyle(CW.orange)
            }
            side("Arrêter la photo 360°", "xmark") { model.endRing() }
        }
    }
    private var progress: some View {
        HStack {
            Text("\(Units.squareMetres(model.area)) relevés").font(.headline).contentTransition(.numericText())
            Spacer()
            PlaceBadge(finder: model.survey.finder)
            if !model.pins.isEmpty { Label("\(model.pins.count)", systemImage: "mappin.and.ellipse").font(.callout.monospacedDigit()).foregroundStyle(CW.secondary).accessibilityLabel("\(model.pins.count) notes") }
            if model.keepsPhotos { Label("\(model.photos)", systemImage: "camera").font(.callout.monospacedDigit()).foregroundStyle(CW.secondary).accessibilityLabel("\(model.photos) photos") }
            Text(Duration.seconds(model.elapsed), format: .time(pattern: .minuteSecond)).monospacedDigit().foregroundStyle(CW.secondary)
        }
    }
    private func main(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).fontWeight(.semibold).frame(maxWidth: .infinity) }.cameraButton()
    }
    private func side(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
    }
}

// MARK: Scan gardé

extension Capture {
    /// Largeur × profondeur × hauteur, la plus grande des deux premières d'abord.
    var dimensions: String { let s = realSize; return "\(Units.number(max(s.x, s.z), 2)) × \(Units.number(min(s.x, s.z), 2)) × \(Units.metres(s.y))" }
}

struct CaptureRow: View {
    @Environment(AppModel.self) private var app
    let capture: Capture, thumbnail: URL
    var body: some View {
        HStack(spacing: 14) {
            Group {
                // La maquette dit mieux de quelle pièce il s'agit que la photo du scan.
                if let p = app.survey.building(capture.id)?.plan { PlanPicture(id: capture.id, plan: p) }
                else if let i = UIImage(contentsOfFile: thumbnail.path) { Image(uiImage: i).resizable().scaledToFill() }
                else { Image(systemName: "cube.transparent").font(.title).foregroundStyle(CW.tint) }
            }.frame(width: 104, height: 84).background(CW.background).clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(capture.name).font(.headline).lineLimit(2)
                Text(capture.dimensions).font(.subheadline.monospacedDigit()).foregroundStyle(CW.ink)
                Text(capture.createdAt.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(CW.secondary)
            }
        }
    }
}

struct CaptureView: View {
    private enum Side: String, CaseIterable { case plan = "Plan 3D", visit = "Visite", scan = "Scan" }
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var scene = SkinScene()
    @State private var name = ""
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var isKeeping = false
    @State private var isRuling = false
    @State private var actual = ""
    @State private var isSettling = false
    @State private var file: ExportFile?
    @State private var shot: MarkupShot?
    @State private var isExporting = false
    @State private var isEditing = false
    @State private var isPlacing = false
    @State private var isOpening = false
    @State private var isCompleting = false
    @State private var isWaiting = false
    @State private var augmented: URL?
    @State private var walk = WalkModel()
    @State private var tour = VisitModel()
    private var isInside: Bool { walk.isWalking || tour.isOn }
    @State private var board: PinBoard?
    @State private var note: Pin?
    @State private var isListing = false
    @State private var isPinning = false
    @State private var isJoining = false
    @State private var isComparing = false
    @State private var isTerrain = false
    @State private var isPrinting = false
    @State private var isViewing = false
    @State private var isHiding = false
    @State private var hidden: Int?
    @State private var isDeveloping = false
    @State private var isFilming = false
    @State private var isLight = false
    /// Le plan d'abord, quand il existe : c'est lui qui montre le mieux la pièce.
    @State private var chosen: Side?
    private var side: Side { chosen ?? (app.survey.building(id) == nil ? .scan : .plan) }
    /// Un autre scan de la même pièce, trouvé par l'app.
    @State private var twin: Capture?
    @State private var isUniting = false
    /// Type de mesure et coupe : utiles de temps en temps, rangés le reste du temps.
    @AppStorage("scanAdvanced") private var isAdvanced = false
    @AppStorage(Backdrop.key) private var backdrop = Backdrop.system.rawValue

    var body: some View {
        if let c = app.survey.capture(id) {
            Group {
                switch side {
                case .plan: plan(c)
                case .visit: TourView(capture: c, leave: { chosen = .plan }, complete: { chosen = .scan; complete(c) })
                case .scan: content(c)
                }
            }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !isInside {
                        Picker("Vue", selection: Binding { side } set: { chosen = $0 }) { ForEach(Side.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8).background(CW.background)
                        if let twin, side != .visit { same(c, twin) }
                    }
                }
                // Le choix ne change pas tout seul si le plan arrive pendant qu'on regarde.
                .onAppear { if chosen == nil { chosen = side } }
                .task { await findTwin(c) }
                .fullScreenCover(isPresented: $isUniting, onDismiss: { if app.survey.capture(id) != nil { twin = nil } }) { NavigationStack { JoinView(c, with: twin) } }
        } else { ContentUnavailableView("Scan supprimé", systemImage: "cube.transparent").background(CW.background) }
    }
    private func same(_ c: Capture, _ o: Capture) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "square.on.square").font(.title3).foregroundStyle(CW.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text("Même pièce que « \(o.name) »").font(.subheadline.bold()).lineLimit(2); Text("Réunis, les deux scans se complètent.").font(.caption).foregroundStyle(CW.secondary) }
            Spacer(minLength: 0)
            Button("Réunir") { isUniting = true }.buttonStyle(.borderedProminent)
            Button("Ignorer", systemImage: "xmark") { app.survey.settle(c, o); twin = nil }.labelStyle(.iconOnly).foregroundStyle(CW.secondary)
        }.padding(12).background(CW.surface, in: .rect(cornerRadius: 16)).padding(.horizontal).padding(.bottom, 8)
    }
    /// Après l'amélioration du scan, qui a besoin de tout l'iPhone.
    private func findTwin(_ c: Capture) async {
        repeat { try? await Task.sleep(for: .seconds(4)) } while !Task.isCancelled && app.survey.improving != nil
        guard !Task.isCancelled, twin == nil else { return }
        let found = await app.survey.twin(of: c)
        if !Task.isCancelled { withAnimation { twin = found } }
    }
    /// La pièce en volume : murs, portes et meubles reconnus pendant le scan, à mesurer et à retoucher.
    @ViewBuilder private func plan(_ c: Capture) -> some View {
        if app.survey.building(id) != nil { HouseView(building: id, storey: nil, isInScan: true).toolbar(.hidden, for: .tabBar) }
        else {
            ContentUnavailableView {
                Label("Pas encore de plan 3D", systemImage: "cube.transparent")
            } description: {
                Text(c.voxel < 0.008 ? "Un objet seul n'a pas de murs. Scannez une pièce pour obtenir son plan." : "Les murs et les meubles de ce scan n'ont pas été gardés, ou pas reconnus. Complétez-le en visant chaque mur, du sol au plafond : le plan se fera à la fin.")
            } actions: {
                if c.voxel >= 0.008, app.survey.archive.canExtend(id) { Button("Compléter ce scan", systemImage: "plus.viewfinder") { chosen = .scan; complete(c) }.buttonStyle(.borderedProminent) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(CW.background)
            .navigationTitle(c.name).navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
        }
    }
    private func content(_ c: Capture) -> some View { studied(noted(screen(c), c), c) }
    /// Outils qui partent du scan sans le changer, et le télémètre.
    private func studied(_ v: some View, _ c: Capture) -> some View {
        v
        .fullScreenCover(isPresented: $isComparing) { NavigationStack { CompareView(c) } }
        .fullScreenCover(isPresented: $isTerrain) { NavigationStack { TerrainView(c) } }
        .fullScreenCover(isPresented: $isPrinting) { NavigationStack { PrintView(c) } }
        .fullScreenCover(isPresented: $isViewing) { NavigationStack { ViewsView(c) } }
        // Une longueur est choisie sur le scan : la mesure du télémètre la remplit, la personne n'a plus qu'à confirmer.
        .onChange(of: app.laser.reading) { _, r in
            guard let r, scene.length != nil, !isSettling, !isKeeping, !isRenaming else { return }
            actual = LaserModel.text(r.metres); isRuling = true
        }
    }
    /// Notes, réunion et visages : à part, pour que le compilateur suive.
    private func noted(_ v: some View, _ c: Capture) -> some View {
        v
        .fullScreenCover(isPresented: $isJoining) { NavigationStack { JoinView(c) } }
        .sheet(item: $shot) { MarkupSheet(shot: $0) }
        .sheet(isPresented: $isFilming) { FilmSheet(name: c.name, moves: [.turn, .path]) { m, ratio in film(c, m, ratio) } }
        .sheet(isPresented: $isDeveloping, onDismiss: { app.survey.setFinish(id, scene.finish == scene.automatic ? nil : scene.finish) }) { FinishSheet(scene: scene) }
        .sheet(isPresented: $isListing) { if let board { NavigationStack { ScanNotesView(board: board, add: { scene.clear(); isPinning = true }, open: { n in Task { try? await Task.sleep(for: .milliseconds(400)); note = n } }) } } }
        .sheet(item: $note, onDismiss: showNotes) { n in if let board { NavigationStack { PinEditor(board: board, pin: n) } } }
        .confirmationDialog("Flouter les visages des photos de ce scan ? C'est définitif.", isPresented: $isHiding, titleVisibility: .visible) { Button("Flouter", role: .destructive) { settle { hidden = await app.survey.hideFaces(c); return hidden != nil } } }
        .alert(hidden == 0 ? "Aucun visage trouvé" : "Visages floutés : \(hidden ?? 0)", isPresented: Binding { hidden != nil } set: { if !$0 { hidden = nil } }) { Button("OK") {} } message: { Text("L'iPhone peut manquer un visage de côté ou flou : regardez les photos avant de partager.") }
    }
    private func screen(_ c: Capture) -> some View {
        ZStack {
            Rectangle().fill((Backdrop(rawValue: backdrop) ?? .system).fill).ignoresSafeArea()
            if scene.isReady {
                Hosted(view: scene.view).gesture(SpatialTapGesture().onEnded { tap($0.location, c) })
                    .overlay { if walk.isWalking { WalkPad(model: walk) } else if tour.isOn { VisitPad(model: tour) { scene.touch($0) } } }
                    .overlay(alignment: .topTrailing) { if !isInside { visits(c) } }
                    .overlay(alignment: .topLeading) { if !isInside { notes } }
                    .overlay(alignment: .top) { if scene.isPosing, scene.hasPhotos { HStack(spacing: 8) { ProgressView(); Text("Amélioration du scan…").font(.callout) }.padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: .capsule).padding(.top, 8).allowsHitTesting(false) } }
                    .ignoresSafeArea(edges: .horizontal)
            }
            else if let p = scene.problem { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(p)) }
            else { ProgressView("Ouverture du scan…") }
        }
        .safeAreaInset(edge: .bottom) { if walk.isWalking { WalkPanel(model: walk) } else if tour.isOn { VisitPanel(model: tour, scene: scene) } else if scene.isReady { panel(c) } }
        .navigationTitle(c.name).navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
        .toolbar {
            Menu {
                if scene.hasPhotos { Section("Avec les photos") { ForEach(PhotoFormat.allCases) { f in Button { export(c, f) } label: { Text(f.title); Text(f.detail) } } } }
                if let board, !board.pins.isEmpty { Section("Notes") { Button("Notes et photos (PDF)") { file = app.survey.export("\(c.name) - notes.pdf", PlanDrawing.notes(of: c, board.pins, picture: board.picture)) } } }
                Section("Surface seule, en mètres") { Toggle("Copie légère", systemImage: "leaf", isOn: $isLight); ForEach(Skin.Format.allCases) { f in Button { export(c, f) } label: { Text(f.title); Text(c.place != nil && (f == .las || f == .laz) ? "\(f.detail). Avec l'endroit" : f.detail) } } }
            } label: { if isExporting { ProgressView() } else { Label("Partager", systemImage: "square.and.arrow.up") } }.disabled(!scene.isReady || isExporting || isInside)
            Menu {
                if scene.hasPhotos { Button("Voir en réalité augmentée", systemImage: "arkit") { augment(c) }.disabled(isExporting) }
                Button("Photo à annoter", systemImage: "pencil.tip.crop.circle") { shot = MarkupShot(name: c.name, image: scene.photo(on: Backdrop(rawValue: backdrop) ?? .system)) }.disabled(!scene.isReady)
                Button("Créer une vidéo", systemImage: "video") { isFilming = true }.disabled(!scene.isReady)
                if app.survey.archive.canExtend(id) { Button("Compléter ce scan", systemImage: "plus.viewfinder") { complete(c) }.disabled(isOpening) }
                Button("Recadrer et nettoyer", systemImage: "crop") { isEditing = true }.disabled(!scene.isReady)
                Button("Réunir avec un autre scan", systemImage: "square.on.square") { isJoining = true }.disabled(!scene.isReady)
                Button("Comparer avec un autre scan", systemImage: "square.split.2x1") { isComparing = true }.disabled(!scene.isReady)
                Button("Vues à l'échelle", systemImage: "square.3.layers.3d.top.filled") { isViewing = true }.disabled(!scene.isReady)
                Button("Volume et relief", systemImage: "mountain.2") { isTerrain = true }.disabled(!scene.isReady)
                Button("Imprimer en 3D", systemImage: "printer") { isPrinting = true }.disabled(!scene.isReady)
                if scene.hasPhotos || scene.awaitsPhotos { Button("Flouter les visages", systemImage: "face.dashed") { isHiding = true }.disabled(isSettling) }
                Button("Endroit sur la carte", systemImage: "map") { isPlacing = true }.disabled(!scene.isReady)
                Button("Renommer", systemImage: "pencil") { name = c.name; isRenaming = true }
                Button("Supprimer", systemImage: "trash", role: .destructive) { isDeleting = true }
            } label: { Label("Plus", systemImage: "ellipsis") }.disabled(isInside)
        }
        // Le trajet se redresse pendant qu'on regarde : la version est prête quand on règle la taille au mètre ruban.
        .task { await scene.load(app.survey.archive, c); if board == nil { board = PinBoard(app.survey.archive, .scan(id)) }; showNotes(); await improve(); await app.survey.straighten(c) }
        .sheet(item: $file) { ShareSheet(file: $0) }
        .quickLookPreview($augmented)
        .fullScreenCover(isPresented: $isEditing) { NavigationStack { CaptureEditView(capture: c) } }
        .fullScreenCover(isPresented: $isPlacing) { if let s = scene.skin { NavigationStack { GeoEditor(footprint: Footprint(s), place: c.place) { app.survey.setPlace(id, $0) } } } }
        .navigationDestination(isPresented: $isCompleting) { FreeScanView(survey: app.survey, isResuming: true) }
        .alert("Un scan interrompu attend déjà", isPresented: $isWaiting) { Button("OK") {} } message: { Text("Reprenez-le ou effacez-le d'abord, dans l'onglet Scanner.") }
        .alert("Visite impossible", isPresented: Binding { walk.problem != nil } set: { if !$0 { walk.problem = nil } }) { Button("OK") {} } message: { Text(walk.problem ?? "") }
        .alert("Visite impossible", isPresented: Binding { tour.problem != nil } set: { if !$0 { tour.problem = nil } }) { Button("OK") {} } message: { Text(tour.problem ?? "") }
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
        .alert("Longueur au mètre ruban", isPresented: $isRuling) {
            TextField("En mètres, par exemple 4,25", text: $actual).keyboardType(.decimalPad)
            Button("Régler le scan") { rule() }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Le scan donne \(Units.number(scene.length ?? 0, 3)) m. Tout le scan sera mis à la bonne taille. Choisissez la plus longue distance possible, d'un mur à celui d'en face.") }
        .confirmationDialog(app.survey.building(id) == nil ? "Supprimer ce scan ? Il n'existe que sur cet iPhone." : "Supprimer ce scan ? Il n'existe que sur cet iPhone. Son plan 3D reste dans « Mes plans ».", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { app.survey.deleteCapture(id); dismiss() }
        }
    }
    private var notes: some View {
        Button { isListing = true } label: { Label(board.map { $0.pins.isEmpty ? "Notes" : "Notes (\($0.pins.count))" } ?? "Notes", systemImage: "mappin.and.ellipse") }
            .buttonStyle(.bordered).disabled(board == nil).padding()
    }
    private func showNotes() {
        guard let board, let c = app.survey.capture(id) else { return }
        scene.show(pins: board.pins.map { c.spot(of: $0) })
    }
    /// Un numéro de note s'ouvre ; sinon le doigt épingle, ou mesure.
    private func tap(_ p: CGPoint, _ c: Capture) {
        guard !isInside else { return }
        if let board, let i = scene.pin(at: p), board.pins.indices.contains(i) { note = board.pins[i]; return }
        guard isPinning else { return scene.touch(p) }
        guard let at = scene.place(at: p) else { return }
        isPinning = false
        note = c.pinned(at: at)
    }
    private var visit: some View {
        Button {
            guard let s = scene.skin else { return }
            scene.clear(); scene.cut = 1
            Task { await walk.start(in: scene.view, s) }
        } label: { if walk.isPreparing { ProgressView() } else { Label("Visiter", systemImage: "figure.walk") } }
            .buttonStyle(.bordered).disabled(walk.isPreparing || tour.isPreparing)
    }
    private func visits(_ c: Capture) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            if scene.hasPhotos {
                Button {
                    guard let s = scene.skin else { return }
                    let archive = app.survey.archive, id = c.id
                    scene.clear(); scene.cut = 1
                    Task { await tour.start(in: scene.view, s, archive.viewpoints(id, c.shape).map { $0.scaled(c.factor) }) { archive.photo(id, $0) } }
                } label: { if tour.isPreparing { ProgressView() } else { Label("Vraies photos", systemImage: "photo.on.rectangle.angled") } }
                    .buttonStyle(.borderedProminent).disabled(tour.isPreparing || walk.isPreparing)
            }
            visit
        }.padding()
    }
    private func rule() {
        guard scene.length != nil, let v = Double(actual.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) else { return app.survey.report("Écrivez la longueur en mètres, par exemple 4,25.") }
        let points = scene.points, kind = scene.kind
        settle { await app.survey.rule(id, measured: v, points, kind) }
    }
    /// Un scan d'une version plus ancienne s'améliore seul, pendant qu'on le regarde.
    private func improve() async {
        guard let c = app.survey.capture(id), !isSettling, await scene.improve(app.survey, c), let now = app.survey.capture(id) else { return }
        // Une mesure, une visite ou un réglage en cours n'est pas interrompu : les photos changent, la surface suivra.
        if scene.points.isEmpty, !isInside, !isSettling { await scene.reload(app.survey.archive, now); showNotes() } else { await scene.refresh(app.survey.archive, now) }
    }
    private func settle(_ change: @escaping () async -> Bool) {
        isSettling = true
        Task {
            if await change(), let c = app.survey.capture(id) { await scene.reload(app.survey.archive, c); board?.reload(); showNotes() }
            isSettling = false
        }
    }
    private func complete(_ c: Capture) {
        guard app.survey.draft == nil else { isWaiting = true; return }
        isOpening = true
        Task { isCompleting = await app.survey.extend(c) != nil; isOpening = false }
    }
    private func panel(_ c: Capture) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if isPinning { HStack { Label("Touchez l'endroit où épingler la note.", systemImage: "mappin.and.ellipse").font(.callout).foregroundStyle(CW.orange); Spacer(); Button("Annuler") { isPinning = false } } }
            HStack(alignment: .firstTextBaseline) {
                if let m = scene.measure {
                    Text(m.text).font(.title.monospacedDigit().bold()).foregroundStyle(CW.ink)
                    Text(m.marginText).font(.subheadline).foregroundStyle(CW.secondary)
                    Spacer()
                    Button("Garder") { name = ""; isKeeping = true }
                } else {
                    if scene.points.isEmpty { Text(c.dimensions).font(.headline.monospacedDigit()).foregroundStyle(CW.ink) }
                    Spacer()
                    Text(scene.hint).font(.caption).foregroundStyle(CW.secondary).multilineTextAlignment(.trailing)
                }
                if !scene.points.isEmpty { Button("Effacer") { scene.clear() } }
            }.frame(minHeight: 36)
            if isSettling { HStack { ProgressView(); Text("Réglage du scan…").font(.callout) } }
            else if scene.length != nil { Button("J'ai mesuré cette longueur", systemImage: "ruler") { actual = ""; isRuling = true }.buttonStyle(.bordered); LaserRow() }
            else if let k = c.scale {
                HStack {
                    Label("\(c.isStraight == true ? "Trajet redressé, réglé" : "Réglé") au mètre ruban : \(k < 1 ? "−" : "+")\(Units.number(abs(k - 1) * 100, 2)) %", systemImage: "ruler").font(.caption).foregroundStyle(CW.secondary)
                    Spacer()
                    Button("Retirer") { settle { await app.survey.unrule(id) } }.font(.caption)
                }
            }
            if scene.awaitsPhotos {
                Button { Task { await scene.pose(app.survey, c) } } label: { if scene.isPosing { HStack { ProgressView(); Text("Pose des photos…") } } else { Label("Poser les photos", systemImage: "photo.on.rectangle.angled") } }.buttonStyle(.bordered).disabled(scene.isPosing)
            }
            Picker("Aspect", selection: $scene.look) { ForEach(scene.looks) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            if scene.look == .photos { Button("Régler l'image", systemImage: "slider.horizontal.3") { isDeveloping = true }.buttonStyle(.bordered) }
            if scene.look == .trust { TrustLegend(quality: scene.quality, shape: c.shape, rebuilt: scene.rebuilt) }
            Button { withAnimation(.snappy) { isAdvanced.toggle() } } label: {
                HStack { Label("Options avancées", systemImage: "slider.horizontal.3"); Spacer(); Image(systemName: "chevron.up").rotationEffect(.degrees(isAdvanced ? 180 : 0)).accessibilityHidden(true) }.font(.callout).contentShape(.rect)
            }.buttonStyle(.plain).foregroundStyle(CW.secondary).accessibilityValue(isAdvanced ? "Ouvertes" : "Fermées")
            if isAdvanced { advanced(c) }
        }.padding().background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    private func advanced(_ c: Capture) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Mesure", selection: $scene.kind) { ForEach(MeasureKind.allCases) { Text($0.short).tag($0) } }.pickerStyle(.segmented)
            HStack(spacing: 12) {
                Image(systemName: "scissors").foregroundStyle(CW.secondary).accessibilityHidden(true)
                Slider(value: $scene.cut, in: 0.02...1).accessibilityLabel("Hauteur de coupe")
                Text(scene.cut >= 1 ? "Entier" : Units.metres(c.realSize.y * scene.cut)).font(.caption.monospacedDigit()).foregroundStyle(CW.secondary).frame(width: 56, alignment: .trailing)
            }
        }
    }
    private func film(_ c: Capture, _ m: FilmMove, _ ratio: Float) -> (Studio, Film)? {
        guard let s = scene.studio() else { return nil }
        return (s, m == .path ? Film.path(app.survey.archive.viewpoints(c.id, c.shape).map { $0.scaled(c.factor) }) : Film.around(s.low, s.high, ratio: ratio))
    }
    private func export(_ c: Capture, _ f: PhotoFormat) {
        isExporting = true
        Task { file = await app.survey.export(c, f); isExporting = false }
    }
    private func augment(_ c: Capture) {
        isExporting = true
        Task { augmented = await app.survey.export(c, .usdz)?.url; isExporting = false }
    }
    private func export(_ c: Capture, _ f: Skin.Format) {
        guard let skin = scene.skin else { return }
        isExporting = true
        let place = c.place, isLight = isLight && f.isMesh
        Task {
            // Jusqu'à une centaine de mégaoctets : l'écran reste libre pendant la conversion.
            let d = await Task.detached(priority: .userInitiated) { (isLight ? skin.lightened(tolerance: 0.004) : skin).data(f, at: place) }.value
            file = app.survey.export("\(c.name)\(isLight ? "-leger" : "").\(f.rawValue)", d)
            isExporting = false
        }
    }
}

/// Ce que veulent dire les couleurs du contrôle, et la part de chacune.
private struct TrustLegend: View {
    let quality: Quality?, shape: Capture.Shape, rebuilt: Double
    var body: some View {
        if let quality {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Quality.Grade.allCases) { g in
                    let e = Quality.gap(g, shape)
                    HStack {
                        Image(systemName: g == .sure ? "checkmark.circle.fill" : g == .fair ? "minus.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(Color(uiColor: SkinScene.colour(g)))
                        Text(g.title)
                        Text("\(Units.number(quality.shares[g.rawValue] * 100, 0)) %").monospacedDigit().foregroundStyle(CW.secondary)
                        Spacer()
                        Text("\(Units.number(e.usual * 1000, 0)) mm, souvent moins de \(Units.number(e.most * 1000, 0)) mm").monospacedDigit().foregroundStyle(CW.secondary)
                    }.font(.caption).accessibilityElement(children: .combine)
                }
                if rebuilt > 0.1 { Text("Dont \(Units.number(rebuilt, 1)) m² reconstitués par l'app, en « À revoir » : la suite d'un mur, du sol ou du plafond que l'iPhone n'a pas vue. Repassez dessus pour les mesurer.").font(.caption).foregroundStyle(CW.ink) }
                Text("Écarts constatés sur 30 pièces relevées au laser : la moitié des points font mieux que le premier chiffre, neuf sur dix mieux que le second. Une dérive de tout le scan ne se voit pas ici : vérifiez une longueur au mètre ruban.").font(.caption2).foregroundStyle(CW.secondary)
            }
        } else { HStack { ProgressView(); Text("Contrôle du scan…").font(.caption) } }
    }
}

/// Recadrage et gomme. L'original n'est jamais modifié : le résultat est gardé à côté.
struct CaptureEditView: View {
    private enum Tool: String, CaseIterable { case crop = "Recadrer", eraser = "Gomme", veil = "Cacher" }
    private enum Axis: Int, CaseIterable, Identifiable {
        case height = 1, width = 0, depth = 2
        var id: Int { rawValue }
        var title: String { switch self { case .height: "Hauteur"; case .width: "Largeur"; case .depth: "Profondeur" } }
    }
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let capture: Capture
    @State private var scene = SkinScene()
    @State private var tool = Tool.crop
    @State private var axis = Axis.height
    @State private var radius: Float = 0.1
    @State private var reach = 0.4
    @State private var isSaving = false

    var body: some View {
        ZStack {
            CW.background.ignoresSafeArea()
            if scene.isReady { Hosted(view: scene.view).ignoresSafeArea(edges: .horizontal).gesture(SpatialTapGesture().onEnded { touch($0.location) }) }
            else if let p = scene.problem { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(p)) }
            else { ProgressView("Ouverture du scan…") }
        }
        .safeAreaInset(edge: .bottom) { if scene.isReady { panel } }
        .navigationTitle("Recadrer et nettoyer").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving { ProgressView() } else { Button("Garder une copie", action: save).disabled(!scene.isEdited) }
            }
        }
        .task { await scene.load(app.survey.archive, capture, withPhotos: false) }
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Outil", selection: $tool) { ForEach(Tool.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            if tool == .crop {
                Picker("Sens", selection: $axis) { ForEach(Axis.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                bound("Début", $scene.low[axis.rawValue]); bound("Fin", $scene.high[axis.rawValue])
            } else if tool == .veil {
                Text("Touchez ce qui est privé. Cette partie disparaît du scan et de toutes ses photos, dans la copie seulement.").font(.callout).foregroundStyle(CW.secondary)
                Picker("Taille de la partie cachée", selection: $reach) { Text("40 cm").tag(0.2); Text("80 cm").tag(0.4); Text("1,50 m").tag(0.75); Text("3 m").tag(1.5) }.pickerStyle(.segmented)
                Button("Annuler la dernière partie", systemImage: "arrow.uturn.backward") { scene.undo() }.disabled(!scene.canUndo)
                if !scene.veils.isEmpty { Text("L'original garde tout. Pour ne rien laisser sur l'iPhone, supprimez-le ensuite. Regardez aussi vos notes : leurs photos ne changent pas.").font(.caption).foregroundStyle(CW.orange) }
            } else {
                Text("Touchez ce qu'il faut effacer.").font(.callout).foregroundStyle(CW.secondary)
                Picker("Taille de la gomme", selection: $radius) { Text("5 cm").tag(Float(0.05)); Text("10 cm").tag(Float(0.1)); Text("30 cm").tag(Float(0.3)); Text("60 cm").tag(Float(0.6)) }.pickerStyle(.segmented)
                Button("Annuler le dernier coup de gomme", systemImage: "arrow.uturn.backward") { scene.undo() }.disabled(!scene.canUndo)
            }
        }.padding().background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    private func touch(_ p: CGPoint) {
        switch tool {
        case .crop: break
        case .eraser: scene.erase(p, radius: radius)
        case .veil: scene.hide(p, radius: reach)
        }
    }
    private func bound(_ title: String, _ value: Binding<Double>) -> some View {
        HStack { Text(title).font(.callout).frame(width: 52, alignment: .leading); Slider(value: value, in: 0...1).accessibilityLabel(title) }
    }
    private func save() {
        isSaving = true
        Task {
            let s = await scene.edited(), veils = scene.veils
            if s.isEmpty { app.survey.report("Il ne reste rien à garder.") }
            else {
                let c = {
                    var c = Capture(name: "\(String(capture.name.prefix(48))) (retouché)", skin: s, voxel: capture.voxel, turn: capture.turn, scale: capture.scale, place: capture.place)
                    c.finish = capture.finish
                    return c
                }()
                if await app.survey.store(c, s, thumbnail: SkinScene.thumbnail(s)) {
                    if let whole = scene.original { await app.survey.dress(c, s, from: capture, before: whole, hiding: veils) }
                    // Une note posée sur ce qui a été retiré ne suit pas.
                    try? app.survey.archive.copyPins(from: capture.id, to: c.id) { p in s.isNear(p, within: 0.3) && !veils.contains { $0.holds(p) } ? p : nil }
                    dismiss()
                }
            }
            isSaving = false
        }
    }
}

/// Vue 3D d'un scan. Les faces vues de dos ne sont pas dessinées : de l'extérieur, une pièce s'ouvre comme une maison de poupée.
@Observable
final class SkinScene {
    enum Look: String, CaseIterable, Identifiable {
        case photos, colours, relief, points, trust
        var id: String { rawValue }
        var title: String { switch self { case .photos: "Photos"; case .colours: "Couleurs"; case .relief: "Relief"; case .points: "Points"; case .trust: "Fiabilité" } }
    }
    var look = Look.colours { didSet { if look != oldValue { dress() } } }
    /// Part de la hauteur gardée, en partant du bas.
    var cut: Double { get { high[1] } set { high[1] = newValue } }
    /// Boîte gardée, en parts de la largeur, de la hauteur et de la profondeur.
    var low = [0.0, 0, 0] { didSet { slice() } }
    var high = [1.0, 1, 1] { didSet { slice() } }
    var kind = MeasureKind.distance { didSet { if kind != oldValue { clear() } } }
    private(set) var points: [V3] = []
    private(set) var isReady = false
    private(set) var problem: String?
    private(set) var hasPhotos = false
    /// Réglage de l'image, et celui que l'app a trouvé seule.
    var finish = Finish.original { didSet { for m in forms[.photos]?.materials ?? [] { Self.set(finish, on: m) } } }
    private(set) var automatic = Finish.original
    /// La pose des photos a été interrompue.
    private(set) var awaitsPhotos = false
    private(set) var isPosing = false
    var looks: [Look] { Look.allCases.filter { $0 != .photos || hasPhotos } }
    /// Où le scan est sûr, et où il faut repasser. Prêt un instant après l'ouverture.
    private(set) var quality: Quality?
    /// Surface complétée par l'app, en mètres carrés.
    private(set) var rebuilt = 0.0
    @ObservationIgnored private var grading: Task<Void, Never>?
    @ObservationIgnored private(set) var skin: Skin?
    /// Surface à l'ouverture, avant la gomme.
    @ObservationIgnored private(set) var original: Skin?
    /// Surfaces d'avant les derniers coups de gomme. Trois au plus : chacune peut peser une centaine de mégaoctets.
    private var undone: [(skin: Skin, veils: [Veil])] = []
    /// Parties privées, retirées aussi des photos.
    private(set) var veils: [Veil] = []
    /// Les couleurs gardent l'ombre du relief : utile quand elles disent autre chose que ce que l'œil verrait.
    @ObservationIgnored var isShaded = false
    private(set) var isErased = false
    @ObservationIgnored private(set) lazy var view = SCNView()
    @ObservationIgnored private let body = SCNNode()
    @ObservationIgnored private let marks = SCNNode()
    @ObservationIgnored private let pins = SCNNode()
    @ObservationIgnored private var forms: [Look: SCNGeometry] = [:]
    @ObservationIgnored private var bounds: (min: F3, max: F3) = (.zero, .zero)
    @ObservationIgnored private var voxel = 0.01

    func load(_ archive: SurveyArchive, _ c: Capture, withPhotos: Bool = true) async {
        guard skin == nil else { return }
        do {
            // La retouche travaille sur le scan brut : la copie garde le réglage au mètre ruban à part.
            let k = withPhotos ? c.factor : 1, s = try await Task.detached(priority: .userInitiated) { try archive.loadSkin(c.id, c.shape).scaled(k) }.value
            if withPhotos { await takePhotos(archive, c) }
            show(s, voxel: c.voxel)
            if withPhotos { grade(s) }
        } catch { problem = error.localizedDescription }
    }
    /// Montre une surface qui n'est pas encore gardée.
    func show(_ s: Skin, voxel v: Double) {
        skin = s; original = s; voxel = v; bounds = s.bounds
        let (scene, camera, middle) = Self.stage(s, body)
        scene.rootNode.addChildNode(marks); scene.rootNode.addChildNode(pins)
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
    }

    /// Ce qui est affiché, pour une vidéo : l'écran garde sa propre caméra.
    func studio() -> Studio? {
        guard isReady, let g = body.geometry?.copy() as? SCNGeometry else { return nil }
        let (scene, camera, _) = Self.stage(bounds, SCNNode(geometry: g)), b = box
        camera.camera?.projectionDirection = .vertical; camera.camera?.fieldOfView = CGFloat(Film.field); camera.camera?.zNear = 0.03
        return Studio(scene: scene, camera: camera, low: pointwiseMax(bounds.min, b.low), high: pointwiseMin(bounds.max, b.high), isLit: true)
    }

    // MARK: Notes

    /// Pastilles numérotées, toujours tournées vers la personne et jamais cachées par le scan.
    func show(pins spots: [V3]) {
        pins.childNodes.forEach { $0.removeFromParentNode() }
        let side = CGFloat(max(0.05, min(0.6, (bounds.max - bounds.min).max() * 0.03)))
        for (i, p) in spots.enumerated() {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { _ in PlanDrawing.badge(i + 1, at: CGPoint(x: 32, y: 32), side: 32) }
            let g = SCNPlane(width: side, height: side), m = SCNMaterial(), n = SCNNode(geometry: g)
            m.diffuse.contents = image
            m.lightingModel = .constant
            m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
            g.materials = [m]
            n.position = SCNVector3(p.x, p.y, p.z)
            n.renderingOrder = 100
            n.constraints = [SCNBillboardConstraint()]
            pins.addChildNode(n)
        }
    }
    /// Numéro touché, à partir de zéro.
    func pin(at p: CGPoint) -> Int? {
        var best = 26.0, found: Int?
        for (i, n) in pins.childNodes.enumerated() {
            let s = view.projectPoint(n.position), d = hypot(Double(s.x) - p.x, Double(s.y) - p.y)
            if s.z < 1, d < best { best = d; found = i }
        }
        return found
    }
    /// Point de la surface sous le doigt.
    func place(at p: CGPoint) -> V3? {
        let (o, d) = ray(p)
        return skin?.hit(from: o, towards: d, low: box.low, high: box.high).map { V3(Double($0.x), Double($0.y), Double($0.z)) }
    }

    /// Relit le scan après un réglage au mètre ruban.
    func reload(_ archive: SurveyArchive, _ c: Capture) async {
        clear()
        grading?.cancel(); quality = nil
        skin = nil; forms = [:]; undone = []; veils = []
        await load(archive, c)
    }
    private func grade(_ s: Skin) {
        let v = voxel
        grading = Task {
            let (q, r) = await Task.detached(priority: .utility) { (Quality(s, voxel: v), s.rebuiltArea) }.value
            guard !Task.isCancelled else { return }
            quality = q; rebuilt = r
            if look == .trust { dress() }
            // Une mesure prise entre-temps reçoit sa vraie marge.
            if !points.isEmpty { mark() }
        }
    }
    /// Un habillage absent ou abîmé n'empêche pas de voir le scan.
    private func takePhotos(_ archive: SurveyArchive, _ c: Capture) async {
        if archive.hasPainting(c.id, c.shape), let d = try? await SurveyModel.painting(archive, c) {
            automatic = d.finish; finish = c.finish ?? d.finish
            forms[.photos] = Self.form(d.shown.scaled(c.factor), d.images, finish)
            if !hasPhotos { look = .photos } else if look == .photos { dress() }
            hasPhotos = true
        }
        awaitsPhotos = archive.awaitsPainting(c.id, c.shape)
    }
    func refresh(_ archive: SurveyArchive, _ c: Capture) async { await takePhotos(archive, c) }
    func improve(_ survey: SurveyModel, _ c: Capture) async -> Bool {
        guard isReady, !isPosing, survey.archive.awaitsCraft(c) else { return false }
        isPosing = true
        defer { isPosing = false }
        return await survey.improve(c)
    }
    func pose(_ survey: SurveyModel, _ c: Capture) async {
        isPosing = true
        await survey.dress(c)
        await takePhotos(survey.archive, c)
        isPosing = false
    }

    // MARK: Mesure

    /// Quoi toucher maintenant.
    var hint: String {
        switch kind {
        case .distance: points.isEmpty ? "Touchez deux points pour mesurer" : "Touchez le second point"
        case .height: points.isEmpty ? "Touchez un point bas, puis un point haut" : "Touchez le second point"
        case .area: "Touchez chaque coin, dans l'ordre"
        case .volume: "Touchez les coins de la base, puis un point du dessus"
        case .angle: "Touchez un côté, le sommet, puis l'autre côté"
        case .diameter: "Touchez au moins trois points autour, à la même hauteur"
        }
    }
    /// Une fois la mesure pleine, un point de plus en recommence une.
    func touch(_ p: CGPoint) {
        guard let skin else { return }
        let (o, d) = ray(p)
        guard let h = skin.hit(from: o, towards: d, low: box.low, high: box.high) else { return }
        if points.count == kind.limit { points = [] }
        let p = V3(Double(h.x), Double(h.y), Double(h.z))
        // Le même endroit touché deux fois ne ferait qu'une longueur nulle.
        if let last = points.last, ((last - p) * (last - p)).sum() < 0.000_025 { return }
        points.append(p)
        mark()
    }
    func clear() { points = []; mark() }
    /// Points et numéros n'ont rien à faire sur un dessin à l'échelle.
    func hidesMarks(_ isHidden: Bool) { marks.isHidden = isHidden; pins.isHidden = isHidden }
    /// Du plan proche au plan lointain de la caméra, sous le doigt.
    private func ray(_ p: CGPoint) -> (F3, F3) {
        let a = view.unprojectPoint(SCNVector3(p.x, p.y, 0)), b = view.unprojectPoint(SCNVector3(p.x, p.y, 1)), o = F3(a.x, a.y, a.z)
        return (o, F3(b.x, b.y, b.z) - o)
    }

    // MARK: Retouche

    var canUndo: Bool { !undone.isEmpty }
    var isEdited: Bool { isErased || low != [0, 0, 0] || high != [1, 1, 1] }
    func erase(_ p: CGPoint, radius: Float) {
        guard let skin else { return }
        let (o, d) = ray(p)
        guard let h = skin.hit(from: o, towards: d, low: box.low, high: box.high) else { return }
        undone = undone.suffix(2) + [(skin: skin, veils: veils)]
        isErased = true
        replace(skin.erased(around: h, radius: radius))
    }
    /// Cache une partie privée autour de l'endroit touché.
    func hide(_ p: CGPoint, radius: Double) {
        guard let skin, let at = place(at: p) else { return }
        undone = undone.suffix(2) + [(skin: skin, veils: veils)]
        isErased = true
        let v = Veil(centre: at, radius: radius)
        veils.append(v)
        replace(skin.veiled([v]))
    }
    func undo() {
        guard let s = undone.popLast() else { return }
        veils = s.veils
        replace(s.skin)
    }
    /// Montre une autre surface sans bouger la caméra.
    func replace(_ s: Skin) { skin = s; forms = [:]; dress() }
    /// Ce qui reste, gomme et cadre appliqués.
    func edited() async -> Skin {
        guard let skin else { return Skin() }
        let b = box
        return await Task.detached(priority: .userInitiated) { skin.cropped(low: b.low, high: b.high) }.value
    }
    /// Marge calée sur les scans comparés au laser : 5 cm sur un mur de 4 m, 9 fois sur 10, davantage là où le scan est moins sûr.
    var measure: Measure? {
        guard let f = points.first else { return nil }
        let size = points.map { let e = $0 - f; return (e * e).sum().squareRoot() }.max() ?? 0
        return Measure(kind, points.map { Shot(position: $0, spread: spread($0), range: max(1.5, size / 2)) })
    }
    private func spread(_ p: V3) -> Double {
        guard let skin, let g = quality?.grade(at: p, on: skin), g != .sure else { return voxel / 2 }
        return max(voxel / 2, Quality.gap(g, .scanned).most)
    }
    /// Longueur que l'on peut vérifier au mètre ruban : d'un mur à celui d'en face si c'est le cas, sinon entre les deux points.
    private(set) var length: Double?
    private func mark() {
        length = kind == .distance || kind == .height ? measure.flatMap { m in skin?.span(points[0], points[1]) ?? m.value } : nil
        marks.childNodes.forEach { $0.removeFromParentNode() }
        let blue = UIColor(CW.tint)
        for p in points { marks.addChildNode(MeterModel.ball(p, blue)) }
        for (a, b) in zip(points, points.dropFirst()) { marks.addChildNode(MeterModel.rod(a, b, blue)) }
        // Le contour se ferme ; le dernier point d'un volume est au-dessus de la base.
        let ring = kind == .volume && measure != nil ? Array(points.dropLast()) : points
        if kind == .area || kind == .volume, ring.count > 2 { marks.addChildNode(MeterModel.rod(ring[0], ring[ring.count - 1], blue)) }
    }

    // MARK: Aspect

    /// Un bord laissé au bout ne coupe rien.
    private var box: (low: F3, high: F3) {
        let size = bounds.max - bounds.min
        var l = F3(repeating: -Self.far), h = F3(repeating: Self.far)
        for k in 0..<3 {
            if low[k] > 0 { l[k] = bounds.min[k] + size[k] * Float(low[k]) }
            if high[k] < 1 { h[k] = bounds.min[k] + size[k] * Float(high[k]) }
        }
        return (l, h)
    }
    private static let far: Float = 1e6
    private func dress() {
        guard let skin else { return }
        // En attendant le contrôle, le relief reste affiché.
        let shown = look == .trust && quality == nil ? Look.relief : look
        if forms[shown] == nil { forms[shown] = Self.form(skin, shown, quality, isShaded: isShaded) }
        body.geometry = forms[shown]
        slice()
    }
    private func slice() { let b = box; for m in body.geometry?.materials ?? [] { Self.limit(m, b.low, b.high) } }
    static func limit(_ m: SCNMaterial, _ low: F3, _ high: F3) {
        m.setValue(NSValue(scnVector3: SCNVector3(low.x, low.y, low.z)), forKey: "low")
        m.setValue(NSValue(scnVector3: SCNVector3(high.x, high.y, high.z)), forKey: "high")
    }

    static func source(_ d: Data, _ s: SCNGeometrySource.Semantic, _ n: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: d, semantic: s, vectorCount: n, usesFloatComponents: true, componentsPerVector: s == .color ? 4 : 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
    }
    static func colour(_ g: Quality.Grade) -> UIColor { switch g { case .sure: UIColor(CW.tint); case .fair: .systemOrange; case .weak: UIColor(CW.red) } }
    static func form(_ s: Skin, _ look: Look, _ quality: Quality? = nil, isShaded: Bool = false) -> SCNGeometry {
        let n = s.positions.count
        var sources = [source(s.positions.withUnsafeBytes { Data($0) }, .vertex, n)]
        if look == .relief || look == .trust || isShaded { sources.append(source(s.calmed().withUnsafeBytes { Data($0) }, .normal, n)) }
        if look == .trust, let q = quality {
            let c = Quality.Grade.allCases.map { g in var r: CGFloat = 0, v: CGFloat = 0, b: CGFloat = 0; colour(g).getRed(&r, green: &v, blue: &b, alpha: nil); return SIMD4<Float>(powf(Float(r), 2.2), powf(Float(v), 2.2), powf(Float(b), 2.2), 1) }
            sources.append(source(q.grades.map { c[$0.rawValue] }.withUnsafeBytes { Data($0) }, .color, n))
        } else if look != .relief {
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
        m.lightingModel = look == .relief || look == .trust || (isShaded && look == .colours) ? .lambert : .constant
        m.diffuse.contents = look == .relief ? UIColor(white: 0.93, alpha: 1) : UIColor.white
        clip(m)
        g.materials = [m]
        return g
    }
    /// Une image par page, plaquée sur ses triangles.
    static func form(_ p: Painting, _ images: [UIImage], _ finish: Finish = .original) -> SCNGeometry {
        let n = p.positions.count, used = p.pages.indices.filter { !p.pages[$0].isEmpty }
        let spots = SCNGeometrySource(data: p.spots.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: n, usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: 8)
        let g = SCNGeometry(sources: [source(p.positions.withUnsafeBytes { Data($0) }, .vertex, n), spots], elements: used.map { k in
            SCNGeometryElement(data: p.triangles[p.pages[k]].withUnsafeBytes { Data($0) }, primitiveType: .triangles, primitiveCount: p.pages[k].count / 3, bytesPerIndex: 4)
        })
        g.materials = used.map { k in
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = images[k]
            m.diffuse.wrapS = .clamp; m.diffuse.wrapT = .clamp
            m.diffuse.mipFilter = .linear; m.diffuse.maxAnisotropy = 8
            clip(m); develop(m); set(finish, on: m)
            return m
        }
        return g
    }
    /// Même calcul que `Finish.develop`, fait par l'écran : le réglage se voit sous le doigt.
    private static func develop(_ m: SCNMaterial) {
        m.shaderModifiers?[.fragment] = """
        #pragma arguments
        float3 cwGain;
        float cwSlope;
        float cwVivid;
        #pragma body
        float3 cw = 0.18 * pow(max(_output.color.rgb * cwGain, float3(0.0)) / 0.18, float3(cwSlope));
        float3 cwTop = 0.18 * pow(max(cwGain, float3(0.0)) / 0.18, float3(cwSlope));
        float3 cwMost = max((cwTop - 0.72) / 0.28, float3(1.0));
        float3 cwOver = max((cw - 0.72) / 0.28, float3(0.0));
        cw = min(min(cw, float3(0.72)) + 0.28 * cwOver * (1.0 + cwOver / (cwMost * cwMost)) / (1.0 + cwOver), float3(1.0));
        float cwGrey = dot(cw, float3(0.2126, 0.7152, 0.0722));
        _output.color.rgb = clamp(cwGrey + (cw - cwGrey) * cwVivid, 0.0, 1.0);
        """
    }
    static func set(_ f: Finish, on m: SCNMaterial) {
        let g = f.gain
        m.setValue(NSValue(scnVector3: SCNVector3(g.x, g.y, g.z)), forKey: "cwGain")
        m.setValue(NSNumber(value: f.slope), forKey: "cwSlope")
        m.setValue(NSNumber(value: f.vividness), forKey: "cwVivid")
    }
    /// Ne dessine que l'intérieur de la boîte.
    private static func clip(_ m: SCNMaterial) {
        m.shaderModifiers = [.surface: """
        #pragma arguments
        float3 low;
        float3 high;
        #pragma body
        float3 place = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        if (any(place < low) || any(place > high)) { discard_fragment(); }
        """]
        limit(m, F3(repeating: -far), F3(repeating: far))
    }
    static func stage(_ s: Skin, _ body: SCNNode) -> (SCNScene, SCNNode, SCNVector3) { stage(core(s.positions), body) }
    /// Étendue sans les quelques points perdus au loin : un reflet ne doit pas éloigner toute la pièce.
    private static func core(_ p: [F3]) -> (min: F3, max: F3) {
        guard !p.isEmpty else { return (.zero, .zero) }
        let some = stride(from: 0, to: p.count, by: max(1, p.count / 20_000)).map { p[$0] }, edge = some.count / 200
        var low = F3.zero, high = F3.zero
        for k in 0..<3 { let v = some.map { $0[k] }.sorted(); low[k] = v[edge]; high[k] = v[v.count - 1 - edge] }
        return (low, high)
    }
    private static func stage(_ b: (min: F3, max: F3), _ body: SCNNode) -> (SCNScene, SCNNode, SCNVector3) {
        let scene = SCNScene(), m = (b.min + b.max) / 2, c = SCNVector3(m.x, m.y, m.z), r = max((b.max - b.min).max(), 0.1), camera = SCNNode()
        scene.rootNode.addChildNode(body)
        camera.camera = SCNCamera()
        camera.camera?.zNear = Double(r) * 0.01
        camera.camera?.zFar = Double(r) * 20
        // La largeur commande : un téléphone tenu droit a toujours de la hauteur en trop.
        camera.camera?.projectionDirection = .horizontal; camera.camera?.fieldOfView = 60
        let half = (b.max - b.min) / 2, corners = (0..<8).map { (i: Int) -> F3 in F3(i & 1 == 0 ? half.x : -half.x, i & 2 == 0 ? half.y : -half.y, i & 4 == 0 ? half.z : -half.z) }, lift: Float = 0.87
        // D'assez haut pour voir le sol derrière les murs, et au plus près sans rien couper.
        let views = [Float(0.52), 1.05].map { a -> (F3, Float) in
            let z = F3(sinf(a) * cosf(lift), sinf(lift), cosf(a) * cosf(lift)), x = F3(cosf(a), 0, -sinf(a)), y = F3(z.y * x.z - z.z * x.y, z.z * x.x - z.x * x.z, z.x * x.y - z.y * x.x)
            return (z, corners.map { (c: F3) -> Float in let wide = abs((c * x).sum()), tall = abs((c * y).sum()); return max(wide, tall) * 1.82 + (c * z).sum() }.max() ?? r)
        }
        let (way, far) = views.min { $0.1 < $1.1 } ?? (F3(0, 1, 0), r), eye = m + way * max(far, 0.1)
        camera.position = SCNVector3(eye.x, eye.y, eye.z)
        camera.look(at: c)
        scene.rootNode.addChildNode(camera)
        return (scene, camera, c)
    }
    static func image(_ s: Skin, side: CGFloat) -> UIImage { image(form(s, .colours), core(s.positions), side) }
    static func image(_ p: Painting, _ images: [UIImage], _ finish: Finish = .original, side: CGFloat) -> UIImage {
        image(form(p, images, finish), core(p.positions), side)
    }
    private static func image(_ g: SCNGeometry, _ b: (min: F3, max: F3), _ side: CGFloat) -> UIImage {
        let (scene, camera, _) = stage(b, SCNNode(geometry: g)), r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        scene.background.contents = UIColor(white: 0.945, alpha: 1)
        r.scene = scene
        r.pointOfView = camera
        return r.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }
    /// Ce qu'on voit à l'écran, avec le fond choisi : seul, le scan serait posé sur du vide.
    func photo(on back: Backdrop) -> UIImage {
        let seen = view.snapshot(), format = UIGraphicsImageRendererFormat()
        format.scale = seen.scale
        return UIGraphicsImageRenderer(size: seen.size, format: format).image { c in
            let whole = CGRect(origin: .zero, size: seen.size), paint = back.paint
            if let i = paint as? UIImage { i.draw(in: whole) } else if let k = paint as? UIColor { k.setFill(); c.fill(whole) }
            seen.draw(in: whole)
        }
    }
    static func thumbnail(_ p: Painting, _ images: [UIImage], _ finish: Finish = .original) -> Data? { image(p, images, finish, side: 320).jpegData(compressionQuality: 0.8) }
    static func thumbnail(_ s: Skin) -> Data? { image(s, side: 320).jpegData(compressionQuality: 0.8) }
}

/// Fond derrière un scan.
enum Backdrop: String, CaseIterable {
    static let key = "scanBackdrop"
    case system, white, black, studio
    var title: String { switch self { case .system: "Auto"; case .white: "Blanc"; case .black: "Noir"; case .studio: "Studio" } }
    var fill: AnyShapeStyle {
        switch self {
        case .system: AnyShapeStyle(CW.background)
        case .white: AnyShapeStyle(Color.white)
        case .black: AnyShapeStyle(Color.black)
        case .studio: AnyShapeStyle(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.62)], startPoint: .top, endPoint: .bottom))
        }
    }
    /// Le même fond, pour une scène 3D.
    var paint: Any {
        switch self {
        case .system: UIColor(CW.background).resolvedColor(with: .current)
        case .white: UIColor.white
        case .black: UIColor.black
        case .studio:
            UIGraphicsImageRenderer(size: CGSize(width: 16, height: 512)).image { c in
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(white: 0.92, alpha: 1).cgColor, UIColor(white: 0.62, alpha: 1).cgColor] as CFArray, locations: [0, 1])
                if let g { c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 512), options: []) }
            }
        }
    }
}

/// Développement des photos d'un scan. L'image d'origine n'est jamais perdue.
struct FinishSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var scene: SkinScene
    @AppStorage(Backdrop.key) private var backdrop = Backdrop.system.rawValue
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    slider("Lumière", "sun.max", $scene.finish.light, 1)
                    slider("Contraste", "circle.lefthalf.filled", $scene.finish.contrast, 1)
                    slider("Chaleur", "thermometer.medium", $scene.finish.warmth, 1)
                    slider("Couleurs", "drop", $scene.finish.colour, 0.6)
                }.cyberRow()
                Section { Picker("Fond", selection: $backdrop) { ForEach(Backdrop.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }.pickerStyle(.segmented) }.cyberRow()
            }
            .navigationTitle("Image").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu("Réglage de départ", systemImage: "wand.and.stars") {
                        Button("Automatique", systemImage: scene.finish == scene.automatic ? "checkmark" : "wand.and.stars") { scene.finish = scene.automatic }
                        Button("Photos d'origine", systemImage: scene.finish.isOriginal ? "checkmark" : "photo") { scene.finish = .original }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
        .presentationDetents([.height(400), .large]).presentationBackgroundInteraction(.enabled(upThrough: .height(400))).cyberSheet()
    }
    private func slider(_ title: String, _ symbol: String, _ value: Binding<Double>, _ most: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(CW.secondary).frame(width: 24).accessibilityHidden(true)
            Text(title).font(.callout).frame(width: 88, alignment: .leading)
            Slider(value: value, in: -most...most).accessibilityLabel(title)
        }
    }
}
