import AVFoundation
import AVKit
import CoreVideo
import CyberDesign
import SceneKit
import Survey
import SwiftUI
import UIKit

/// Une scène 3D et sa caméra, à part de l'écran.
nonisolated struct Studio: @unchecked Sendable {
    let scene: SCNScene, camera: SCNNode
    let low: F3, high: F3
    /// Efface les murs qui cachent l'intérieur.
    var watch: HouseWatch?
    /// Éclairage simple, pour une surface sans lumière à elle.
    var isLit = false

    func look(_ s: Film.Shot) {
        camera.simdPosition = s.eye
        camera.simdLook(at: s.target, up: F3(0, 1, 0), localFront: F3(0, 0, -1))
        watch?.update(from: s.eye)
    }
    func renderer() -> SCNRenderer {
        let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        r.scene = scene; r.pointOfView = camera; r.autoenablesDefaultLighting = isLit
        return r
    }
}

/// Écrit une vidéo image par image, sans marque ni logo ajouté.
nonisolated enum FilmWriter {
    struct Broken: LocalizedError { var errorDescription: String? { "La vidéo n'a pas pu être créée. Libérez de la place sur l'iPhone, puis réessayez." } }

    static func write(_ film: Film, _ studio: Studio, width: Int, height: Int, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 14_000_000, AVVideoExpectedSourceFrameRateKey: Film.rate],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw Broken() }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Broken() }
        writer.startSession(atSourceTime: .zero)
        let r = studio.renderer(), size = CGSize(width: width, height: height)
        if let first = film.shots.first { studio.watch?.settle(from: first.eye) }
        do {
            for (i, s) in film.shots.enumerated() {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? Broken() }
                    try await Task.sleep(for: .milliseconds(4))
                }
                try autoreleasepool {
                    SCNTransaction.begin(); SCNTransaction.animationDuration = 0
                    studio.look(s)
                    SCNTransaction.commit(); SCNTransaction.flush()
                    let shot = r.snapshot(atTime: Double(i) / Double(Film.rate), with: size, antialiasingMode: .multisampling4X)
                    guard let image = shot.cgImage, let pool = adaptor.pixelBufferPool, let b = buffer(image, pool, width, height) else { throw Broken() }
                    guard adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(Film.rate))) else { throw writer.error ?? Broken() }
                }
                if i % 10 == 0 { progress(Double(i) / Double(film.shots.count)) }
            }
        } catch {
            input.markAsFinished(); writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Broken() }
    }
    private static func buffer(_ i: CGImage, _ pool: CVPixelBufferPool, _ w: Int, _ h: Int) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let b = out else { return nil }
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return b
    }
}

enum FilmMove: String, CaseIterable {
    case turn, rooms, path
    var title: String { switch self { case .turn: "Tour complet"; case .rooms: "Pièce par pièce"; case .path: "Comme au scan" } }
    var detail: String {
        switch self {
        case .turn: "La caméra tourne autour. La vidéo peut tourner en boucle."
        case .rooms: "À hauteur d'œil, une pièce après l'autre."
        case .path: "Le même chemin que pendant le scan, sans les tremblements."
        }
    }
}
enum FilmShape: String, CaseIterable {
    case tall, wide, square
    var title: String { switch self { case .tall: "Vertical"; case .wide: "Large"; case .square: "Carré" } }
    var size: (width: Int, height: Int) { switch self { case .tall: (1080, 1920); case .wide: (1920, 1080); case .square: (1080, 1080) } }
    var ratio: Float { Float(size.width) / Float(size.height) }
}

