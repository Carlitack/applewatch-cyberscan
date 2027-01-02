import ARKit
import AVFoundation
import CyberDesign
import os
import SceneKit
import Survey
import UIKit
import WatchBridge

/// Scan 3D libre : on tourne autour d'une pièce ou d'un objet, et la surface se construit en direct.
@Observable
final class FreeScanModel: SurveyStation {
    enum Phase: Equatable { case ready, scanning, paused, working(String) }
    enum Fineness: String, CaseIterable, Identifiable {
        case object, room, house
        var id: String { rawValue }
        var title: String { switch self { case .object: "Objet"; case .room: "Pièce"; case .house: "Logement" } }
        /// Côté d'un petit cube, et portée utile, en mètres.
        var voxel: Float { switch self { case .object: 0.005; case .room: 0.01; case .house: 0.02 } }
        var reach: Float { self == .object ? 2 : 4.5 }
        /// Une photo tous les combien, en mètres, et combien au plus.
        var picker: PhotoPicker { switch self { case .object: PhotoPicker(step: 0.06, most: 300); case .room: PhotoPicker(step: 0.12, most: 400); case .house: PhotoPicker(step: 0.18, most: 600) } }
        /// Distances confortables, en mètres. Un objet n'a pas de murs à fermer.
        var guide: Guide { switch self { case .object: Guide(near: 0.2, far: 1.6, hasWalls: false); case .room, .house: Guide(near: 0.4, far: 4, hasWalls: true) } }
        static func nearest(_ voxel: Double) -> Self { allCases.min { abs(Double($0.voxel) - voxel) < abs(Double($1.voxel) - voxel) } ?? .room }
        var advice: String {
            switch self {
            case .object: "Détail de 5 mm. Restez entre 30 cm et 1 m, et tournez lentement tout autour, en haut puis en bas."
            case .room: "Détail de 1 cm. Restez entre 1 et 2 m des murs, et faites deux tours : à mi-hauteur, puis en visant le sol et le plafond."
            case .house: "Détail de 2 cm. Marchez lentement de pièce en pièce, et repassez par votre point de départ."
            }
        }
    }

    var fineness = Fineness.room
    /// Sans photos, le scan garde ses couleurs relevées, moins nettes.
    /// Plan du dessus de ce qui est déjà vu, place de l'iPhone et direction visée, en radians depuis -z vers x.
    private(set) var map: CoverageMap?
    /// La pièce en maquette, avec ses meubles et ce qui n'a pas encore été vu.
    private(set) var room: LiveRoom?
    /// Le même plan, réduit pour la montre.
    @ObservationIgnored private var wrist: WristPlan?
    private(set) var eye = V2.zero
    private(set) var aim = 0.0
    var keepsPhotos = UserDefaults.standard.object(forKey: "cwScanPhotos") as? Bool ?? true { didSet { UserDefaults.standard.set(keepsPhotos, forKey: "cwScanPhotos") } }
    private(set) var phase = Phase.ready { didSet { if phase != oldValue { survey.statusChanged() } } }
    /// Surface relevée, en mètres carrés.
    private(set) var area = 0.0
    private(set) var advice: ScanAdvice?
    /// Vers où aller pour le mur qui manque, tant que c'est la consigne affichée.
    private(set) var way: Way?
    /// Notes prises pendant le scan, dans le repère du volume.
    private(set) var pins: [Pin] = []
    private(set) var problem: String?
    private(set) var elapsed: TimeInterval = 0
    /// Photos gardées, qui seront posées sur la surface.
    private(set) var photos = 0
    /// Ce que ces photos montrent déjà, et ce qui en manque.
    private(set) var gallery: Gallery?
    /// Scan gardé, à ouvrir.
    private(set) var finished: UUID?
    /// L'iPhone cherche où il est dans le scan déjà fait. Rien ne s'ajoute tant que ce n'est pas sûr.
    private(set) var isPlacing = false
    let survey: SurveyModel
    let isDemonstration: Bool

    @ObservationIgnored let view = ARSCNView(frame: .zero)
    @ObservationIgnored let scenery = LiveRoomScene()
    @ObservationIgnored private let spotter = RoomSpotter { FreeScanModel.configuration() }
    /// Murs et meubles reconnus avant la dernière reprise, dans le repère du volume.
    @ObservationIgnored private var earlier: [RoomScan] = []
    private var rooms: [RoomScan] { RoomScan.gathered(earlier, spotter.scan?.moved(nudge)) }
    @ObservationIgnored private var gaps: SCNNode?
    @ObservationIgnored private let drawing = SCNNode()
    @ObservationIgnored private let outline = SCNNode()
    @ObservationIgnored private var traced: [Tracing.Edge] = []
    @ObservationIgnored private var tracedAt = Date.distantPast
    @ObservationIgnored private var tiles: [SIMD3<Int32>: SCNNode] = [:]
    @ObservationIgnored private var builder: SkinBuilder?
    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var isBusy = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var last: (time: TimeInterval, position: V3)?
    @ObservationIgnored private var drawnAt = Date.distantPast
    @ObservationIgnored private var isFull = false
    @ObservationIgnored private let watcher = Relocalizer()
    @ObservationIgnored private var album: PhotoAlbum
    @ObservationIgnored private var picker = PhotoPicker()
    @ObservationIgnored private var beat = 0
    /// Photo 360° en cours, et celles déjà faites.
    private(set) var ring: Ring?
    private(set) var rounds = 0
    @ObservationIgnored private var dots: [SCNNode] = []
    @ObservationIgnored private var shutter = 0
    @ObservationIgnored private var shutAt = Date.distantPast
    @ObservationIgnored private var draft: Draft?
    @ObservationIgnored private var landmarks: ARWorldMap?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var savedAt = Date.distantPast
    @ObservationIgnored private var isAbandoned = false
    /// Petit écart entre le repère du téléphone et celui du scan, mesuré à la reprise.
    @ObservationIgnored private var nudge = Nudge()
    @ObservationIgnored private var sightings: [DepthFrame] = []
    @ObservationIgnored private var sightedAt: TimeInterval = 0
    @ObservationIgnored private var guide = Guide(near: 0, far: 10, hasWalls: false)
    /// Endroit visé par la dernière image, et celui retenu pour la note qu'on dicte.
    @ObservationIgnored private var aimed: V3?
    @ObservationIgnored private var marked: V3?
    /// Dernière image du trajet gardée, et vrai juste après un recalage.
    @ObservationIgnored private var moment: Int?
    @ObservationIgnored private var isFresh = false
    #if DEBUG
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var shift = V3.zero
    #endif
    @ObservationIgnored private var shooting: Task<Void, Never>?
    @ObservationIgnored private var isShooting = false

