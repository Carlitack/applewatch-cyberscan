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
    var keepsPhotos = UserDefaults.standard.object(forKey: "cwScanPhotos") as? Bool ?? true { didSet { UserDefaults.standard.set(keepsPhotos, forKey: "cwScanPhotos") } }
    private(set) var phase = Phase.ready { didSet { if phase != oldValue { survey.statusChanged() } } }
    /// Surface relevée, en mètres carrés.
    private(set) var area = 0.0
    private(set) var advice: (text: String, isUrgent: Bool)?
    private(set) var problem: String?
    private(set) var elapsed: TimeInterval = 0
    /// Photos gardées, qui seront posées sur la surface.
    private(set) var photos = 0
    /// Scan gardé, à ouvrir.
    private(set) var finished: UUID?
    let survey: SurveyModel
    let isDemonstration: Bool

    @ObservationIgnored let view = ARSCNView(frame: .zero)
    @ObservationIgnored private let drawing = SCNNode()
    @ObservationIgnored private var tiles: [SIMD3<Int32>: SCNNode] = [:]
    @ObservationIgnored private var builder: SkinBuilder?
    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var isBusy = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var last: (time: TimeInterval, position: V3)?
    @ObservationIgnored private var drawnAt = Date.distantPast
    @ObservationIgnored private var isFull = false
    @ObservationIgnored private let watcher = Relocalizer()
    @ObservationIgnored private var album = PhotoAlbum()
    @ObservationIgnored private var picker = PhotoPicker()
    @ObservationIgnored private var shooting: Task<Void, Never>?
    @ObservationIgnored private var isShooting = false

    static var isSupported: Bool { MeterModel.isSupported }

    init(_ s: SurveyModel) {
        survey = s
        isDemonstration = s.isTesting && !Self.isSupported
        view.scene.rootNode.addChildNode(drawing)
        view.automaticallyUpdatesLighting = false
        view.session.delegate = watcher
    }
    var hasStarted: Bool { builder != nil }

    // MARK: Montre

    var status: SurveyStatus {
        let seen = Units.squareMetres(area)
        return switch phase {
        case .ready: SurveyStatus(stage: .ready, title: "Scan 3D", detail: problem ?? fineness.title, commands: [.scan])
        case .scanning: SurveyStatus(stage: .scanning, title: "Scan 3D", detail: "\(seen) relevés", advice: advice?.text, isUrgent: advice?.isUrgent ?? false, commands: [.pause, .finish])
        case .paused: SurveyStatus(stage: .ready, title: "En pause", detail: problem ?? "\(seen) relevés", commands: [.scan, .finish])
        case .working(let what): SurveyStatus(stage: .working, title: what, detail: "\(seen) relevés")
        }
    }
    func perform(_ c: SurveyCommand) {
        switch c {
        case .scan: Task { await start() }
        case .pause: pause()
        case .finish: Task { await finish() }
        default: break
        }
    }

    // MARK: Écran

    func appear() async {
        survey.open(self)
        guard Self.isSupported else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { problem = "Caméra refusée. Réglages › CYBER WATCH › Appareil photo."; return }
        UIApplication.shared.isIdleTimerDisabled = true
        let c = ARWorldTrackingConfiguration()
        c.frameSemantics = .sceneDepth
        view.session.run(c, options: [.resetTracking, .removeExistingAnchors])
    }
    func disappear() {
        loop?.cancel(); loop = nil
        view.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
        survey.close(self)
        Task { [album] in await album.discard() }
    }

    /// Commence, ou reprend après une pause : le repérage n'a pas cessé, la suite s'ajoute au même endroit.
    func start() async {
        guard phase == .ready || phase == .paused else { return }
        problem = nil
        if builder == nil {
            guard Self.freeSpace > 1_000_000_000 else { problem = "Moins de 1 Go libre sur l'iPhone. Faites de la place avant de scanner."; return }
            builder = SkinBuilder(voxel: fineness.voxel, reach: fineness.reach)
            picker = fineness.picker
        }
        phase = .scanning
        last = nil
        loop?.cancel()
        loop = Task { [weak self] in
            var turn = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self else { return }
                elapsed += 0.1
                #if DEBUG
                if isDemonstration {
                    if !isBusy, !isShooting, turn < ExampleRoom.count {
                        let i = turn
                        turn += 1
                        feed(ExampleRoom().frame(i))
                        if keepsPhotos { shoot { await $0.add(ExampleRoom().photo(i)) } }
                    }
                    continue
                }
                #endif
                look()
            }
        }
    }
    func pause() {
        guard phase == .scanning else { return }
        loop?.cancel(); loop = nil
        set(nil)
        phase = .paused
    }
    func finish() async {
        guard phase == .scanning || phase == .paused, let builder else { return }
        pause()
        phase = .working("Assemblage de la surface")
        await building?.value
        await shooting?.value
        let (skin, turn) = await builder.finish()
        guard skin.triangles.count >= 900 else {
            problem = "Presque rien n'a été relevé. Reprenez, plus lentement et de plus près."
            phase = .paused
            return
        }
        let c = Capture(name: "Scan du \(Date().formatted(.dateTime.day().month().hour().minute()))", skin: skin, voxel: Double(fineness.voxel), turn: turn)
        if await survey.store(c, skin, thumbnail: SkinScene.thumbnail(skin)) {
            // La surface est à l'abri : la caméra et la mémoire du scan ne servent plus.
            view.session.pause()
            drawing.childNodes.forEach { $0.removeFromParentNode() }
            tiles = [:]
            await builder.clear()
            let shots = await album.close(turn: turn)
            if shots.views.count >= Painter.few {
                phase = .working("Pose des \(shots.views.count) photos")
                await survey.dress(c, skin, files: shots.files, views: shots.views)
            }
            finished = c.id
        }
        phase = .paused
    }

    // MARK: Images

    /// Une image toutes les 100 ms au mieux, seulement quand le repérage est sûr et la précédente rangée.
    private func look() {
        guard phase == .scanning, let f = view.session.currentFrame, f.timestamp != last?.time else { return }
        let pose = Pose(f.camera.transform), p = pose.center, before = last
        last = (f.timestamp, p)
        let speed = before.map { b in let e = p - b.position; return (e * e).sum().squareRoot() / max(f.timestamp - b.time, 0.01) } ?? 0
        watchOver(f, speed)
        guard case .normal = f.camera.trackingState, !isFull else { return }
        let k = f.camera.intrinsics, size = f.camera.imageResolution
        if keepsPhotos, !isShooting, picker.wants(pose, at: f.timestamp, exposure: f.camera.exposureDuration, focal: Double(k.columns.0.x)) {
            // ARKit compte depuis le coin de l'image, le moteur depuis le milieu du premier pixel.
            let v = Viewpoint(camera: DepthCamera(fx: Double(k.columns.0.x), fy: Double(k.columns.1.y), cx: Double(k.columns.2.x) - 0.5, cy: Double(k.columns.2.y) - 0.5, pose: pose), width: Int(size.width), height: Int(size.height)), h = PhotoAlbum.Held(buffer: f.capturedImage)
            shoot { await $0.add(h, v) }
        }
        guard !isBusy, let d = DepthFrame(f) else { return }
        feed(d)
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
    private func feed(_ d: DepthFrame) {
        guard let builder else { return }
        isBusy = true
        let isDrawing = drawnAt.timeIntervalSinceNow < -0.4
        building = Task { [weak self] in
            let r = await builder.add(d, isDrawing: isDrawing)
            guard let self else { return }
            isBusy = false
            isFull = r.isFull
            guard isDrawing else { return }
            drawnAt = Date()
            area = r.area
            for t in r.tiles { show(t) }
            survey.statusChanged()
        }
    }
    private func watchOver(_ f: ARFrame, _ speed: Double) {
        if case .limited(let reason) = f.camera.trackingState, reason != .initializing {
            set((reason == .excessiveMotion ? "Ralentissez" : "Repérage perdu : revenez vers une zone déjà vue", true))
        } else if isFull { set(("Zone trop grande : terminez ce scan, puis commencez-en un autre", true)) }
        else if Self.isMemoryShort { pause(); problem = "Mémoire presque pleine : terminez ce scan, puis commencez-en un autre." }
        else if speed > 1.2 { set(("Ralentissez", true)) }
        else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) { set(("L'iPhone chauffe : terminez ce scan", true)) }
        else if let l = f.lightEstimate, l.ambientIntensity < 80 { set(("Trop sombre : les couleurs seront ternes", false)) }
        else { set(nil) }
    }
    private func set(_ a: (text: String, isUrgent: Bool)?) {
        guard a?.text != advice?.text else { return }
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

    /// Orange : à revoir de plus près. Vert : bien relevé. Rien : pas encore vu.
    private static let paint: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.transparency = 0.5
        return m
    }()
    private func show(_ t: SkinTile) {
        let old = tiles[t.region]
        guard t.count > 0 else { old?.removeFromParentNode(); tiles[t.region] = nil; return }
        let g = SCNGeometry(sources: [SkinScene.source(t.positions, .vertex, t.vertices), SkinScene.source(t.colours, .color, t.vertices)],
                            elements: [SCNGeometryElement(data: t.triangles, primitiveType: .triangles, primitiveCount: t.count, bytesPerIndex: 4)])
        g.materials = [Self.paint]
        if let old { old.geometry = g } else {
            let n = SCNNode(geometry: g)
            tiles[t.region] = n
            drawing.addChildNode(n)
        }
        #if DEBUG
        if isDemonstration, view.pointOfView?.name != "essai" {
            // Sans caméra, l'aperçu est regardé depuis un point fixe.
            let n = SCNNode()
            n.name = "essai"; n.camera = SCNCamera(); n.camera?.zNear = 0.01
            n.position = SCNVector3(0.3, 2, 0.3); n.look(at: SCNVector3(2, 0.4, 1.6))
            view.scene.rootNode.addChildNode(n)
            view.pointOfView = n
        }
        #endif
    }
}

