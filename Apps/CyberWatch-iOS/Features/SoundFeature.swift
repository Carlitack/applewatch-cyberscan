import AVFoundation
import CyberDesign
import SensorKit
import Survey
import SwiftUI

/// Micro analysé hors du fil principal. Seuls des niveaux en sortent : aucun son n'est conservé.
nonisolated private final class Ear: @unchecked Sendable {
    struct Level: Sendable { let bands: [Double], total: Double }
    enum State: Sendable { case opening, failed(String), live }
    private let queue = DispatchQueue(label: "cyberwatch.micro", qos: .userInitiated), lock = NSLock()
    private var engine: AVAudioEngine?
    private var state = State.opening, levels: [Level] = [], samples: [Float] = [], isWanted = false
    private static let size = 4096

    /// L'état, et les niveaux arrivés depuis la dernière lecture.
    func take() -> (State, [Level]) { lock.withLock { defer { levels = [] }; return (state, levels) } }
    private func set(_ s: State) { lock.withLock { state = s } }
    func open() {
        lock.withLock { isWanted = true; state = .opening; levels = []; samples = [] }
        queue.async { [self] in
            guard engine == nil, lock.withLock({ isWanted }) else { return }
            do {
                let s = AVAudioSession.sharedInstance()
                // « measurement » : l'iPhone ne monte ni ne baisse le son tout seul.
                try s.setCategory(.record, mode: .measurement); try s.setActive(true)
                let e = AVAudioEngine(), f = e.inputNode.outputFormat(forBus: 0), rate = f.sampleRate
                guard rate > 0, f.channelCount > 0 else { set(.failed("aucun micro")); return }
                e.inputNode.installTap(onBus: 0, bufferSize: AVAudioFrameCount(Self.size), format: f) { @Sendable [weak self] b, _ in self?.hear(b, rate) }
                e.prepare(); try e.start()
                engine = e; set(.live)
            } catch { set(.failed(error.localizedDescription)) }
        }
    }
    private func hear(_ b: AVAudioPCMBuffer, _ rate: Double) {
        guard let c = b.floatChannelData?[0] else { return }
        let new = UnsafeBufferPointer(start: c, count: Int(b.frameLength))
        var ready: [[Float]] = []
        lock.withLock {
            samples.append(contentsOf: new)
            while samples.count >= Self.size { ready.append(Array(samples.prefix(Self.size))); samples.removeFirst(Self.size) }
        }
        for r in ready { let l = Spectrum.levels(Spectrum.power(r), rate: rate); lock.withLock { levels.append(Level(bands: l.bands, total: l.total)); if levels.count > 50 { levels.removeFirst() } } }
    }
    func close() {
        lock.withLock { isWanted = false }
        queue.async { [self] in
            guard let e = engine, !lock.withLock({ isWanted }) else { return }
            e.inputNode.removeTap(onBus: 0); e.stop(); engine = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

@Observable
final class SoundModel {
    private(set) var level: Double?
    private(set) var bands: [Double] = []
    private(set) var stats = SoundStats()
    private(set) var history: [[Double]] = []
    private(set) var problem: String?
    private(set) var needsAsking = AVAudioApplication.shared.recordPermission == .undetermined
    var calibration = UserDefaults.standard.object(forKey: "sound.calibration") as? Double ?? 100 {
        didSet { UserDefaults.standard.set(calibration, forKey: "sound.calibration"); reset() }
    }
    @ObservationIgnored private let ear = Ear()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var began = Date()
    /// Dix minutes de courbe.
    private static let most = 6000

    func start() {
        guard task == nil, !needsAsking else { return }
        guard AVAudioApplication.shared.recordPermission == .granted else { problem = "Micro refusé. Autorisez-le dans Réglages › CYBER WATCH."; return }
        problem = nil; reset(); ear.open()
        task = Task { [weak self] in
            while !Task.isCancelled { self?.read(); try? await Task.sleep(for: .milliseconds(100)) }
        }
    }
    func ask() async { _ = await AVAudioApplication.requestRecordPermission(); needsAsking = false; start() }
    func stop() { task?.cancel(); task = nil; ear.close(); level = nil }
    func reset() { stats = SoundStats(); history = []; began = Date() }
    private func read() {
        let (state, new) = ear.take()
        if case .failed(let t) = state { problem = "Micro : \(t)"; level = nil; return }
        for l in new {
            let v = SoundMeter.estimatedSPL(dBFS: l.total, calibration: calibration)
            stats.add(v); history.append([-began.timeIntervalSinceNow, v]); if history.count > Self.most { history.removeFirst(history.count - Self.most) }
            // Lissé comme la position « lente » d'un sonomètre, pour rester lisible.
            level = level.map { $0 + (v - $0) * 0.35 } ?? v
            let b = l.bands.map { max(0, $0 + calibration) }
            bands = bands.count == b.count ? zip(bands, b).map { $0 + ($1 - $0) * 0.35 } : b
        }
    }
}

struct SoundView: View {
    @State private var model = SoundModel()
    var body: some View {
        InstrumentPage(title: "Sonomètre") {
            if model.needsAsking {
                ContentUnavailableView { Label("Écouter le niveau sonore", systemImage: "waveform") } description: { Text("Seul le niveau est mesuré. Aucun son n'est enregistré.") } actions: { Button("Autoriser le micro") { Task { await model.ask() } }.buttonStyle(.borderedProminent) }
            } else if let p = model.problem { ContentUnavailableView(p, systemImage: "mic.slash") }
            else {
                let v = model.level ?? 0, scale = SoundMeter.scale(spl: v)
                Reading(value: model.level == nil ? "…" : "\(Units.number(v, 0)) dB(A)", detail: model.level == nil ? "Ouverture du micro" : scale.rawValue, color: scale == .harmful ? CW.red : scale == .loud ? CW.orange : CW.ink)
                VStack(alignment: .leading) { Text("Des graves aux aigus").font(.headline); bars }.card()
                VStack(alignment: .leading) { Text("Depuis le début").font(.headline); Trace(values: model.history.map { $0[1] }, low: 20, floor: 60, mark: 85, label: "Niveau sonore") }.card()
                VStack(spacing: 10) {
                    LabeledContent("Moyenne", value: model.stats.average.map { "\(Units.number($0, 1)) dB(A)" } ?? "…")
                    LabeledContent("Maximum", value: "\(Units.number(model.stats.peak, 1)) dB(A)")
                    Stepper("Réglage : \(model.calibration >= 100 ? "+" : "")\(Units.number(model.calibration - 100, 0)) dB", value: $model.calibration, in: 70...130)
                    Button("Recommencer", systemImage: "arrow.counterclockwise") { model.reset() }
                }.card()
                KeepBar(isReady: model.stats.count > 0) {
                    InstrumentRecord(tool: "Sonomètre", value: "\(Units.number(model.stats.average ?? 0, 1)) dB(A) en moyenne", details: ["Maximum \(Units.number(model.stats.peak, 1)) dB(A)", "Durée \(Units.number(model.history.last?[0] ?? 0, 0)) s", "Valeur indicative, appareil non homologué"], columns: ["Temps (s)", "Niveau (dB(A))"], rows: model.history)
                }
            }
            Note("Valeur indicative : ne remplace pas un sonomètre homologué. Si vous en avez un, réglez l'app pour qu'elle affiche la même chose.")
        }
        .onAppear { model.start() }.onDisappear { model.stop() }
    }
    private var bars: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(Spectrum.octaves.enumerated()), id: \.offset) { i, f in
                let v = i < model.bands.count ? model.bands[i] : 0
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4).fill(CW.tint).frame(height: max(3, min(130, v * 1.3)))
                    Text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))").font(.caption2).foregroundStyle(CW.secondary)
                }.frame(maxWidth: .infinity)
            }
        }.frame(height: 155, alignment: .bottom).accessibilityElement().accessibilityLabel("Niveau de chaque fréquence")
    }
}