    static var isSupported: Bool { MeterModel.isSupported }

    /// `resuming` : brouillon à continuer.
    init(_ s: SurveyModel, resuming: Draft? = nil) {
        survey = s
        draft = resuming
        album = PhotoAlbum(s.archive, views: resuming?.views ?? [])
        isDemonstration = s.isTesting && !Self.isSupported
        view.scene.rootNode.addChildNode(drawing)
        view.scene.rootNode.addChildNode(outline)
        view.automaticallyUpdatesLighting = false
        view.session.delegate = watcher
        watcher.onInterruption = { [weak self] in self?.interrupted() }
    }
    var hasStarted: Bool { builder != nil }
    var isCompletion: Bool { draft?.source != nil }
    /// Un autre scan attend d'être repris : en commencer un l'effacerait. Cela se décide sur l'iPhone, pas au poignet.
    private var isBlocked: Bool { builder == nil && draft == nil && survey.draft != nil }

    // MARK: Montre

    var status: SurveyStatus {
        let seen = Units.squareMetres(area)
        return switch phase {
        case .ready: SurveyStatus(stage: .ready, title: "Scan 3D", detail: problem ?? (isBlocked ? "Un scan interrompu attend : choisissez sur l'iPhone." : fineness.title), commands: isBlocked ? [] : [.scan])
        case .scanning: SurveyStatus(stage: .scanning, title: "Scan 3D", detail: "\(seen) relevés", advice: advice?.text, isUrgent: advice?.isUrgent ?? false, commands: [.pause, .mark, .finish],
                                     cue: advice?.cue, heading: way.map { ($0.turn / 15).rounded() * 15 }, isMarked: marked != nil, notes: pins.count, chart: chart)
        case .paused: SurveyStatus(stage: .ready, title: "En pause", detail: problem ?? "\(seen) relevés", commands: [.scan, .finish], notes: pins.count, chart: chart)
        case .working(let what): SurveyStatus(stage: .working, title: what, detail: "\(seen) relevés")
        }
    }
    private var chart: SurveyChart? { wrist?.chart(eye: eye, aim: aim, share: room?.share) }
    func perform(_ c: SurveyCommand) {
        switch c {
        case .scan: Task { await start() }
        case .pause: pause()
        case .finish: Task { await finish() }
        case .mark: marked = aimed
        default: break
        }
    }
    func note(_ text: String) -> Bool {
        guard builder != nil, finished == nil, let p = marked ?? aimed else { return false }
        marked = nil
        pins.append(Pin(note: text, place: p))
        // La fiche est petite : la note est à l'abri sans attendre la prochaine écriture du volume.
        Task { await saving?.value; keepPins() }
        survey.statusChanged()
        return true
    }
    private func keepPins() {
        guard !isAbandoned, finished == nil, var d = draft else { return }
        d.pins = pins
        do { try survey.archive.save(d); draft = d } catch { problem = "La note n'a pas pu être protégée : \(error.localizedDescription)" }
    }

    // MARK: Écran

