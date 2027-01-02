import CyberDesign
import SceneKit
import Survey
import SwiftUI
import UIKit

/// Matières de la maquette. Les motifs se calculent une fois, puis restent en mémoire.
enum HouseLook {
    private static var made: [Dollhouse.Matter: SCNMaterial] = [:]
    private static var pictures: [Dollhouse.Matter: CGImage] = [:]
    private static var raw: [Dollhouse.Matter: [UInt8]] = [:]
    private static var tinted: [String: SCNMaterial] = [:]

    /// Seulement ce qui est montré : une matière jamais choisie ne coûte rien.
    static func prepare(_ used: Set<Dollhouse.Matter>) async {
        let new = used.filter { made[$0] == nil }
        guard !new.isEmpty else { return }
        let pixels = await withTaskGroup(of: (Dollhouse.Matter, [UInt8]?).self) { g in
            for m in new { g.addTask(priority: .userInitiated) { (m, Grain.pixels(m)) } }
            var out: [Dollhouse.Matter: [UInt8]] = [:]
            for await r in g { if let p = r.1 { out[r.0] = p } }
            return out
        }
        for m in new {
            if let p = pixels[m], let i = image(p) { pictures[m] = i; raw[m] = p }
            made[m] = material(m)
        }
    }
    static func look(_ m: Dollhouse.Matter) -> SCNMaterial { made[m] ?? material(m) }
    /// La même matière, dans la vraie couleur du meuble ou du sol.
    static func look(_ m: Dollhouse.Matter, _ hue: V3?) -> SCNMaterial {
        guard let hue else { return look(m) }
        // Au centième près, l'œil ne voit pas de différence : deux chaises pareilles partagent leur matière.
        let h = (hue * 64).rounded(.toNearestOrEven) / 64, key = "\(m.rawValue) \(h.x) \(h.y) \(h.z)"
        if let s = tinted[key] { return s }
        guard let s = look(m).copy() as? SCNMaterial else { return look(m) }
        if let p = raw[m] { s.diffuse.contents = image(Grain.tinted(p, m, h)) } else { s.diffuse.contents = UIColor(red: h.x, green: h.y, blue: h.z, alpha: 1) }
        if tinted.count > 80 { tinted = [:] }
        tinted[key] = s
        return s
    }
    /// Ombre calculée d'avance : nette sur tous les écrans, là où l'effet d'Apple laisse des bords en escalier.
    private static func shade() -> SCNMaterial {
        let p = Grain.shade(), n = Int(Double(p.count / 4).squareRoot()), s = SCNMaterial()
        if let d = CGDataProvider(data: Data(p) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) {
            s.diffuse.contents = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                         provider: d, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        s.lightingModel = .constant; s.transparencyMode = .aOne; s.isDoubleSided = true; s.writesToDepthBuffer = false
        s.diffuse.wrapS = .clamp; s.diffuse.wrapT = .clamp
        return s
    }
    private static func material(_ m: Dollhouse.Matter) -> SCNMaterial {
        if m == .shade { return shade() }
        let g = Grain(m), s = SCNMaterial()
        s.lightingModel = .physicallyBased
        s.roughness.contents = NSNumber(value: g.roughness)
        s.metalness.contents = NSNumber(value: g.metalness)
        if let i = pictures[m] {
            let k = Float(1 / g.span)
            s.diffuse.contents = i
            s.diffuse.contentsTransform = SCNMatrix4MakeScale(k, k, 1)
            s.diffuse.wrapS = .repeat; s.diffuse.wrapT = .repeat
            s.diffuse.mipFilter = .linear; s.diffuse.maxAnisotropy = 8
        } else { s.diffuse.contents = UIColor(red: g.colour.x, green: g.colour.y, blue: g.colour.z, alpha: 1) }
        if g.opacity < 1 { s.transparency = g.opacity; s.writesToDepthBuffer = false; s.isDoubleSided = true }
        return s
    }
    private static func image(_ p: [UInt8]) -> CGImage? {
        let n = Int(Double(p.count / 4).squareRoot())
        guard let d = CGDataProvider(data: Data(p) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: d, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    /// Un JPEG par motif, pour les fichiers partagés.
    static func files(_ used: Set<Dollhouse.Matter>) async -> [Dollhouse.Matter: Data] {
        await prepare(used)
        return pictures.filter { used.contains($0.key) }.compactMapValues { UIImage(cgImage: $0).jpegData(compressionQuality: 0.88) }
    }

    /// Échantillon d'un sol ou d'une peinture, pour choisir.
    static func swatch(_ m: Dollhouse.Matter) -> UIImage? {
        guard let i = pictures[m], let part = i.cropping(to: CGRect(x: 0, y: 0, width: i.width / 2, height: i.height / 2)) else { return nil }
        return UIImage(cgImage: part)
    }

    private static var portraits: [String: UIImage] = [:]
    /// Le meuble de la liste, tel qu'il sera posé. Dessiné une fois, sur fond transparent.
    static func portrait(_ m: FloorPlan.Model) async -> UIImage? {
        if let i = portraits[m.id] { return i }
        let h = await Task.detached(priority: .userInitiated) { Dollhouse(m) }.value
        await prepare(h.matters)
        guard !Task.isCancelled else { return nil }
        if let i = portraits[m.id] { return i }
        let scene = HouseModel.scene(shadows: false), eye = HouseModel.camera(), b = h.bounds
        let back = simd_normalize(F3(-0.62, 0.52, 1)), right = simd_normalize(simd_cross(F3(0, 1, 0), back)), up = simd_cross(back, right), half = tan(HouseModel.field / 2 * .pi / 180)
        guard let p = Framing.eye(on: Framing.corners(b.min, b.max), right: right, up: up, back: back, half: SIMD2(half, half), free: .init(left: 0.92, right: 0.92, top: 0.92, bottom: 0.92)) else { return nil }
        for x in h.pieces { scene.rootNode.addChildNode(HouseModel.node(x)) }
        eye.simdPosition = p; eye.simdOrientation = simd_quatf(simd_float3x3(right, up, back))
        scene.rootNode.addChildNode(eye)
        scene.background.contents = UIColor.clear
        let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        r.scene = scene; r.pointOfView = eye
        SCNTransaction.flush()
        let i = r.snapshot(atTime: 0, with: CGSize(width: 180, height: 180), antialiasingMode: .multisampling4X)
        portraits[m.id] = i
        return i
    }

    /// Lumière du jour : plafond clair, horizon plus doux, sol chaud, et deux fenêtres pour les reflets.
    static let sky: UIImage = {
        let size = CGSize(width: 512, height: 256), f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { c in
            let colours = [UIColor(white: 1, alpha: 1), UIColor(white: 0.95, alpha: 1), UIColor(white: 0.86, alpha: 1), UIColor(red: 0.78, green: 0.76, blue: 0.73, alpha: 1)].map(\.cgColor)
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 0.4, 0.55, 1]) { c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 256), options: []) }
            UIColor.white.setFill()
            for x in [70, 320] { c.fill(CGRect(x: x, y: 62, width: 90, height: 52)) }
        }
    }()
}