/// Après un appel ou un passage par une autre app, ARKit cherche à se repérer comme avant au lieu de repartir de zéro :
/// sinon, la suite du scan se poserait au mauvais endroit.
private nonisolated final class Relocalizer: NSObject, ARSessionDelegate {
    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
}

/// Morceau de surface prêt à dessiner.
nonisolated struct SkinTile: Sendable {
    var region: SIMD3<Int32>, vertices: Int, count: Int, positions: Data, colours: Data, triangles: Data
    init(_ region: SIMD3<Int32>, _ s: Skin) {
        self.region = region; vertices = s.positions.count; count = s.triangles.count / 3
        positions = s.positions.withUnsafeBytes { Data($0) }
        triangles = s.triangles.withUnsafeBytes { Data($0) }
        let weak = SIMD4<Float>(1, 0.3, 0.02, 1), good = SIMD4<Float>(0.04, 1, 0.22, 1)
        colours = s.colours.map { c in let q = min(1, Float(c.w) / 160); return weak * (1 - q) + good * q }.withUnsafeBytes { Data($0) }
    }
}

/// Construit la surface hors de l'écran, une image à la fois.
private actor SkinBuilder {
    nonisolated struct Progress: Sendable { var isFull: Bool, area: Double, tiles: [SkinTile] }
    private var volume: Volume
    private var areas: [SIMD3<Int32>: Double] = [:]
    init(voxel: Float, reach: Float) { volume = Volume(voxel: voxel, reach: reach) }

    func add(_ f: DepthFrame, isDrawing: Bool) -> Progress {
        volume.add(f)
        guard isDrawing else { return Progress(isFull: volume.isFull, area: 0, tiles: []) }
        let changes = volume.updates()
        for c in changes { areas[c.region] = c.skin.area }
        return Progress(isFull: volume.isFull, area: areas.values.reduce(0, +), tiles: changes.map { SkinTile($0.region, $0.skin) })
    }
    func clear() { volume = Volume(voxel: 1); areas = [:] }
    /// La surface nettoyée, alignée sur les murs, et l'angle dont elle a tourné.
    func finish() -> (Skin, Float) { let s = volume.skin().cleaned(), a = s.wallAngle; return (s.turned(-a), -a) }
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