    func appear() async {
        survey.open(self)
        if let draft, builder == nil { survey.finder.begin(); await reopen(draft) }
        guard Self.isSupported else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { problem = "Caméra refusée. Réglages › CYBER WATCH › Appareil photo."; return }
        UIApplication.shared.isIdleTimerDisabled = true
        let c = Self.configuration()
        c.initialWorldMap = landmarks
        view.session.run(c, options: [.resetTracking, .removeExistingAnchors])
    }
    private static func configuration() -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration()
        c.frameSemantics = .sceneDepth
        c.planeDetection = [.horizontal, .vertical]
        return c
    }
    /// L'app passe derrière une autre : la caméra revient à nous seuls, pour se repérer au même endroit au retour.
    func leaveFront() {
        spotter.stop()
        // La reconnaissance repartira de zéro : ce qu'elle sait déjà est mis de côté.
        earlier = rooms
        view.session.delegate = watcher
    }
    func disappear() {
        loop?.cancel(); loop = nil
        relax()
        spotter.stop()
        survey.finder.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        survey.close(self)
        guard builder != nil, finished == nil, !isAbandoned else { return view.session.pause() }
        Task { await save(); view.session.pause() }
    }
    /// Efface le scan en cours. Un scan complété garde son original.
    func abandon() {
        isAbandoned = true
        pause()
        let saving = saving
        Task { await saving?.value; survey.deleteDraft() }
    }

    // MARK: Brouillon

    /// Relit un scan interrompu et le montre tel qu'il était.
    private func reopen(_ d: Draft) async {
        phase = .working("Ouverture du scan")
        fineness = Fineness(rawValue: d.fineness) ?? .room
        let volume = survey.archive.draftVolume, map = survey.archive.draftMap, footage = survey.archive.draftFootage
        do {
            let b = try await Task.detached(priority: .userInitiated) { try SkinBuilder(contentsOf: volume, footage: footage) }.value, r = await b.progress()
            for t in r.tiles { show(t) }
            area = r.area; builder = b; moment = r.moment
        } catch { problem = "Ce scan ne peut pas être relu : \(error.localizedDescription)"; draft = nil; phase = .ready; return }
        earlier = survey.archive.loadDraftRooms()
        landmarks = await Task.detached(priority: .userInitiated) { Landmarks((try? Data(contentsOf: map)).flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: $0) }) }.value.map
        elapsed = d.elapsed; photos = d.views.count; nudge = d.nudge ?? Nudge(); pins = d.pins ?? []; guide = fineness.guide
        picker = fineness.picker; picker.remember(d.views)
        isPlacing = true
        if landmarks == nil, Self.isSupported { problem = "Les repères de ce scan manquent : vous pouvez le terminer, mais pas l'agrandir." }
        #if DEBUG
        turn = ExampleRoom.count / 2; shift = V3(0.04, -0.02, 0.03)
        #endif
        phase = .paused
    }
    /// Met le scan en cours à l'abri : une app fermée, une batterie vide ou un appel n'effacent rien.
    func save() async {
        if let saving { return await saving.value }
        guard builder != nil, finished == nil, !isAbandoned else { return }
        let t = Task { await write() }
        saving = t
        await t.value
        saving = nil
    }
    private func write() async {
        guard let builder, var d = draft else { return }
        let archive = survey.archive, start = Date()
        // Un grand logement s'écrit plus lentement : l'écriture ne prend jamais plus d'une seconde sur trente.
        defer { savedAt = Date().addingTimeInterval(max(0, Date().timeIntervalSince(start) * 30 - 30)) }
        do {
            await shooting?.value
            try await builder.write(to: archive.draftVolume)
            d.elapsed = elapsed; d.area = area; d.views = await album.views; d.nudge = nudge.isNone ? nil : nudge
            d.place = Georeference.best(survey.finder.place, d.place)
            d.pins = pins
            try archive.save(d)
            try archive.save(draftRooms: rooms)
            // Les repères viennent après : s'ils manquent, le scan peut au moins être terminé.
            guard !isPlacing, let marks = await currentLandmarks() else { return done(d) }
            try await Task.detached(priority: .utility) { if let map = marks.map { try archive.save(draftMap: NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)) } }.value
            done(d)
        } catch {
            problem = "Le scan en cours n'a pas pu être protégé : \(error.localizedDescription)"
        }
    }
    private func done(_ d: Draft) {
        draft = d
        if !isAbandoned, finished == nil { survey.saved(d) }
    }
    private func currentLandmarks() async -> Landmarks? {
        guard Self.isSupported else { return nil }
        return await withCheckedContinuation { (c: CheckedContinuation<Landmarks, Never>) in view.session.getCurrentWorldMap { @Sendable m, _ in c.resume(returning: Landmarks(m)) } }
    }
    /// Un appel ou une autre app a coupé la caméra : ARKit se repère à nouveau, à quelques centimètres près.
    private func interrupted() {
        guard builder != nil, finished == nil else { return }
        isPlacing = true
        sightings = []
    }

    /// Commence, ou reprend après une pause : le repérage n'a pas cessé, la suite s'ajoute au même endroit.
    func start() async {
        guard phase == .ready || phase == .paused else { return }
        problem = nil
        if builder == nil {
            guard Self.freeSpace > 1_000_000_000 else { problem = "Moins de 1 Go libre sur l'iPhone. Faites de la place avant de scanner."; return }
            do { try survey.archive.startDraft() } catch { problem = "L'iPhone refuse d'écrire : \(error.localizedDescription)"; return }
            let d = Draft(fineness: fineness.rawValue)
            draft = d; survey.saved(d); savedAt = Date()
            // Les images du trajet pèsent jusqu'à 900 Mo, le temps du scan.
            survey.finder.begin()
            builder = SkinBuilder(voxel: fineness.voxel, reach: fineness.reach, footage: Self.freeSpace > 3_000_000_000 ? survey.archive.draftFootage : nil)
            survey.holdStraightening()
            picker = fineness.picker; guide = fineness.guide
        }
        phase = .scanning
        survey.finder.start()
        last = nil
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                // Les photos guettent l'instant où l'iPhone bouge le moins : trois fois plus souvent que le relevé.
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled, let self else { return }
                beat += 1
                if !isDemonstration { steady(); if ring == nil { snap() } else { turnAround() } }
                guard beat % 3 == 0 else { continue }
                if !isPlacing { elapsed += 0.1 }
                if savedAt.timeIntervalSinceNow < -30, saving == nil { Task { await self.save() } }
                #if DEBUG
                if isDemonstration { demonstrate(); continue }
                #endif
                look()
            }
        }
    }
    func pause() {
        guard phase == .scanning else { return }
        loop?.cancel(); loop = nil
        relax()
        endRing()
        survey.finder.stop()
        set(nil)
        guide.rest(); aimed = nil; way = nil
        phase = .paused
        Task { await save() }
    }
    #if DEBUG
    /// Sans LiDAR : une pièce inventée. À la reprise, elle arrive décalée de quelques centimètres, comme en vrai.
    private func demonstrate() {
        guard !isBusy, !isShooting, turn < ExampleRoom.count else { return }
        let i = turn
        turn += 1
        spotter.demonstrate(ExampleRoom().scan)
        var f = ExampleRoom().frame(i)
        f.camera.pose.center += shift
        if isPlacing { return place(f) }
        feed(f, at: Double(i))
        if keepsPhotos {
            let m = nextMoment
            shoot { var p = ExampleRoom().photo(i); p.view.moment = m; return await $0.add(p) }
        }
    }
    #endif
    func finish() async {
        guard phase == .scanning || phase == .paused, let builder else { return }
        // La maquette disparaît avec la caméra : son image se prend maintenant.
        let last = room, picture = survey.onScan != nil && last != nil && scenery.view.bounds.width > 10 ? scenery.view.snapshot().pngData() : nil
        pause()
        phase = .working("Assemblage de la surface")
        spotter.stop()
        await building?.value
        await shooting?.value
        // Le brouillon contient alors tout : si l'assemblage échoue, rien n'est perdu.
        await save()
        let found = rooms
        let (skin, turn) = await builder.finish(scan: spotter.scan?.moved(nudge), rooms: found, isRoom: fineness != .object, eyes: album.views.map(\.camera))
        guard skin.triangles.count >= 900 else {
            problem = "Presque rien n'a été relevé. Reprenez, plus lentement et de plus près."
            phase = .paused
            return
        }
        // Un scan complété garde le réglage au mètre ruban de l'original : c'est le même volume.
        let old = draft?.source.flatMap { survey.capture($0) }
        let c = Capture(name: old.map(\.name).map { String("\($0), complété".prefix(60)) } ?? "Scan du \(Date().formatted(.dateTime.day().month().hour().minute()))", skin: skin, voxel: Double(fineness.voxel), turn: turn, scale: old?.shape == .scanned ? old?.scale : nil,
                        place: draft?.place?.turned(Double(turn)))
        if await survey.store(c, skin, thumbnail: SkinScene.thumbnail(skin)) {
            // La surface est à l'abri : la caméra et la mémoire du scan ne servent plus.
            view.session.pause()
            drawing.childNodes.forEach { $0.removeFromParentNode() }
            draw([]); dusk.removeFromParentNode()
            gaps?.removeFromParentNode(); gaps = nil; room = nil; wrist = nil
            tiles = [:]
            await builder.clear()
            await layOut(found, for: c)
            let views = await album.views.map { $0.turned(turn) }
            await survey.close(into: c, views: views)
            if !pins.isEmpty {
                do { try survey.archive.save(pins.map { $0.turned(Double(turn)) }, on: .scan(c.id)) } catch { survey.report("Le scan est gardé, mais pas ses notes : \(error.localizedDescription)") }
            }
            // Le même volume, tourné autrement : les notes de l'original y retrouvent leur place.
            if let old { let a = Double(turn - (old.turn ?? 0)); try? survey.archive.copyPins(from: old.id, to: c.id) { V3($0.x * cos(a) - $0.z * sin(a), $0.y, $0.x * sin(a) + $0.z * cos(a)) } }
            if Faces.isOn, !views.isEmpty { phase = .working("Floutage des visages"); _ = await survey.hideFaces(c) }
            if views.count >= Painter.few {
                phase = .working("Pose des \(views.count) photos")
                await survey.dress(c, skin)
            }
            finished = c.id
            survey.onScan?(survey.capture(c.id) ?? c, ScanNote(app: Diagnostic.version, system: UIDevice.current.systemVersion, seconds: elapsed, finish: fineness.rawValue, items: last?.items.map(\.rawValue) ?? [],
                                                               seen: last?.share, holes: last?.holes.count, isHot: [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)), picture)
        }
        phase = .paused
    }

    /// Le plan 3D de la pièce, aux murs remesurés avec toutes les images du scan. Il porte l'identifiant du scan.
    private func layOut(_ rooms: [RoomScan], for c: Capture) async {
        let laid = rooms.filter(\.isLaid)
        guard fineness != .object, !laid.isEmpty else { return }
        phase = .working("Plan 3D et mesure des murs")
        let film = survey.archive.draftFootage, bias = survey.phoneBias, place = draft?.place, scale = c.scale
        let plan = await Task.detached(priority: .userInitiated) { () -> FloorPlan in
            let frames = Footage(contentsOf: film)?.keyframes() ?? []
            var p = Recording(scans: laid, frames: frames).plan(bias: bias, place: place)
            if let scale { p.calibrate(scale) }
            return p
        }.value
        survey.store(Building(id: c.id, name: c.name, createdAt: c.createdAt, plan: plan))
    }

    // MARK: Images

    /// Une image toutes les 100 ms au mieux, seulement quand le repérage est sûr et la précédente rangée.
    private func look() {
        guard phase == .scanning, let f = view.session.currentFrame, f.timestamp != last?.time else { return }
        let pose = nudge.applied(to: Pose(f.camera.transform)), p = pose.center, before = last
        last = (f.timestamp, p)
        let speed = before.map { b in let e = p - b.position; return (e * e).sum().squareRoot() / max(f.timestamp - b.time, 0.01) } ?? 0
        watchOver(f, speed)
        shade(); trace(f)
        guard case .normal = f.camera.trackingState, !isFull else { return }
        if isPlacing {
            if !isBusy, f.timestamp - sightedAt > 0.2, let d = DepthFrame(f) { sightedAt = f.timestamp; place(d) }
            return
        }
        // Un objet seul n'a ni murs ni meubles autour.
        if fineness != .object { spotter.follow(view.session, f) }
        survey.finder.look(pose, at: f.timestamp)
        guard !isBusy, let d = DepthFrame(f) else { return }
        feed(d, at: f.timestamp)
    }
    // MARK: Photo 360°

    /// Commence sur place : le téléphone ne doit plus changer d'endroit, seulement tourner.
    func beginRing() {
        guard phase == .scanning, keepsPhotos, !isPlacing, ring == nil, let f = view.session.currentFrame, case .normal = f.camera.trackingState else { return }
        let r = Ring(at: Pose(f.camera.transform))
        ring = r
        dots = r.targets.map { d in
            let ball = SCNSphere(radius: 0.03), n = SCNNode(geometry: ball), p = r.center + d * 1.3
            ball.firstMaterial?.lightingModel = .constant
            ball.firstMaterial?.readsFromDepthBuffer = false
            n.simdPosition = SIMD3(Float(p.x), Float(p.y), Float(p.z)); n.renderingOrder = 50
            view.scene.rootNode.addChildNode(n)
            return n
        }
        mark(Pose(f.camera.transform))
    }
    func endRing() {
        dots.forEach { $0.removeFromParentNode() }
        dots = []; ring = nil
    }
    private func turnAround() {
        guard var r = ring, let f = view.session.currentFrame, case .normal = f.camera.trackingState else { return }
        let raw = Pose(f.camera.transform)
        // La photo précédente est encore en cours d'écriture : on garde la position, sans rien prendre.
        guard !isShooting else { return }
        let isReady = r.wants(raw, at: f.timestamp)
        ring = r
        if isReady { take(f) }
        if r.isComplete { rounds += 1; endRing() } else { mark(raw) }
    }
    /// Le point à viser est gros et orange ; ceux déjà pris disparaissent.
    private func mark(_ p: Pose) {
        guard let r = ring else { return }
        let next = r.next(from: p)
        for (i, n) in dots.enumerated() {
            n.isHidden = r.done.contains(i)
            n.simdScale = SIMD3(repeating: i == next ? 1.7 : 1)
            n.geometry?.firstMaterial?.diffuse.contents = i == next ? UIColor.systemOrange : UIColor.white
        }
    }
    private func take(_ f: ARFrame) {
        let v = viewpoint(f), h = PhotoAlbum.Held(buffer: f.capturedImage)
        picker.remember([v])
        shoot { await $0.add(h, v) }
    }
    private func viewpoint(_ f: ARFrame) -> Viewpoint {
        let pose = nudge.applied(to: Pose(f.camera.transform)), k = f.camera.intrinsics, size = f.camera.imageResolution
        // ARKit compte depuis le coin de l'image, le moteur depuis le milieu du premier pixel.
        var v = Viewpoint(camera: DepthCamera(fx: Double(k.columns.0.x), fy: Double(k.columns.1.y), cx: Double(k.columns.2.x) - 0.5, cy: Double(k.columns.2.y) - 0.5, pose: pose), width: Int(size.width), height: Int(size.height))
        v.moment = nextMoment
        return v
    }
    /// Garde la photo si elle montre du neuf et qu'elle est assez nette.
    private func snap() {
        guard keepsPhotos, !isShooting, !isPlacing, !isFull, phase == .scanning, let f = view.session.currentFrame, case .normal = f.camera.trackingState else { return }
        let pose = nudge.applied(to: Pose(f.camera.transform))
        guard picker.wants(pose, at: f.timestamp, exposure: f.camera.exposureDuration, focal: Double(f.camera.intrinsics.columns.0.x)) else { return }
        let v = viewpoint(f), h = PhotoAlbum.Held(buffer: f.capturedImage)
        shoot { [v] in await $0.add(h, v) }
    }
    /// Pose courte tant que la lumière suffit : le soir, l'iPhone pose longtemps, et toutes les photos prises en marchant seraient floues.
    /// Quand le capteur est déjà au bout de sa sensibilité, la pose s'allonge d'un cran : une photo trop sombre ne vaut pas mieux.
    private func steady() {
        guard keepsPhotos, shutAt.timeIntervalSinceNow < -1, let c = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        let steps: [Int32] = [120, 90, 60], most = c.activeFormat.maxISO, isFirst = shutAt == .distantPast
        shutAt = Date()
        var next = shutter
        if c.iso > most * 0.9 { next = min(shutter + 1, steps.count - 1) } else if c.iso < most * 0.35 { next = max(shutter - 1, 0) }
        guard isFirst || next != shutter else { return }
        shutter = next
        limit(c, CMTime(value: 1, timescale: steps[next]))
    }
    /// `.invalid` rend à l'iPhone son réglage habituel.
    private func limit(_ c: AVCaptureDevice, _ t: CMTime) {
        if t.isValid, t < c.activeFormat.minExposureDuration || t > c.activeFormat.maxExposureDuration { return }
        guard (try? c.lockForConfiguration()) != nil else { return }
        c.activeMaxExposureDuration = t
        c.unlockForConfiguration()
    }
    private func relax() {
        guard shutAt != .distantPast, let c = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        shutAt = .distantPast; shutter = 0
        limit(c, .invalid)
    }
    private func watch(_ p: Pose) {
        eye = V2(p.center.x, p.center.z); aim = atan2(-p.z.x, p.z.z)
        if room != nil { scenery.look(eye: eye, aim: aim) }
    }
    /// Maquette et carreaux orange, refaits ensemble : ils disent la même chose.
    private func show(_ r: LiveRoom) {
        room = r
        scenery.show(r)
        scenery.look(eye: eye, aim: aim)
        gaps?.removeFromParentNode()
        gaps = LiveRoomScene.missing(r.holes, isOverCamera: true)
        if let gaps { drawing.addChildNode(gaps) }
    }
    /// Une photo à la fois : ARKit s'arrête si l'app retient trop d'images.
    private func shoot(_ take: @escaping @Sendable (PhotoAlbum) async -> Int) {
        isShooting = true
        shooting = Task { [weak self, album] in
            let n = await take(album)
            self?.photos = n
            self?.isShooting = false
        }
    }
    /// À la reprise : huit images bien repérées suffisent à remettre la suite exactement sur la surface.
    private func place(_ d: DepthFrame) {
        guard let builder else { return }
        var d = d
        d.camera.pose = nudge.applied(to: d.camera.pose)
        sightings.append(d)
        guard sightings.count >= 8 else { return }
        let few = sightings
        sightings.removeFirst(4)
        isBusy = true
        building = Task { [weak self] in
            let answer = await builder.settle(few)
            guard let self else { return }
            isBusy = false
            guard let found = answer, isPlacing else { return }
            let n = found.after(nudge)
            nudge = n; isPlacing = false; isFresh = true; sightings = []; problem = nil; last = nil
            let o = n.undone(.zero), x = n.undone(V3(1, 0, 0)) - o, y = n.undone(V3(0, 1, 0)) - o, z = n.undone(V3(0, 0, 1)) - o
            func column(_ v: V3, _ w: Float) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), w) }
            drawing.simdTransform = simd_float4x4(column(x, 0), column(y, 0), column(z, 0), column(o, 1))
            set(nil)
        }
    }
    /// Image du trajet que suivra la photo prise maintenant.
    private var nextMoment: Int? { moment.map { isFresh ? $0 + 1 : $0 } }
    private func feed(_ raw: DepthFrame, at time: TimeInterval) {
        guard let builder else { return }
        var d = raw
        d.camera.pose = nudge.applied(to: raw.camera.pose)
        watch(d.camera.pose)
        aimed = d.aimed
        guide.see(d.sight, at: time)
        isBusy = true
        let isDrawing = drawnAt.timeIntervalSinceNow < -0.4, isFirst = isFresh, scan = spotter.scan?.moved(nudge)
        let album = isDrawing && keepsPhotos ? album : nil
        building = Task { [weak self] in
            let views = await album?.views ?? []
            let r = await builder.add(d, at: time, isFresh: isFirst, isDrawing: isDrawing, scan: scan, views: views)
            guard let self else { return }
            isBusy = false
            if isFirst { isFresh = false }
            isFull = r.isFull; moment = r.moment
            guard isDrawing else { return }
            drawnAt = Date()
            area = r.area
            map = r.map
            if let g = r.gallery { gallery = g }
            guide.grow(area: r.area, map: r.map, photos: gallery, eye: eye, aim: aim, at: time)
            switch guide.hint(at: time) {
            case .gap(let w)?, .photos(let w)?: way = w
            default: way = nil
            }
            for t in r.tiles { show(t) }
            if let room = r.room { show(room); wrist = WristPlan(scan.map { [$0] } ?? [], holes: room.holes, map: r.map) }
            survey.statusChanged()
        }
    }
    private func watchOver(_ f: ARFrame, _ speed: Double) {
        if isPlacing {
            if case .normal = f.camera.trackingState { set(ScanAdvice("Visez un coin déjà scanné, avec le sol")) } else { set(ScanAdvice("Revenez là où vous étiez, et visez la même chose")) }
        } else if case .limited(let reason) = f.camera.trackingState, reason != .initializing {
            set(reason == .excessiveMotion ? ScanAdvice("Ralentissez", isUrgent: true, .slow) : ScanAdvice("Repérage perdu : revenez vers une zone déjà vue", isUrgent: true, .lost))
        } else if isFull { set(ScanAdvice("Zone trop grande : terminez ce scan, puis commencez-en un autre", isUrgent: true, .limit)) }
        else if Self.isMemoryShort { pause(); problem = "Mémoire presque pleine : terminez ce scan, puis commencez-en un autre." }
        else if speed > 1.2 { set(ScanAdvice("Ralentissez", isUrgent: true, .slow)) }
        else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) { set(ScanAdvice("L'iPhone chauffe : terminez ce scan", isUrgent: true, .limit)) }
        else if keepsPhotos, picker.isHurried { set(ScanAdvice("Plus lentement : les photos seraient floues", .slow)) }
        else if let h = guide.hint(at: f.timestamp) { set(Self.advice(h)) }
        else if let l = f.lightEstimate, l.ambientIntensity < 80 { set(ScanAdvice("Trop sombre : les couleurs seront ternes")) }
        else { set(nil) }
    }
    private static func advice(_ h: Guide.Hint) -> ScanAdvice {
        switch h {
        case .close: ScanAdvice("Trop près : reculez un peu", .close)
        case .far: ScanAdvice("Trop loin pour être précis : approchez-vous", .far)
        case .blind: ScanAdvice("Vitre, miroir ou noir brillant : le LiDAR voit mal ici", .blind)
        case .gap(let w): ScanAdvice("Il manque un mur \(w.words)", .gap)
        case .photos(let w): ScanAdvice("Peu de photos \(w.words) : repassez-y lentement", .gap)
        case .complete: ScanAdvice("Tout le tour est vu : vous pouvez terminer", .complete)
        }
    }
    private func set(_ a: ScanAdvice?) {
        guard a != advice else { return }
        advice = a
        survey.statusChanged()
    }
    private static var isMemoryShort: Bool {
        // Zéro : iOS ne donne pas la réponse.
        let free = os_proc_available_memory()
        return free > 0 && free < 600_000_000
    }
    private static var freeSpace: Int64 {
        (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
    }

    // MARK: Aperçu

    /// Un voile sombre couvre ce qui n'est pas encore vu. La surface relevée l'écarte : l'image y redevient claire, puis un fin quadrillage blanc
    /// se pose là où le relevé est précis. Rien n'est teinté.
    private static let paint: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.blendMode = .alpha
        return m
    }()
    private static let ink: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(white: 1, alpha: 0.6)
        m.writesToDepthBuffer = false
        return m
    }()
    /// Lignes des murs : toujours visibles, comme dans le scan d'un plan.
    private static let chalk: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
        return m
    }()
    private let dusk: SCNNode = {
        let g = SCNPlane(width: 400, height: 400), m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(white: 0, alpha: 0.55)
        m.writesToDepthBuffer = false
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(0, 0, -60); n.renderingOrder = 10
        return n
    }()
    /// Les arêtes viennent des surfaces planes d'ARKit, dans son repère : elles suivent l'image sans attendre la surface.
    private func trace(_ f: ARFrame) {
        guard tracedAt.timeIntervalSinceNow < -0.3 else { return }
        tracedAt = Date()
        draw(Tracing.edges(f.anchors.compactMap { ($0 as? ARPlaneAnchor).flatMap(Panel.init) }))
    }
    private func draw(_ edges: [Tracing.Edge]) {
        guard edges != traced else { return }
        traced = edges
        outline.childNodes.forEach { $0.removeFromParentNode() }
        for e in edges {
            let g = SCNCapsule(capRadius: 0.005, height: e.length + 0.01), n = SCNNode(geometry: g), m = (e.a + e.b) / 2
            g.radialSegmentCount = 8; g.capSegmentCount = 4
            g.materials = [Self.chalk]
            n.position = SCNVector3(m.x, m.y, m.z)
            n.look(at: SCNVector3(e.b.x, e.b.y, e.b.z), up: SCNVector3(0.31, 0.94, 0.13), localFront: SCNVector3(0, 1, 0))
            n.renderingOrder = 20
            outline.addChildNode(n)
        }
    }
    /// Le voile suit la caméra, et n'apparaît que pendant le relevé.
    private func shade() {
        let isOn = phase == .scanning || phase == .paused
        if isOn, dusk.parent !== view.pointOfView { dusk.removeFromParentNode(); view.pointOfView?.addChildNode(dusk) }
        dusk.isHidden = !isOn
        outline.isHidden = !isOn
    }
    private func show(_ t: SkinTile) {
        let old = tiles[t.region]
        guard t.count > 0 else { old?.removeFromParentNode(); tiles[t.region] = nil; return }
        let g = SCNGeometry(sources: [SkinScene.source(t.positions, .vertex, t.vertices), SkinScene.source(t.colours, .color, t.vertices)],
                            elements: [SCNGeometryElement(data: t.triangles, primitiveType: .triangles, primitiveCount: t.count, bytesPerIndex: 4)])
        g.materials = [Self.paint]
        let n = old ?? SCNNode()
        n.geometry = g
        n.childNodes.forEach { $0.removeFromParentNode() }
        if t.strokes > 0 {
            let l = SCNGeometry(sources: [SkinScene.source(t.grid, .vertex, t.strokes * 2)], elements: [SCNGeometryElement(data: t.links, primitiveType: .line, primitiveCount: t.strokes, bytesPerIndex: 4)])
            l.materials = [Self.ink]
            let k = SCNNode(geometry: l)
            k.renderingOrder = 5
            n.addChildNode(k)
        }
        if old == nil { tiles[t.region] = n; drawing.addChildNode(n) }
        #if DEBUG
        if isDemonstration, view.pointOfView?.name != "essai" {
            // Sans caméra, l'aperçu est regardé depuis un point fixe.
            let n = SCNNode()
            n.name = "essai"; n.camera = SCNCamera(); n.camera?.zNear = 0.01
            n.position = SCNVector3(0.3, 2, 0.3); n.look(at: SCNVector3(2, 0.4, 1.6))
            view.scene.rootNode.addChildNode(n)
            view.pointOfView = n
        }
        if isDemonstration { draw(Tracing.edges(ExampleRoom().panels)) }
        #endif
        shade()
    }
}