/// Créer une vidéo d'un scan ou d'une maquette, la regarder, puis la partager.
struct FilmSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String, moves: [FilmMove]
    /// Prépare la scène et le mouvement, pour une largeur sur hauteur donnée.
    let prepare: @MainActor (FilmMove, Float) async -> (Studio, Film)?
    @State private var move = FilmMove.turn
    @AppStorage("filmShape") private var shape = FilmShape.tall.rawValue
    @AppStorage(Backdrop.key) private var backdrop = Backdrop.system.rawValue
    @State private var progress: Double?
    @State private var work: Task<Void, Never>?
    @State private var made: URL?
    @State private var player: AVPlayer?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Group { if let made, let player { finished(made, player) } else { choices } }
                .navigationTitle("Vidéo").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { work?.cancel(); dismiss() } } }
        }
        .interactiveDismissDisabled(progress != nil)
        .onAppear { if !moves.contains(move), let m = moves.first { move = m } }
        .onDisappear { work?.cancel(); player?.pause() }
    }
    private var choices: some View {
        Form {
            Section {
                Picker("Mouvement", selection: $move) { ForEach(moves, id: \.self) { Text($0.title).tag($0) } }
                Picker("Format", selection: $shape) { ForEach(FilmShape.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                if move == .turn { Picker("Fond", selection: $backdrop) { ForEach(Backdrop.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } } }
            } footer: { Text(move.detail) }.disabled(progress != nil)
            Section {
                if let progress {
                    VStack(alignment: .leading, spacing: 10) {
                        ProgressView(value: progress) { Text("Création de la vidéo") } currentValueLabel: { Text("\(Int(progress * 100)) %").monospacedDigit() }
                        Button("Arrêter", role: .destructive) { work?.cancel() }
                    }
                } else { Button { start() } label: { Label("Créer la vidéo", systemImage: "video").frame(maxWidth: .infinity) } }
                if let problem { Text(problem).font(.callout).foregroundStyle(CW.orange) }
            } footer: { Text("Sans marque et sans son. Laissez l'app ouverte pendant la création.") }
        }
    }
    private func finished(_ url: URL, _ player: AVPlayer) -> some View {
        VStack(spacing: 16) {
            VideoPlayer(player: player).clipShape(.rect(cornerRadius: 14))
            ShareLink(item: url) { Label("Partager la vidéo", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large)
            Button("En faire une autre") { player.pause(); self.player = nil; made = nil }
        }.padding()
    }
    private func start() {
        let m = move, s = FilmShape(rawValue: shape) ?? .tall, paint = (Backdrop(rawValue: backdrop) ?? .system).paint
        let safe = String(name.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "-" }), url = ExportFile.folder.appending(path: "\(safe)-video-\(m.rawValue)-\(s.rawValue).mp4")
        progress = 0; problem = nil
        UIApplication.shared.isIdleTimerDisabled = true
        work = Task {
            defer { progress = nil; work = nil; UIApplication.shared.isIdleTimerDisabled = false }
            guard let (studio, film) = await prepare(m, s.ratio), !film.shots.isEmpty else { problem = "Il n'y a pas de quoi faire ce mouvement."; return }
            studio.scene.background.contents = paint
            do {
                try await FilmWriter.write(film, studio, width: s.size.width, height: s.size.height, to: url) { p in Task { @MainActor in if progress != nil { progress = p } } }
                made = url
                let p = AVPlayer(url: url)
                player = p; p.play()
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

extension Dollhouse {
    /// La maquette, prête à filmer. De dedans : avec le plafond et tous les murs.
    @MainActor static func studio(_ plan: FloorPlan, storey: Int?, isInside: Bool) async -> Studio {
        async let house = Task.detached(priority: .userInitiated) { Dollhouse(plan, storey: storey) }.value
        await HouseLook.prepare()
        let h = await house, scene = HouseModel.scene(), camera = HouseModel.camera(), watch = HouseWatch()
        var walls: [HouseWatch.Wall] = []
        for p in h.pieces where isInside || p.layer != .ceilings {
            let n = HouseModel.node(p)
            scene.rootNode.addChildNode(n)
            if !isInside, let out = p.outward, let f = p.positions.first { walls.append(.init(node: n, at: f, out: F3(Float(out.x), Float(out.y), Float(out.z)))) }
        }
        watch.follow(walls: walls)
        camera.camera?.fieldOfView = CGFloat(Film.field)
        scene.rootNode.addChildNode(camera)
        return Studio(scene: scene, camera: camera, low: h.bounds.min, high: h.bounds.max, watch: watch)
    }
    /// Image de la maquette pour un document, sans passer par l'écran.
    @MainActor static func picture(_ plan: FloorPlan, size: CGSize) async -> UIImage? {
        guard !plan.rooms.isEmpty else { return nil }
        let s = await studio(plan, storey: nil, isInside: false), m = (s.low + s.high) / 2, wide = s.high - s.low
        let half = tan(Film.field / 2 * .pi / 180), ratio = Float(size.width / size.height), far = max(wide.z / 2, wide.x / 2 / ratio) / half * 1.12 + wide.y
        let eye = m + simd_normalize(F3(0.34, 1.15, 0.8)) * far
        s.look(Film.Shot(eye: eye, target: m))
        s.watch?.settle(from: eye)
        s.scene.background.contents = UIColor.white
        SCNTransaction.flush()
        return s.renderer().snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }
    @MainActor static func film(_ plan: FloorPlan, storey: Int?, _ m: FilmMove, ratio: Float) async -> (Studio, Film)? {
        let s = await studio(plan, storey: storey, isInside: m == .rooms)
        return (s, m == .rooms ? Film.rooms(plan, storey: storey) : Film.around(s.low, s.high, ratio: ratio))
    }
}
