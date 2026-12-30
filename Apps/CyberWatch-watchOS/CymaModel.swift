import AVFoundation
import CoreGraphics
import Cymatics
import SwiftUI

/// Réglages de l'écran Cymatique, et figure calculée hors du fil principal.
@MainActor @Observable
final class CymaModel {
    enum Bench: String, CaseIterable, Identifiable {
        case rose, water, plate, drum
        var id: String { rawValue }
        var title: String { switch self { case .rose: "Cathédrales"; case .water: "Eau"; case .plate: "Plaque"; case .drum: "Membrane" } }
        var symbol: String { switch self { case .rose: "circle.hexagongrid.fill"; case .water: "drop.fill"; case .plate: "square.grid.3x3.fill"; case .drum: "circle.circle.fill" } }
        /// Fréquences réglables à la couronne, en hertz.
        var range: ClosedRange<Double> { switch self { case .rose: 19...4000; case .water: 20...200; case .plate: 90...3200; case .drum: 90...900 } }
    }
    enum Mode: String, CaseIterable, Identifiable {
        case chord, single, instant
        var id: String { rawValue }
        var title: String { switch self { case .chord: "Accord jouable"; case .single: "Une seule fréquence"; case .instant: "Image instantanée" } }
    }

    private(set) var bench = Bench.rose
    private(set) var mode = Mode.chord
    private(set) var rose: Rose?
    private(set) var roses: [Rose] = []
    private(set) var image: CGImage?
    private(set) var figure: Figure?
    private(set) var problem: String?
    private(set) var isPlaying = false
    /// Position de la couronne : un nombre de notes, ou 0...`dial` pour une fréquence.
    var crown = 12.0 { didSet { if crown != oldValue { changed() } } }
    static let dial = 400.0

    @ObservationIgnored private var engine: CymaticsEngine?
    @ObservationIgnored private var frequencies: [Bench: Double] = [.water: 62, .plate: 867.1, .drum: 343.3]
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private var wanted: Subject?
    @ObservationIgnored private var slow = false
    /// Change à chaque nouveau choix : un calcul lancé pour l'ancien n'est plus affiché.
    @ObservationIgnored private var choice = 0
    @ObservationIgnored private let output = ToneOutput()