/// Après un appel ou un passage par une autre app, ARKit cherche à se repérer comme avant au lieu de repartir de zéro :
/// sinon, la suite du scan se poserait au mauvais endroit.
private final class Relocalizer: NSObject, ARSessionDelegate {
    var onInterruption: (() -> Void)?
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    nonisolated func sessionWasInterrupted(_ session: ARSession) { Task { @MainActor in onInterruption?() } }
}
/// Repères visuels d'ARKit, passés d'une file à l'autre sans être modifiés.
private nonisolated struct Landmarks: @unchecked Sendable {
    let map: ARWorldMap?
    init(_ m: ARWorldMap?) { map = m }
}

extension Panel {
    init?(_ a: ARPlaneAnchor) {
        let t = a.transform, e = a.planeExtent, turn = e.rotationOnYAxis
        func way(_ x: Float, _ z: Float) -> V3 { let v = t * SIMD4<Float>(x, 0, z, 0); return V3(Double(v.x), Double(v.y), Double(v.z)) }
        let c = t * SIMD4<Float>(a.center, 1), kind: Kind
        switch a.classification {
        case .wall: kind = .wall
        case .floor: kind = .floor
        case .ceiling: kind = .ceiling
        case .table: kind = .other
        default:
            guard a.alignment == .vertical else { return nil }
            kind = .wall
        }
        self.init(kind, center: V3(Double(c.x), Double(c.y), Double(c.z)), x: way(cos(turn), -sin(turn)), z: way(sin(turn), cos(turn)), width: Double(e.width), depth: Double(e.height))
    }
}