/// Suit la caméra sur le fil du rendu : un mur extérieur s'efface quand il cache l'intérieur, une cloison quand elle cache le meuble choisi, une cote garde sa taille à l'écran.
nonisolated final class HouseWatch: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    struct Wall {
        var node: SCNNode, at: F3, out: F3?, screen: Dollhouse.Screen?
        init?(_ n: SCNNode, _ p: Dollhouse.Piece) {
            guard let f = p.positions.first, p.outward != nil || p.screen != nil else { return nil }
            node = n; at = f; out = p.outward.map { F3(Float($0.x), Float($0.y), Float($0.z)) }; screen = p.screen
        }
        /// Un mur extérieur vu de dehors disparaît. Une cloison devant le meuble choisi se devine encore.
        func opacity(from eye: F3, to focus: F3?) -> CGFloat {
            if let out, simd_dot(simd_normalize(eye - at), out) > 0.12 { return 0 }
            if let focus, let screen, screen.hides(focus, from: eye) { return 0.14 }
            return 1
        }
    }
    private let lock = NSLock()
    private var walls: [Wall] = [], labels: [SCNNode] = [], focus: F3?, last: TimeInterval?
    func follow(walls w: [Wall]) { lock.withLock { walls = w } }
    func follow(labels l: [SCNNode]) { lock.withLock { labels = l } }
    /// Milieu du meuble choisi.
    func follow(focus f: F3?) { lock.withLock { focus = f } }
    /// Efface tout de suite les murs qui gênent, pour une seule image.
    func settle(from eye: F3) { lock.withLock { for w in walls { w.node.opacity = w.opacity(from: eye, to: focus) } } }
    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        if let eye = renderer.pointOfView { update(from: eye.presentation.simdWorldPosition, at: time) }
    }
    /// Une image de vidéo plus loin.
    func advance(from c: F3) { update(from: c, at: (lock.withLock { last } ?? 0) + 1 / Double(Film.rate)) }
    private func update(from c: F3, at time: TimeInterval) {
        lock.withLock {
            // Un quart de seconde, que l'écran suive vite ou non.
            let gap = time - (last ?? time), step = CGFloat(1 - exp(-14 * max(1.0 / 120, min(0.5, gap))))
            last = time
            for w in walls {
                let goal = w.opacity(from: c, to: focus), now = w.node.opacity
                guard now != goal else { continue }
                let next = now + (goal - now) * step
                w.node.opacity = abs(goal - next) < 0.03 ? goal : next
            }
            for l in labels { l.simdScale = SIMD3(repeating: max(0.02, simd_distance(c, l.simdWorldPosition) * 0.026)) }
        }
    }
}

