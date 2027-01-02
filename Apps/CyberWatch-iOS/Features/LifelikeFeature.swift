import CyberDesign
import MetalKit
import Survey
import SwiftUI
import UniformTypeIdentifiers

/// Dessine une visite réaliste : chaque tache est une ellipse floue, posée de la plus lointaine à la plus proche.
@MainActor
final class BlotPainter {
    /// Ce que l'œil voit : du monde vers l'œil, puis la taille de l'image et la focale en pixels.
    struct Look { var view: simd_float4x4, size: SIMD2<Float>, focal: Float, rest: Float = 0 }
    static let format = MTLPixelFormat.bgra8Unorm
    let device: any MTLDevice
    private let queue: any MTLCommandQueue, state: any MTLRenderPipelineState, blots: any MTLBuffer
    private var order: (any MTLBuffer)?
    private var count = 0

    init?(_ v: Lifelike) {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(),
              let b = v.blots.withUnsafeBytes({ r in r.baseAddress.flatMap { d.makeBuffer(bytes: $0, length: r.count, options: .storageModeShared) } }),
              let l = try? d.makeLibrary(source: Self.source, options: nil) else { return nil }
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = l.makeFunction(name: "blot"); p.fragmentFunction = l.makeFunction(name: "ink")
        guard let c = p.colorAttachments[0] else { return nil }
        c.pixelFormat = Self.format
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
        c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let s = try? d.makeRenderPipelineState(descriptor: p) else { return nil }
        device = d; queue = q; blots = b; state = s
    }
    func set(order o: [UInt32]) {
        order = o.withUnsafeBytes { r in r.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: r.count, options: .storageModeShared) } }
        count = order == nil ? 0 : o.count
    }
    static func look(from eye: F3, yaw: Float, pitch: Float, size: SIMD2<Float>) -> Look {
        // Étape par étape et avec les types écrits : en une seule ligne, le compilateur ne s'en sort pas.
        let side = simd_quatf(angle: yaw, axis: F3(0, 1, 0)), lift = simd_quatf(angle: pitch, axis: F3(1, 0, 0))
        let q: simd_quatf = simd_mul(side, lift)
        let r: F3 = q.act(F3(1, 0, 0)), u: F3 = q.act(F3(0, 1, 0)), b: F3 = q.act(F3(0, 0, 1))
        let x = SIMD4<Float>(r.x, u.x, b.x, 0), y = SIMD4<Float>(r.y, u.y, b.y, 0), z = SIMD4<Float>(r.z, u.z, b.z, 0)
        let away = F3(simd_dot(r, eye), simd_dot(u, eye), simd_dot(b, eye))
        let place = SIMD4<Float>(-away.x, -away.y, -away.z, 1)
        // 75° dans le grand sens de l'écran : tan 37,5°.
        let half: Float = max(size.x, size.y) / 2, slope: Float = 0.767327
        return Look(view: simd_float4x4(columns: (x, y, z, place)), size: size, focal: half / slope)
    }
    /// `done` reçoit la durée du dessin, en secondes.
    func draw(_ look: Look, in pass: MTLRenderPassDescriptor, show drawable: (any MTLDrawable)? = nil, done: (@Sendable (Double) -> Void)? = nil) -> (any MTLCommandBuffer)? {
        guard let order, count > 0, let b = queue.makeCommandBuffer(), let e = b.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var l = look
        e.setRenderPipelineState(state)
        e.setVertexBuffer(blots, offset: 0, index: 0); e.setVertexBuffer(order, offset: 0, index: 1)
        e.setVertexBytes(&l, length: MemoryLayout<Look>.stride, index: 2)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        e.endEncoding()
        if let drawable { b.present(drawable) }
        if let done { b.addCompletedHandler { @Sendable c in done(c.gpuEndTime - c.gpuStartTime) } }
        b.commit()
        return b
    }
    /// Image fixe, pour les essais et les aperçus.
    func image(_ look: Look) -> CGImage? {
        let w = Int(look.size.x), h = Int(look.size.y), t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: w, height: h, mipmapped: false)
        t.usage = .renderTarget; t.storageMode = .shared
        guard let t = device.makeTexture(descriptor: t) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = t; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let b = draw(look, in: pass) else { return nil }
        b.waitUntilCompleted()
        var p = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&p, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGDataProvider(data: Data(p) as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }
    }

    /// Compilé à l'ouverture : l'app se construit sans outil de plus.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Blot { packed_float3 centre; packed_float3 radii; uchar4 colour; uchar4 turn; };
    struct Look { float4x4 view; float2 size; float focal; float rest; };
    struct Ink { float4 place [[position]]; float2 at; float4 colour; };
    vertex Ink blot(uint corner [[vertex_id]], uint i [[instance_id]], const device Blot *blots [[buffer(0)]], const device uint *order [[buffer(1)]], constant Look &look [[buffer(2)]]) {
        Ink o; o.place = float4(0, 0, 2, 1); o.at = float2(0); o.colour = float4(0);
        const device Blot &b = blots[order[i]];
        float3 v = (look.view * float4(float3(b.centre), 1)).xyz;
        float d = -v.z;
        if (d < 0.1) return o;
        float2 middle = look.focal * v.xy / d;
        float3 s = float3(b.radii);
        // Trop loin sur le côté pour toucher l'image.
        float reach = look.focal * max(s.x, max(s.y, s.z)) * 4 / d;
        if (any(abs(middle) > look.size / 2 * 1.2 + reach)) return o;
        float4 q = normalize(float4(b.turn) / 128 - 1);
        float w = q.x, x = q.y, y = q.z, z = q.w;
        float3x3 turn = float3x3(float3(1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)), float3(2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)), float3(2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)));
        float3x3 eye = float3x3(look.view[0].xyz, look.view[1].xyz, look.view[2].xyz), m = eye * turn;
        m[0] *= s.x; m[1] *= s.y; m[2] *= s.z;
        float3 across = float3(look.focal / d, 0, look.focal * v.x / (d * d)) * m, upward = float3(0, look.focal / d, look.focal * v.y / (d * d)) * m;
        float a = dot(across, across) + 0.3, c = dot(upward, upward) + 0.3, k = dot(across, upward);
        float mean = (a + c) / 2, spread = length(float2((a - c) / 2, k)), big = mean + spread, small = max(mean - spread, 0.1);
        float2 axis = abs(k) < 1e-4 ? (a >= c ? float2(1, 0) : float2(0, 1)) : normalize(float2(k, big - a));
        float2 at = float2(corner & 1, corner >> 1) * 4 - 2;
        float2 p = middle + axis * at.x * min(sqrt(2 * big), 1024.0) + float2(axis.y, -axis.x) * at.y * min(sqrt(2 * small), 1024.0);
        o.place = float4(p / look.size * 2, 0, 1);
        o.at = at;
        o.colour = float4(b.colour) / 255;
        return o;
    }
    fragment float4 ink(Ink i [[stage_in]]) {
        float r = dot(i.at, i.at);
        if (r > 4) discard_fragment();
        float a = i.colour.a * exp(-r);
        return float4(i.colour.rgb * a, a);
    }
    """
}

/// Visite réaliste à pied : mêmes gestes que dans le plan, avec l'image calculée à partir des photos.
@Observable
final class LifelikeModel: NSObject, MTKViewDelegate, Walker {
    private(set) var isReady = false
    private(set) var problem: String?
    private(set) var walk: Walk?
    @ObservationIgnored let view = MTKView()
    @ObservationIgnored private var scene: Lifelike?
    @ObservationIgnored private var painter: BlotPainter?
    @ObservationIgnored private var skin: Skin?
    @ObservationIgnored private var ground: Ground?
    /// Départ, arrivée et moment du trajet en cours.
    @ObservationIgnored private var path: (from: F3, turn: Float, begin: CFTimeInterval, length: Double)?
    @ObservationIgnored private var eye = F3.zero
    @ObservationIgnored private var yaw: Float = 0
    @ObservationIgnored private var sorted: F3?
    @ObservationIgnored private var isSorting = false
    @ObservationIgnored private var dragged = CGSize.zero
    @ObservationIgnored private var slow = 0
    @ObservationIgnored private var sharpness: CGFloat = 2

    func open(_ archive: SurveyArchive, _ id: UUID) async {
        guard !isReady else { return }
        problem = nil
        do {
            // La visite a été calculée sur la surface d'origine, avant tout réglage.
            let (v, s, g, first) = try await Task.detached(priority: .userInitiated) {
                let v = try Lifelike(data: Data(contentsOf: archive.lifelike(id), options: .mappedIfSafe)), s = try archive.loadSkin(id), g = Ground(s), w = g.map { Walk(on: $0) }
                return (v, s, g, w.map { ($0, v.order(from: $0.eye)) })
            }.value
            guard let (w, order) = first else { problem = "Pas assez de sol relevé pour marcher ici. Complétez le scan en visant le sol."; return }
            guard let p = BlotPainter(v) else { problem = "L'image ne peut pas être dessinée sur cet appareil."; return }
            p.set(order: order)
            scene = v; skin = s; ground = g; walk = w; painter = p; eye = w.eye; yaw = w.yaw; sorted = w.eye
            view.device = p.device
            view.colorPixelFormat = BlotPainter.format
            view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            view.autoResizeDrawable = false
            view.isPaused = true; view.enableSetNeedsDisplay = true
            view.delegate = self
            isReady = true
            fit(); view.setNeedsDisplay()
        } catch { problem = error.localizedDescription }
    }
    func stop() {}

    // MARK: Dessin

    private func fit() {
        let s = view.bounds.size
        guard s.width > 0, s.height > 0 else { return }
        let wanted = CGSize(width: (s.width * sharpness).rounded(), height: (s.height * sharpness).rounded())
        if view.drawableSize != wanted { view.drawableSize = wanted }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        fit()
        guard let w = walk, let painter else { return }
        if let p = path {
            let t: Double = min(1, (CACurrentMediaTime() - p.begin) / p.length), smooth: Double = t * t * (3 - 2 * t), e = Float(smooth)
            let way: F3 = w.eye - p.from, left: Float = (w.yaw - p.turn).remainder(dividingBy: 2 * Float.pi)
            eye = p.from + way * e
            yaw = p.turn + left * e
            if t >= 1 { path = nil; eye = w.eye; yaw = w.yaw }
        } else { eye = w.eye; yaw = w.yaw }
        sort()
        // L'écran ne se redessine que si quelque chose bouge.
        let isMoving = path != nil
        if view.isPaused == isMoving { view.enableSetNeedsDisplay = !isMoving; view.isPaused = !isMoving }
        guard let pass = view.currentRenderPassDescriptor, let d = view.currentDrawable else { return }
        let size = SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height))
        _ = painter.draw(BlotPainter.look(from: eye, yaw: yaw, pitch: w.pitch, size: size), in: pass, show: d) { @Sendable [weak self] t in Task { @MainActor in self?.timed(t) } }
    }
    /// Un iPhone qui peine dessine un peu moins fin, plutôt que de saccader.
    private func timed(_ seconds: Double) {
        slow = seconds > 0.022 ? slow + 1 : 0
        guard slow >= 8, sharpness > 1 else { return }
        slow = 0; sharpness -= 0.25; view.setNeedsDisplay()
    }
    private func sort() {
        guard !isSorting, let scene, sorted.map({ simd_distance($0, eye) > 0.03 }) ?? true else { return }
        isSorting = true
        let at = eye
        Task {
            let o = await Task.detached(priority: .userInitiated) { scene.order(from: at) }.value
            painter?.set(order: o)
            sorted = at; isSorting = false
            view.setNeedsDisplay()
        }
    }

    // MARK: Gestes

    private func move(over seconds: Double) {
        path = seconds > 0 ? (eye, yaw, CACurrentMediaTime(), seconds) : nil
        view.setNeedsDisplay()
    }
    func drag(_ t: CGSize, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let left: Float = Float((t.width - dragged.width) / size.width) * 1.1, up: Float = Float((t.height - dragged.height) / size.height) * 1.5
        walk?.look(left: left, up: up)
        // On peut regarder autour de soi en marchant.
        path?.turn += left
        dragged = t
        view.setNeedsDisplay()
    }
    func lift() { dragged = .zero }
    func touch(_ p: CGPoint) {
        let s = view.bounds.size
        guard let w = walk, let skin, let g = ground, s.width > 0, s.height > 0 else { return }
        let l = BlotPainter.look(from: eye, yaw: yaw, pitch: w.pitch, size: SIMD2(Float(s.width), Float(s.height)))
        let across = Float(p.x) - Float(s.width) / 2, upward = Float(s.height) / 2 - Float(p.y)
        let seen = SIMD4<Float>(across / l.focal, upward / l.focal, -1, 0)
        let d: SIMD4<Float> = simd_mul(l.view.transpose, seen), far50 = F3(d.x, d.y, d.z) * Float(50)
        guard let h = skin.hit(from: eye, towards: far50), let far = walk?.visit(h, on: g) else { return }
        move(over: min(2.2, 0.35 + Double(far) * 0.5))
    }
    func advance() {
        guard let w = walk, let g = ground else { return }
        let ahead = simd_quatf(angle: w.yaw, axis: F3(0, 1, 0)).act(F3(0, 0, -0.7)), goal: F3 = w.feet + ahead
        guard let far = walk?.go(to: goal, on: g) else { return }
        move(over: 0.2 + Double(far) * 0.5)
    }
    func turn(left: Float) {
        walk?.look(left: left, up: 0)
        move(over: 0.35)
    }
}

/// Onglet « Visite » d'un scan.
struct LifelikeView: View {
    @Environment(AppModel.self) private var app
    let capture: Capture, leave: () -> Void
    @State private var model = LifelikeModel()
    @State private var isChoosing = false
    @State private var isTaking = false
    @State private var isThere = false

    var body: some View {
        ZStack {
            if model.isReady {
                Color.black.ignoresSafeArea()
                Hosted(view: model.view).overlay { WalkPad(model: model) }.ignoresSafeArea(edges: .horizontal)
            } else if let p = model.problem { ContentUnavailableView("Visite impossible", systemImage: "figure.walk", description: Text(p)) }
            else if isThere || isTaking { ProgressView("Ouverture de la visite…") }
            else {
                ContentUnavailableView {
                    Label("Pas encore de visite réaliste", systemImage: "figure.walk")
                } description: {
                    Text("Elle se calcule sur un ordinateur à partir des photos du scan. Choisissez ensuite ici le fichier « .cwvisite ».")
                } actions: { Button("Choisir le fichier", systemImage: "folder") { isChoosing = true }.buttonStyle(.borderedProminent) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(CW.background)
        .safeAreaInset(edge: .bottom) { if model.isReady { WalkPanel(model: model, leave: leave) } }
        .navigationTitle(capture.name).navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
        .toolbar { if model.isReady || model.problem != nil { Button("Changer de fichier", systemImage: "folder") { isChoosing = true } } }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { r in
            switch r { case .success(let u): take(u); case .failure(let e): app.survey.report(e.localizedDescription) }
        }
        .task {
            isThere = app.survey.archive.hasLifelike(capture.id)
            if isThere { await model.open(app.survey.archive, capture.id) }
        }
    }
    private func take(_ url: URL) {
        let archive = app.survey.archive
        isTaking = true
        Task {
            defer { isTaking = false }
            // Un fichier choisi hors de l'app n'est lisible qu'entre ces deux appels.
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            do {
                let id = try await Task.detached(priority: .userInitiated) { try archive.take(lifelike: url) }.value
                guard id == capture.id else { return app.survey.report("Visite rangée avec son scan, « \(app.survey.capture(id)?.name ?? "") ».") }
                isThere = true; model = LifelikeModel()
                await model.open(archive, id)
            } catch { app.survey.report(error.localizedDescription) }
        }
    }
}