/// Morceau de surface prêt à dessiner.
nonisolated struct SkinTile: Sendable {
    var region: SIMD3<Int32>, vertices: Int, count: Int, positions: Data, colours: Data, triangles: Data
    /// Quadrillage : nombre de traits, leurs bouts, et leur ordre.
    var strokes: Int, grid: Data, links: Data
    init(_ region: SIMD3<Int32>, _ s: Skin) {
        self.region = region; vertices = s.positions.count; count = s.triangles.count / 3
        positions = s.positions.withUnsafeBytes { Data($0) }
        triangles = s.triangles.withUnsafeBytes { Data($0) }
        // Encore un peu voilé tant que l'endroit est vu de trop loin ou trop peu.
        colours = s.colours.map { c in SIMD4<Float>(0, 0, 0, 0.26 * (1 - min(1, Float(c.w) / 120))) }.withUnsafeBytes { Data($0) }
        let g = Tracing.grid(s)
        strokes = g.count / 2
        grid = g.withUnsafeBytes { Data($0) }
        links = (0..<UInt32(g.count)).map { $0 }.withUnsafeBytes { Data($0) }
    }
}

/// Construit la surface hors de l'écran, une image à la fois.
private actor SkinBuilder {
    nonisolated struct Progress: Sendable { var isFull: Bool, area: Double, tiles: [SkinTile], moment: Int?, map: CoverageMap? = nil, room: LiveRoom? = nil, gallery: Gallery? = nil }
    private var volume: Volume
    private var areas: [SIMD3<Int32>: Double] = [:]
    private var coverage = Coverage()
    private var modelledAt = Date.distantPast, countedAt = Date.distantPast
    /// Images du trajet, pour le redresser à la fin. Toutes, ou aucune.
    private var footage: FootageWriter?
    private let images: URL?
    private var keptAt = -Double.infinity, wasCut = false
    init(voxel: Float, reach: Float, footage url: URL?) { volume = Volume(voxel: voxel, reach: reach); footage = url.map(FootageWriter.init); images = url }
    /// Reprend un volume enregistré, et ses images si elles ont été gardées depuis le début.
    init(contentsOf url: URL, footage images: URL) throws {
        volume = try Volume(contentsOf: url)
        self.images = images
        if FileManager.default.fileExists(atPath: images.path) { footage = FootageWriter(images) }
    }
    func write(to url: URL) throws { try volume.write(to: url) }
    func settle(_ f: [DepthFrame]) -> Nudge? { volume.settle(f)?.nudge }

    /// `isFresh` : première image après un recalage.
    func add(_ f: DepthFrame, at time: TimeInterval, isFresh: Bool, isDrawing: Bool, scan: RoomScan?, views: [Viewpoint]) -> Progress {
        volume.add(f)
        wasCut = wasCut || isFresh
        if let w = footage, wasCut || time < keptAt || time - keptAt > Footage.pace - 0.03 {
            keptAt = time
            if (try? w.append(f, isFresh: wasCut)) == true { wasCut = false } else { w.discard(); footage = nil }
        }
        return isDrawing ? progress(eye: f.camera.pose.center, scan: scan, views: views) : Progress(isFull: volume.isFull, area: 0, tiles: [], moment: moment)
    }
    private var moment: Int? { footage.flatMap { $0.count > 0 ? $0.count - 1 : nil } }
    /// `eye` : place de l'iPhone, pour dessiner le plan de l'étage où il se trouve.
    /// `scan` : murs et meubles reconnus. La maquette se refait une fois par seconde au plus.
    func progress(eye: V3? = nil, scan: RoomScan? = nil, views: [Viewpoint] = []) -> Progress {
        let changes = volume.updates()
        for c in changes { areas[c.region] = c.skin.area; coverage.set(c.region, c.skin) }
        let map = eye.flatMap(coverage.map)
        var room: LiveRoom?
        if let eye, modelledAt.timeIntervalSinceNow < -1 { room = LiveRoom(scan, coverage, map: map, eye: eye); modelledAt = Date() }
        var gallery: Gallery?
        if !views.isEmpty, countedAt.timeIntervalSinceNow < -3 {
            let start = Date()
            gallery = Gallery(views, coverage)
            // Un grand logement se compte plus lentement : jamais plus d'une seconde sur vingt.
            countedAt = Date().addingTimeInterval(max(0, Date().timeIntervalSince(start) * 20 - 3))
        }
        return Progress(isFull: volume.isFull, area: areas.values.reduce(0, +), tiles: changes.map { SkinTile($0.region, $0.skin) }, moment: moment, map: map, room: room, gallery: gallery)
    }
    func clear() { volume = Volume(voxel: 1); areas = [:]; coverage = Coverage(); footage = nil }
    /// La surface nettoyée, complétée là où c'est sûr, alignée sur les murs, et l'angle dont elle a tourné.
    /// `isRoom` : un objet n'a ni mur ni sol à compléter.
    func finish(scan: RoomScan?, rooms: [RoomScan], isRoom: Bool, eyes: [DepthCamera]) -> (Skin, Float) {
        let film = footage == nil ? nil : images.flatMap { Footage(contentsOf: $0) }
        var s = volume.skin().finished(voxel: volume.voxel)
        if isRoom { s = s.cleared(rooms, footage: film) }
        let a = s.wallAngle
        if isRoom { s = s.rebuilt(voxel: volume.voxel, scan: scan, footage: film).completed(voxel: volume.voxel, volume: volume, scans: rooms, eyes: eyes) }
        return (s.turned(-a), -a)
    }
}