/// La maquette à l'écran : ce qu'on montre, ce qu'on touche, ce qu'on mesure.
@Observable
final class HouseModel: NSObject, UIGestureRecognizerDelegate {
    enum Choice: Equatable { case item(UUID), room(UUID), walls([UUID]) }

    let view = SCNView()
    private(set) var isReady = false
    private(set) var plan: FloorPlan?
    private(set) var storey: Int?
    var showsFurniture = true { didSet { layer() } }
    var showsDoors = true { didSet { layer() } }
    var showsCeilings = false { didSet { layer() } }
    var showsWalls = true { didSet { layer() } }
    var showsSizes = false { didSet { if !showsSizes, case .walls = choice { choice = nil }; measure() } }
    var isMeasuring = false { didSet { if isMeasuring { choice = nil } else { ruler = Ruler() } } }
    private(set) var ruler = Ruler() { didSet { trace() } }
    var choice: Choice? { didSet { if choice != oldValue { light(); measure() } } }
    /// En plein écran, le bâtiment laisse la place des boutons.
    @ObservationIgnored var isFramed = false
    /// Mesures gardées avec le bâtiment.
    var kept: [KeptRuler] = [] { didSet { if kept != oldValue { trace() } } }
    var showsKept = true { didSet { trace() } }
    /// Meuble glissé jusqu'à sa nouvelle place.
    @ObservationIgnored var onMove: ((UUID, V2) -> Void)?

    @ObservationIgnored private let watch = HouseWatch()
    @ObservationIgnored private var content = SCNNode()
    @ObservationIgnored private let sizes = SCNNode()
    @ObservationIgnored private let lines = SCNNode()
    @ObservationIgnored private var nodes: [(node: SCNNode, layer: Dollhouse.Layer)] = []
    @ObservationIgnored private var furniture: [UUID: SCNNode] = [:]
    @ObservationIgnored private var middles: [UUID: F3] = [:]
    @ObservationIgnored private var bounds: (min: F3, max: F3) = (.zero, F3(1, 1, 1))
    @ObservationIgnored private var turn = 0
    /// Vue d'avant une feuille, et vue pendant.
    @ObservationIgnored private var rest: (before: simd_float4x4, after: simd_float4x4)?
    @ObservationIgnored private lazy var mover = UIPanGestureRecognizer(target: self, action: #selector(slide))
    /// Dans la fiche, un geste vers le haut ou le bas fait défiler la page ; de côté, il tourne la maquette.
    @ObservationIgnored private lazy var pager = UIPanGestureRecognizer()
    @ObservationIgnored private var drag: (id: UUID, from: F3, centre: V2)?

    override init() {
        super.init()
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : UIColor(white: 0.945, alpha: 1) }
        view.antialiasingMode = .multisampling4X
        view.delegate = watch
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Vue 3D du bâtiment"
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
    }