    func start() async {
        guard engine == nil, problem == nil else { return }
        do {
            guard let url = Bundle.main.url(forResource: "roses", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
            let e = try await Task.detached { try CymaticsEngine(roses: Data(contentsOf: url)) }.value
            guard engine == nil else { return }
            engine = e; roses = e.roses
            let last = UserDefaults.standard.string(forKey: "cyma.rose")
            choose(roses.first { $0.id == last } ?? roses[0])
        } catch { problem = "Données illisibles : \(error.localizedDescription)" }
    }
    func stop() { output.stop(); isPlaying = false }

    // MARK: Choix

    func choose(_ r: Rose) {
        rose = r; bench = .rose
        UserDefaults.standard.set(r.id, forKey: "cyma.rose")
        reset()
    }
    func choose(_ m: Mode) { mode = m; bench = .rose; reset() }
    func choose(_ b: Bench) { bench = b; reset() }

    /// Vrai si la couronne compte des notes, faux si elle règle une fréquence.
    var countsNotes: Bool { bench == .rose && mode != .single }
    var crownRange: ClosedRange<Double> {
        guard countsNotes, let rose else { return 0...Self.dial }
        return 1...Double(mode == .chord ? rose.scores.count : rose.instant.count)
    }
    var frequency: Double { let r = bench.range; return r.lowerBound * pow(r.upperBound / r.lowerBound, crown / Self.dial) }
    private func position(_ f: Double) -> Double { let r = bench.range; return Self.dial * log(f / r.lowerBound) / log(r.upperBound / r.lowerBound) }

    private func reset() {
        // Jamais l'ancienne figure sous le nouveau titre.
        choice += 1; image = nil; figure = nil
        let p: Double
        switch (bench, mode) {
        case (.rose, .chord): p = 12
        case (.rose, .instant): p = crownRange.upperBound
        case (.rose, .single): p = position(rose?.best.frequency ?? 440)
        default: p = position(frequencies[bench] ?? 440)
        }
        if p == crown { changed() } else { crown = p }
    }
    private func changed() {
        if bench != .rose { frequencies[bench] = frequency }
        if isPlaying { output.play(notes) }
        guard let subject else { return }
        wanted = subject
        if !isWorking { isWorking = true; Task { await work() } }
    }
    private var subject: Subject? {
        switch bench {
        case .water: .water(frequency)
        case .plate: .plate(frequency)
        case .drum: .drum(frequency)
        case .rose: rose.map {
            switch mode {
            case .chord: .chord(rose: $0.id, notes: Int(crown.rounded()))
            case .single: .single(rose: $0.id, frequency: frequency)
            case .instant: .instant(rose: $0.id, count: Int(crown.rounded()))
            }
        }
        }
    }

    // MARK: Calcul

    /// Une figure à la fois, toujours la dernière demandée. Si le calcul dépasse 60 ms, une ébauche suit la couronne et la version fine vient au repos.
    private func work() async {
        defer { isWorking = false }
        let clock = ContinuousClock()
        while let s = wanted, let engine {
            wanted = nil
            let current = choice
            if slow { await show(s, engine, 160, current); if wanted != nil { continue } }
            let from = clock.now
            await show(s, engine, 380, current)
            slow = clock.now - from > .milliseconds(60)
        }
    }
    private func show(_ s: Subject, _ engine: CymaticsEngine, _ size: Int, _ asked: Int) async {
        guard let f = await engine.figure(s, size: size), asked == choice else { return }
        guard let provider = CGDataProvider(data: Data(f.pixels) as CFData),
              let cg = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        figure = f; image = cg
    }

    // MARK: Son

    func toggleSound() {
        if isPlaying { stop(); return }
        isPlaying = true
        output.play(notes) { [weak self] message in Task { @MainActor in self?.isPlaying = false; self?.problem = message } }
    }
    func dismissProblem() { problem = nil }
    /// Une fréquence pour un banc ; l'accord pour une rose (l'image instantanée joue le même, faute de notes audibles au-delà).
    private var notes: [(frequency: Double, amplitude: Double)] {
        guard bench == .rose, mode != .single, let rose else { return [(frequency, 1)] }
        return rose.chord(mode == .chord ? Int(crown.rounded()) : rose.scores.count).map { ($0.frequency, $0.share.squareRoot()) }
    }
}

/// Sortie audio. Moteur et session ne sont touchés que sur `queue` : leur démarrage peut attendre le service audio.
nonisolated private final class ToneOutput: @unchecked Sendable {
    nonisolated private final class Shared: @unchecked Sendable { let lock = NSLock(); var bank = ToneBank(rate: 44100) }
    private let queue = DispatchQueue(label: "cyberwatch.son", qos: .userInitiated)
    private let shared = Shared()
    private var engine: AVAudioEngine?
    private var wanted = false

    func play(_ notes: [(frequency: Double, amplitude: Double)], failed: (@Sendable (String) -> Void)? = nil) {
        shared.lock.withLock { shared.bank.play(notes) }
        queue.async { [self] in
            wanted = true
            guard engine?.isRunning != true else { return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback)
                try session.setActive(true)
                engine = try Self.open(shared)
            } catch { engine = nil; wanted = false; failed?("Le son n'a pas démarré : \(error.localizedDescription)") }
        }
    }
    func stop() {
        shared.lock.withLock { shared.bank.play([]) }
        queue.async { [self] in
            wanted = false
            // Laisse finir le fondu, sauf si le son repart entre-temps.
            queue.asyncAfter(deadline: .now() + 0.25) { [self] in
                guard !wanted, let e = engine else { return }
                e.stop(); engine = nil
                try? AVAudioSession.sharedInstance().setActive(false)
            }
        }
    }
    private static func open(_ shared: Shared) throws -> AVAudioEngine {
        let e = AVAudioEngine(), format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let source = AVAudioSourceNode(format: format) { _, _, frames, list in
            for b in UnsafeMutableAudioBufferListPointer(list) {
                guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                shared.lock.withLock { shared.bank.render(UnsafeMutableBufferPointer(start: d, count: Int(frames))) }
            }
            return noErr
        }
        e.attach(source)
        e.connect(source, to: e.mainMixerNode, format: format)
        try e.start()
        return e
    }
}