extension DepthFrame {
    /// Copie la profondeur et la photo du même instant. Vide si ARKit ne donne pas de profondeur.
    nonisolated init?(_ f: ARFrame) {
        guard var d = DepthImage.read(f.sceneDepth, f.camera, { d in DepthFrame(camera: d.camera, width: d.width, height: d.height, depth: d.metres, confidence: d.trust) }) else { return nil }
        let w = 512, h = 384
        if let c = Self.colours(f.capturedImage, w, h) { d.colour = c; d.colourWidth = w; d.colourHeight = h }
        self = d
    }
    /// L'appareil photo donne la lumière et la couleur séparément : les voici en rouge, vert, bleu, à la taille voulue.
    private nonisolated static func colours(_ b: CVPixelBuffer, _ w: Int, _ h: Int) -> [UInt8]? {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self), let chroma = CVPixelBufferGetBaseAddressOfPlane(b, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let W = CVPixelBufferGetWidth(b), H = CVPixelBufferGetHeight(b), rowY = CVPixelBufferGetBytesPerRowOfPlane(b, 0), rowC = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        guard W >= w * 2, H >= h * 2 else { return nil }
        return [UInt8](unsafeUninitializedCapacity: w * h * 3) { out, n in
            for y in 0..<h {
                let v = (2 * y + 1) * H / (2 * h)
                for x in 0..<w {
                    let u = (2 * x + 1) * W / (2 * w), p = luma + v * rowY + u, c = chroma + (v / 2) * rowC + (u / 2) * 2
                    let light = (Int(p[0]) + Int(p[-1]) + Int((p - rowY)[0]) + Int((p - rowY)[-1])) * 256, blue = Int(c[0]) - 128, red = Int(c[1]) - 128, i = (y * w + x) * 3
                    func byte(_ v: Int) -> UInt8 { UInt8(max(0, min(255, v >> 10))) }
                    // Coefficients de la norme BT.601, multipliés par 1024.
                    out[i] = byte(light + 1436 * red); out[i + 1] = byte(light - 352 * blue - 731 * red); out[i + 2] = byte(light + 1815 * blue)
                }
            }
            n = w * h * 3
        }
    }
}