    /// Montre le plan, ou sa nouvelle version sans bouger la caméra.
    func show(_ p: FloorPlan, storey s: Int?) async {
        turn += 1
        let mine = turn, isFirst = view.scene == nil || s != storey
        let h = await Task.detached(priority: .userInitiated) { Dollhouse(p, storey: s) }.value
        await HouseLook.prepare(h.matters)
        guard mine == turn else { return }
        plan = p; storey = s
        let scene = view.scene ?? Self.scene()
        content.removeFromParentNode()
        content = SCNNode()
        nodes = []; furniture = [:]
        var walls: [HouseWatch.Wall] = []
        for piece in h.pieces {
            let n = Self.node(piece)
            nodes.append((n, piece.layer))
            if piece.layer == .furniture, let id = piece.owner {
                let home = furniture[id] ?? { let g = SCNNode(); g.name = "meuble \(id.uuidString)"; furniture[id] = g; content.addChildNode(g); return g }()
                home.addChildNode(n)
            } else { content.addChildNode(n) }
            if let w = HouseWatch.Wall(n, piece) { walls.append(w) }
        }
        middles = [:]
        for (id, own) in Dictionary(grouping: h.pieces.filter { $0.layer == .furniture && $0.matter != .shade }, by: \.owner) {
            guard let id else { continue }
            var low = F3(repeating: .infinity), high = -low
            for piece in own { for q in piece.positions { low = simd_min(low, q); high = simd_max(high, q) } }
            middles[id] = (low + high) / 2
        }
        bounds = h.bounds
        scene.rootNode.addChildNode(content)
        for n in [sizes, lines] where n.parent == nil { scene.rootNode.addChildNode(n) }
        watch.follow(walls: walls)
        if view.scene == nil {
            view.scene = scene
            view.allowsCameraControl = true
            let c = view.defaultCameraController
            c.interactionMode = .orbitTurntable; c.inertiaEnabled = true; c.maximumVerticalAngle = 89; c.minimumVerticalAngle = 4
            mover.maximumNumberOfTouches = 1; mover.delegate = self
            for g in view.gestureRecognizers ?? [] where g !== mover { if !(g is UITapGestureRecognizer) { g.require(toFail: mover) } }
            view.addGestureRecognizer(mover)
            if !isFramed {
                pager.maximumNumberOfTouches = 1; pager.delegate = self
                for g in view.gestureRecognizers ?? [] where g is UIPanGestureRecognizer { g.require(toFail: pager) }
                view.addGestureRecognizer(pager)
            }
        }
        if isFirst { aim(fromAbove: false, animated: false) }
        // Un meuble effacé ailleurs n'est plus choisi.
        if case .item(let id) = choice, furniture[id] == nil { choice = nil }
        layer(); light(); measure()
        isReady = true
    }

    // MARK: Scène

    /// Angle de vue vertical, en degrés.
    static let field: Float = 38
    static func scene(shadows: Bool = true) -> SCNScene {
        let s = SCNScene()
        s.lightingEnvironment.contents = HouseLook.sky
        s.lightingEnvironment.intensity = 1.0
        let sun = SCNNode(), l = SCNLight()
        l.type = .directional; l.intensity = 620; l.temperature = 5600
        l.castsShadow = shadows; l.shadowMode = .forward; l.shadowMapSize = CGSize(width: 4096, height: 4096); l.shadowSampleCount = 16; l.shadowRadius = 5
        l.shadowColor = UIColor(white: 0, alpha: 0.42); l.automaticallyAdjustsShadowProjection = true; l.maximumShadowDistance = 60
        sun.light = l
        sun.simdPosition = F3(-3.5, 9, 2.5)
        sun.look(at: SCNVector3(0, 0, 0))
        s.rootNode.addChildNode(sun)
        return s
    }
    static func camera() -> SCNNode {
        let n = SCNNode(), c = SCNCamera()
        c.fieldOfView = CGFloat(field); c.zNear = 0.05; c.zFar = 400
        n.camera = c
        return n
    }
    /// Dedans, le jour rebondit sur le sol : sans cela, le plafond serait gris.
    static func brighten(_ s: SCNScene) {
        let n = SCNNode(), l = SCNLight()
        l.type = .directional; l.intensity = 220; l.temperature = 5400; l.categoryBitMask = ceilingMask
        n.light = l
        n.simdOrientation = simd_quatf(angle: .pi / 2, axis: F3(1, 0, 0))
        s.rootNode.addChildNode(n)
    }
    private static let ceilingMask = 2
    /// `isInside` : sous un plafond, le soleil ne dessine pas l'ombre des murs.
    static func node(_ p: Dollhouse.Piece, isInside: Bool = false) -> SCNNode {
        func source(_ d: Data, _ s: SCNGeometrySource.Semantic, _ n: Int, _ stride: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: d, semantic: s, vectorCount: p.positions.count, usesFloatComponents: true, componentsPerVector: n, bytesPerComponent: 4, dataOffset: 0, dataStride: stride)
        }
        let points = p.positions.withUnsafeBytes { (r: UnsafeRawBufferPointer) in Data(r) }, normals = p.normals.withUnsafeBytes { (r: UnsafeRawBufferPointer) in Data(r) }
        let spots = p.uvs.withUnsafeBytes { (r: UnsafeRawBufferPointer) in Data(r) }, corners = p.triangles.withUnsafeBytes { (r: UnsafeRawBufferPointer) in Data(r) }
        let g = SCNGeometry(sources: [source(points, .vertex, 3, MemoryLayout<F3>.stride), source(normals, .normal, 3, MemoryLayout<F3>.stride), source(spots, .texcoord, 2, MemoryLayout<SIMD2<Float>>.stride)],
                            elements: [SCNGeometryElement(data: corners, primitiveType: .triangles, primitiveCount: p.triangles.count / 3, bytesPerIndex: 4)])
        g.materials = [HouseLook.look(p.matter, p.hue)]
        let n = SCNNode(geometry: g)
        n.castsShadow = p.matter != .glass && p.matter != .shade && p.layer != .ceilings && !(isInside && p.layer != .furniture)
        if p.layer == .ceilings { n.categoryBitMask |= ceilingMask }
        if p.matter == .shade { n.name = "ombre" }
        if p.matter == .glass { n.renderingOrder = 1 }
        return n
    }

    // MARK: Vue

    private func layer() {
        for (n, l) in nodes {
            n.isHidden = switch l {
            case .furniture: !showsFurniture
            case .leaves: !showsDoors || !showsWalls
            case .ceilings: !showsCeilings
            case .walls, .frames, .shades: !showsWalls
            case .floors: false
            }
        }
    }
    /// Vue d'ensemble, en perspective ou de dessus.
    func aim(fromAbove: Bool, animated: Bool = true) {
        let m = (bounds.min + bounds.max) / 2, size = bounds.max - bounds.min
        // Sur un écran vertical, le grand côté du bâtiment se range dans la hauteur : tout est plus grand.
        let isTurned = view.bounds.width < view.bounds.height && size.x > size.z * 1.15, quarter = simd_quatf(angle: isTurned ? .pi / 2 : 0, axis: F3(0, 1, 0))
        let back = quarter.act(fromAbove ? F3(0, 1, 0) : simd_normalize(F3(0.34, 1.15, 0.8))), right = fromAbove ? quarter.act(F3(1, 0, 0)) : simd_normalize(simd_cross(F3(0, 1, 0), back))
        rest = nil
        place(right, simd_cross(back, right), back, on: Framing.corners(bounds.min, bounds.max), covered: 190, animated)
        view.defaultCameraController.target = SCNVector3(m.x, bounds.min.y, m.z)
    }
    /// Au plus près, sans que rien ne passe sous les boutons. `covered` : hauteur prise en bas par la fiche.
    private func place(_ right: F3, _ up: F3, _ back: F3, on points: [F3], covered: Double, _ animated: Bool) {
        let w = Double(view.bounds.width), h = Double(view.bounds.height), tall = tan(Self.field / 2 * .pi / 180), half = SIMD2(tall * (h > 1 ? Float(w / h) : 0.8), tall)
        let isStacked = (plan?.storeys.count ?? 0) > 1
        let free = isFramed ? Framing.Free(width: w, height: h, left: 16, right: 72, top: isStacked ? 178 : 126, bottom: covered) : Framing.Free(width: w, height: h, left: 12, right: 12, top: 12, bottom: 12)
        guard let p = Framing.eye(on: points, right: right, up: up, back: back, half: half, free: free) ?? Framing.eye(on: points, right: right, up: up, back: back, half: half) else { return }
        let eye = view.pointOfView ?? Self.camera()
        if eye.parent == nil { view.scene?.rootNode.addChildNode(eye) }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.6 : 0
        eye.simdPosition = p
        eye.simdOrientation = simd_quatf(simd_float3x3(right, up, back))
        SCNTransaction.commit()
        view.pointOfView = eye
    }
    /// Rapproche une pièce au-dessus d'une feuille, sans changer l'angle. `nil` : la vue revient où elle était, sauf si on l'a bougée entre-temps.
    func feature(room id: UUID?, covered: Double = 0) {
        guard let eye = view.pointOfView else { return }
        guard let id, let r = plan?.rooms.first(where: { $0.id == id }) else {
            guard let rest else { return }
            self.rest = nil
            guard simd_almost_equal_elements(eye.simdWorldTransform, rest.after, 1e-3) else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.6
            eye.simdTransform = rest.before
            SCNTransaction.commit()
            return
        }
        let before = eye.simdWorldTransform, axes = [before.columns.0, before.columns.1, before.columns.2].map { simd_normalize(F3($0.x, $0.y, $0.z)) }
        let points = r.outline.flatMap { q in [r.base, r.base + r.height].map { F3(Float(q.x), Float($0), Float(q.y)) } }
        place(axes[0], axes[1], axes[2], on: points, covered: covered, true)
        rest = (before, eye.simdWorldTransform)
    }
    func picture() -> UIImage { view.snapshot() }
    /// Point du sol au milieu de l'image, pour poser un meuble là où l'on regarde.
    func lookedAt() -> V2? {
        guard let plan else { return nil }
        let base = plan.rooms.filter { storey == nil || $0.storey == storey }.map(\.base).min() ?? 0
        return ground(CGPoint(x: view.bounds.midX, y: view.bounds.midY), base).map { V2(Double($0.x), Double($0.z)) }
    }
    private func ground(_ p: CGPoint, _ y: Double) -> F3? {
        let a = view.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0)), b = view.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1)), o = F3(a.x, a.y, a.z), d = F3(b.x, b.y, b.z) - o
        guard abs(d.y) > 1e-6 else { return nil }
        let t = (Float(y) - o.y) / d.y
        return t > 0 ? o + d * t : nil
    }

    // MARK: Toucher

    private func found(_ p: CGPoint) -> (node: SCNNode, at: F3, up: Float)? {
        view.hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true, .backFaceCulling: true]).first { $0.node.opacity > 0.5 && $0.node.geometry != nil && $0.node.name != "trait" && $0.node.name != "ombre" }
            .map { ($0.node, F3($0.worldCoordinates.x, $0.worldCoordinates.y, $0.worldCoordinates.z), abs($0.worldNormal.y)) }
    }
    private func item(_ n: SCNNode) -> UUID? {
        var n: SCNNode? = n
        while let x = n { if let s = x.name, s.hasPrefix("meuble ") { return UUID(uuidString: String(s.dropFirst(7))) }; n = x.parent }
        return nil
    }
    @objc private func tap(_ g: UITapGestureRecognizer) {
        guard let plan else { return }
        let p = g.location(in: view)
        // Une cote se touche mieux que le mur derrière elle.
        if !isMeasuring, let l = view.hitTest(p, options: [.rootNode: sizes, .searchMode: SCNHitTestSearchMode.closest.rawValue]).first?.node.name, l.hasPrefix("cote "), let id = UUID(uuidString: String(l.dropFirst(5))) { return add(wall: id) }
        guard let h = found(p) else { if !isMeasuring { choice = nil }; return }
        let at = V3(Double(h.at.x), Double(h.at.y), Double(h.at.z))
        if isMeasuring { return ruler.add(snapped(p, at)) }
        if let id = item(h.node) { choice = choice == .item(id) ? nil : .item(id); return }
        if h.up > 0.7, let r = plan.room(at: h.at) { choice = choice == .room(r.id) ? nil : .room(r.id); return }
        if let w = plan.wall(near: at, storey: storey) { if showsSizes { add(wall: w.id) } else { choice = choice == .walls([w.id]) ? nil : .walls([w.id]) } } else { choice = nil }
    }
    /// Plusieurs murs touchés s'additionnent.
    private func add(wall id: UUID) {
        guard case .walls(var w) = choice else { choice = .walls([id]); return }
        if let i = w.firstIndex(of: id) { w.remove(at: i) } else { w.append(id) }
        choice = w.isEmpty ? nil : .walls(w)
    }
    /// Le coin le plus proche sous le doigt, sinon l'endroit touché. Le premier point referme la mesure.
    private func snapped(_ p: CGPoint, _ at: V3) -> V3 {
        guard let plan else { return at }
        var best = at, least = 26.0
        for c in ruler.points.prefix(1) + plan.corners(storey: storey) {
            let d = c - at
            guard (d * d).sum() < 0.36 else { continue }
            let q = view.projectPoint(SCNVector3(Float(c.x), Float(c.y), Float(c.z))), r = hypot(Double(q.x) - p.x, Double(q.y) - p.y)
            if r < least { least = r; best = c }
        }
        return best
    }
    func undoPoint() { ruler.undo() }
    func closeRuler() { ruler.close() }
    func clearRuler() { ruler = Ruler() }

    // MARK: Glisser un meuble

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === pager { let v = pager.velocity(in: view); return abs(v.y) > abs(v.x) }
        guard g === mover else { return true }
        guard !isMeasuring, onMove != nil, case .item(let id) = choice, let h = found(g.location(in: view)), item(h.node) == id else { return false }
        return true
    }
    /// La page défile sous le même doigt.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { g === pager && other.view !== view }
    @objc private func slide(_ g: UIPanGestureRecognizer) {
        guard let plan else { return }
        switch g.state {
        case .began:
            guard case .item(let id) = choice, let i = plan.items.first(where: { $0.id == id }), let p = ground(g.location(in: view), i.base) else { return }
            drag = (id, p, i.center)
        case .changed:
            guard let d = drag, let i = plan.items.first(where: { $0.id == d.id }), let p = ground(g.location(in: view), i.base) else { return }
            furniture[d.id]?.simdPosition = F3(p.x - d.from.x, 0, p.z - d.from.z)
        case .ended:
            guard let d = drag, let n = furniture[d.id] else { return }
            drag = nil
            onMove?(d.id, d.centre + V2(Double(n.simdPosition.x), Double(n.simdPosition.z)))
        default:
            if let d = drag { furniture[d.id]?.simdPosition = .zero }
            drag = nil
        }
    }

    // MARK: Traits et cotes

    /// Le meuble choisi se teinte.
    private func light() {
        if case .item(let id) = choice { watch.follow(focus: middles[id]) } else { watch.follow(focus: nil) }
        for (id, n) in furniture {
            let isOn = choice == .item(id)
            for c in n.childNodes {
                guard c.name != "ombre", let g = c.geometry, let m = g.firstMaterial else { continue }
                if isOn {
                    guard let s = m.copy() as? SCNMaterial else { continue }
                    s.emission.contents = UIColor(CW.tint); s.emission.intensity = 0.28
                    g.materials = [s]
                } else if m.emission.intensity == 0.28 { m.emission.intensity = 0; m.emission.contents = UIColor.black }
            }
        }
    }
    private func measure() {
        sizes.childNodes.forEach { $0.removeFromParentNode() }
        var labels: [SCNNode] = []
        defer { watch.follow(labels: labels + lines.childNodes.filter { $0.name == "valeur" }) }
        guard let plan else { return }
        var picked: Set<UUID> = []
        if case .walls(let w) = choice { picked = Set(w) }
        for w in plan.walls where (storey == nil || w.storey == storey) && w.length > 0.25 && (showsSizes || picked.contains(w.id)) {
            // Chaque pièce a ses cotes, juste à l'intérieur de ses murs.
            let inside = (plan.outward(of: w.id) ?? .zero) * -0.035, y = w.base + w.height + 0.015, a = w.start + inside, b = w.end + inside, isOn = picked.contains(w.id)
            sizes.addChildNode(Self.bar(V3(a.x, y, a.y), V3(b.x, y, b.y), isOn ? 0.022 : 0.009, isOn ? UIColor(CW.tint) : UIColor.label))
            let n = Self.label(Units.metres(w.length), isOn: isOn)
            n.simdPosition = F3(Float((a.x + b.x) / 2), Float(y + 0.05), Float((a.y + b.y) / 2))
            n.name = "cote \(w.id.uuidString)"
            sizes.addChildNode(n); labels.append(n)
        }
    }
    private func trace() {
        lines.childNodes.forEach { $0.removeFromParentNode() }
        if showsKept {
            for k in kept where storey == nil || k.storey == nil || k.storey == storey { if k.damage == nil { draw(k.ruler, UIColor.label, isOn: false) } else { mark(k) } }
        }
        draw(ruler, UIColor(CW.tint), isOn: true)
        watch.follow(labels: sizes.childNodes.filter { $0.name?.hasPrefix("cote ") == true } + lines.childNodes.filter { $0.name == "valeur" })
    }
    private func draw(_ ruler: Ruler, _ colour: UIColor, isOn: Bool) {
        for p in ruler.points {
            let s = SCNSphere(radius: isOn ? 0.028 : 0.02), n = SCNNode(geometry: s)
            s.materials = [Self.flat(colour)]
            n.simdPosition = F3(Float(p.x), Float(p.y), Float(p.z)); n.name = "trait"; n.renderingOrder = 90; n.castsShadow = false
            lines.addChildNode(n)
        }
        for l in ruler.legs {
            lines.addChildNode(Self.bar(l.from, l.to, isOn ? 0.012 : 0.008, colour))
            let n = Self.label(Units.metres(l.length), isOn: isOn), m = (l.from + l.to) / 2
            n.simdPosition = F3(Float(m.x), Float(m.y + 0.06), Float(m.z)); n.name = "valeur"
            lines.addChildNode(n)
        }
    }
    /// Un dégât : la zone coloriée, son contour, et une seule pastille avec son nom et sa taille.
    private func mark(_ k: KeptRuler) {
        let r = k.ruler, colour = UIColor(CW.orange), t = r.triangles
        if !t.isEmpty {
            let points = t.map { SCNVector3(Float($0.x), Float($0.y), Float($0.z)) }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points)], elements: [SCNGeometryElement(indices: (0..<Int32(points.count)).map { $0 }, primitiveType: .triangles)])
            let m = Self.flat(colour.withAlphaComponent(0.38)), n = SCNNode(geometry: g)
            m.isDoubleSided = true; g.materials = [m]
            n.name = "trait"; n.renderingOrder = 70; n.castsShadow = false
            lines.addChildNode(n)
        }
        for l in r.legs { lines.addChildNode(Self.bar(l.from, l.to, r.isClosed ? 0.008 : 0.016, colour)) }
        guard !r.points.isEmpty else { return }
        let n = Self.label("\(k.name) · \(k.value)", isOn: false), top = r.points.map(\.y).max() ?? 0, c = r.points.reduce(V3.zero, +) / Double(r.points.count)
        n.simdPosition = F3(Float(c.x), Float(top + 0.1), Float(c.z)); n.name = "valeur"
        lines.addChildNode(n)
    }
    private static func flat(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant; m.diffuse.contents = c; m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
        return m
    }
    private static func bar(_ a: V3, _ b: V3, _ r: Double, _ c: UIColor) -> SCNNode {
        let p = F3(Float(a.x), Float(a.y), Float(a.z)), q = F3(Float(b.x), Float(b.y), Float(b.z)), l = simd_distance(p, q), g = SCNCylinder(radius: r, height: CGFloat(l)), n = SCNNode(geometry: g)
        g.radialSegmentCount = 10; g.materials = [flat(c)]
        n.simdPosition = (p + q) / 2
        if l > 1e-4 { n.simdOrientation = simd_quatf(from: F3(0, 1, 0), to: (q - p) / l) }
        n.name = "trait"; n.renderingOrder = 80; n.castsShadow = false
        return n
    }
    /// Pastille d'une cote, toujours face à l'écran.
    private static func label(_ text: String, isOn: Bool) -> SCNNode {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 40, weight: .semibold), t = text as NSString, z = t.size(withAttributes: [.font: font]), size = CGSize(width: z.width + 40, height: 64)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            (isOn ? UIColor(CW.tint) : UIColor.white).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 32).fill()
            t.draw(at: CGPoint(x: 20, y: (64 - z.height) / 2), withAttributes: [.font: font, .foregroundColor: isOn ? UIColor.white : UIColor.black])
        }
        let g = SCNPlane(width: size.width / size.height, height: 1), m = flat(.white)
        m.diffuse.contents = image; m.isDoubleSided = true
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.constraints = [SCNBillboardConstraint()]
        n.renderingOrder = 100; n.castsShadow = false
        return n
    }
}

extension Dollhouse {
    /// Maquette de tout le plan, en fichiers.
    static func file(_ plan: FloorPlan, as kind: HouseFile, name: String) async throws -> ExportFile {
        let h = await Task.detached(priority: .userInitiated) { Dollhouse(plan, storey: nil) }.value, images = await HouseLook.files(h.matters), safe = String(name.map { $0.isLetter || $0.isNumber || " ._-".contains($0) ? $0 : "-" }), url = ExportFile.folder.appending(path: safe + kind.ending)
        try await Task.detached(priority: .userInitiated) {
            switch kind {
            case .usdz: try Zip.write(h.usdz(images), to: url, align: 64)
            case .obj: try Zip.write(h.obj(images), to: url)
            }
        }.value
        return ExportFile(url: url)
    }
}
nonisolated enum HouseFile: Sendable {
    case usdz, obj
    var ending: String { switch self { case .usdz: ".usdz"; case .obj: "-maquette-obj.zip" } }
}
