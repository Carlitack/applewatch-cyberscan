import CoreLocation
import CoreMotion
import Foundation
import SensorKit
import SwiftUI
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(WatchKit)
import WatchKit
#endif

/// File de fond dédiée à la livraison des capteurs ; les mutations repassent au MainActor.
private let sensorQueue: OperationQueue = { let q = OperationQueue(); q.name = "sensors"; q.maxConcurrentOperationCount = 1; return q }()

@MainActor private func haptic(_ type: WKHapticType) {
    #if canImport(WatchKit)
    WKInterfaceDevice.current().play(type)
    #endif
}

// MARK: Niveau à bulle / inclinomètre

@MainActor @Observable
final class LevelTool {
    var pitch = 0.0
    var roll = 0.0
    var tilt = 0.0
    var bubble: CGPoint = .zero
    var level = false
    var status = "Démarrage…"
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored private var wasLevel = false

    func start() {
        guard m.isDeviceMotionAvailable else { status = "Capteur de mouvement indisponible"; return }
        status = "Actif"
        m.deviceMotionUpdateInterval = 1.0 / 20
        m.startDeviceMotionUpdates(to: sensorQueue) { [weak self] motion, _ in
            guard let g = motion?.gravity else { return }
            let gx = g.x, gy = g.y, gz = g.z
            Task { @MainActor in self?.ingest(gx: gx, gy: gy, gz: gz) }
        }
    }
    private func ingest(gx: Double, gy: Double, gz: Double) {
        let a = LevelMath.angles(gx: gx, gy: gy, gz: gz)
        pitch = a.pitch; roll = a.roll; tilt = a.tilt
        let b = LevelMath.bubble(gx: gx, gy: gy, radius: 1)
        bubble = CGPoint(x: b.x, y: b.y)
        let now = LevelMath.isLevel(pitch: a.pitch, roll: a.roll)
        if now, !wasLevel { haptic(.success) }
        wasLevel = now; level = now
    }
    func stop() { m.stopDeviceMotionUpdates() }
}

// MARK: Magnétomètre / détecteur de métal

@MainActor @Observable
final class MagnetTool {
    var field = 0.0
    var baseline = 48.0
    var level = MagnetMath.Level.calm
    var intensity = 0.0
    var maxField = 0.0
    var status = "Démarrage…"
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored private var ema = EMA(factor: 0.03)
    @ObservationIgnored private var lastPulse = Date.distantPast

    func start() {
        if m.isMagnetometerAvailable {
            status = "Actif"
            m.magnetometerUpdateInterval = 1.0 / 15
            m.startMagnetometerUpdates(to: sensorQueue) { [weak self] data, _ in
                guard let f = data?.magneticField else { return }
                let mag = MagnetMath.magnitude(x: f.x, y: f.y, z: f.z)
                Task { @MainActor in self?.ingest(mag) }
            }
        } else if m.isDeviceMotionAvailable {
            // Repli : champ calibré via le device motion (référence magnétique, sans localisation).
            status = "Actif (calibré)"
            m.deviceMotionUpdateInterval = 1.0 / 15
            m.startDeviceMotionUpdates(using: .xMagneticNorthZVertical, to: sensorQueue) { [weak self] motion, _ in
                guard let f = motion?.magneticField, f.accuracy != .uncalibrated else { return }
                let mag = MagnetMath.magnitude(x: f.field.x, y: f.field.y, z: f.field.z)
                Task { @MainActor in self?.ingest(mag) }
            }
        } else {
            status = "Magnétomètre indisponible"
        }
    }
    private func ingest(_ mag: Double) {
        field = mag
        maxField = max(maxField, mag)
        if level == .calm { baseline = ema.update(mag) }
        level = MagnetMath.level(magnitude: mag, baseline: baseline)
        intensity = MagnetMath.intensity(magnitude: mag, baseline: baseline)
        guard intensity > 0.05 else { return }
        let interval = 0.6 - 0.5 * intensity
        if Date().timeIntervalSince(lastPulse) >= interval {
            haptic(intensity > 0.6 ? .notification : .click)
            lastPulse = Date()
        }
    }
    func resetBaseline() { baseline = field; maxField = field; ema = EMA(factor: 0.03); level = .calm }
    func stop() { m.stopMagnetometerUpdates(); m.stopDeviceMotionUpdates() }
}

// MARK: Baromètre / altimètre

@MainActor @Observable
final class BaroTool {
    var pressure = 0.0
    var relativeAltitude = 0.0
    var trendText = "Mesure en cours…"
    var status = "Démarrage…"
    @ObservationIgnored private let altimeter = CMAltimeter()
    @ObservationIgnored private var samples: [Barometer.Sample] = []

    func start() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { status = "Baromètre indisponible"; return }
        status = "Actif"
        altimeter.startRelativeAltitudeUpdates(to: sensorQueue) { [weak self] data, _ in
            guard let d = data else { return }
            let p = d.pressure.doubleValue * 10, alt = d.relativeAltitude.doubleValue
            Task { @MainActor in self?.ingest(pressure: p, altitude: alt) }
        }
    }
    private func ingest(pressure p: Double, altitude alt: Double) {
        pressure = p; relativeAltitude = alt
        samples.append(.init(date: Date(), hPa: p))
        if samples.count > 240 { samples.removeFirst(samples.count - 240) }
        if let t = Barometer.trend(samples) { trendText = t.rawValue }
    }
    func stop() { altimeter.stopRelativeAltitudeUpdates() }
}

// MARK: Sonomètre

@MainActor @Observable
final class SoundTool {
    var spl = 0.0
    var scaleText = "—"
    var status = "Démarrage…"
    #if canImport(AVFoundation)
    @ObservationIgnored private let engine = AVAudioEngine()
    #endif

    func start() {
        #if canImport(AVFoundation) && os(watchOS)
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            Task { @MainActor in if granted { self?.begin() } else { self?.status = "Micro refusé" } }
        }
        #else
        status = "Micro indisponible"
        #endif
    }
    #if canImport(AVFoundation) && os(watchOS)
    private func begin() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.inputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { status = "Entrée audio indisponible"; return }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let ch = buffer.floatChannelData?[0] else { return }
                let n = Int(buffer.frameLength); guard n > 0 else { return }
                var sum = 0.0
                for i in 0..<n { let v = Double(ch[i]); sum += v * v }
                let rms = (sum / Double(n)).squareRoot()
                let spl = SoundMeter.estimatedSPL(dBFS: SoundMeter.dBFS(amplitude: rms))
                Task { @MainActor in self?.spl = spl; self?.scaleText = SoundMeter.scale(spl: spl).rawValue }
            }
            try engine.start()
            status = "Actif"
        } catch { status = "Micro indisponible" }
    }
    #endif
    func stop() {
        #if canImport(AVFoundation) && os(watchOS)
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        try? AVAudioSession.sharedInstance().setActive(false)
        #endif
    }
}

// MARK: Podomètre

@MainActor @Observable
final class StepTool {
    var steps = 0
    var distance = 0.0
    var cadence = 0.0
    var status = "Démarrage…"
    @ObservationIgnored private let pedometer = CMPedometer()

    func start() {
        guard CMPedometer.isStepCountingAvailable() else { status = "Podomètre indisponible"; return }
        status = "Actif"
        pedometer.startUpdates(from: Calendar.current.startOfDay(for: Date())) { [weak self] data, _ in
            guard let d = data else { return }
            let s = d.numberOfSteps.intValue, dist = d.distance?.doubleValue ?? 0, cad = d.currentCadence?.doubleValue ?? 0
            Task { @MainActor in self?.steps = s; self?.distance = dist; self?.cadence = cad }
        }
    }
    func stop() { pedometer.stopUpdates() }
}

// MARK: Boussole (cap magnétique)

private final class HeadingForwarder: NSObject, CLLocationManagerDelegate {
    var onHeading: (@Sendable (Double, Double) -> Void)?
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        onHeading?(newHeading.magneticHeading, newHeading.headingAccuracy)
    }
}

@MainActor @Observable
final class CompassTool {
    var heading = 0.0
    var accuracy = -1.0
    var status = "Démarrage…"
    @ObservationIgnored private let mgr = CLLocationManager()
    @ObservationIgnored private let fwd = HeadingForwarder()

    func start() {
        guard CLLocationManager.headingAvailable() else { status = "Boussole indisponible"; return }
        fwd.onHeading = { [weak self] h, a in Task { @MainActor in self?.apply(h, a) } }
        mgr.delegate = fwd
        mgr.requestWhenInUseAuthorization()
        mgr.headingFilter = 1
        mgr.startUpdatingHeading()
    }
    private func apply(_ h: Double, _ a: Double) { heading = h; accuracy = a; status = "Actif" }
    func stop() { mgr.stopUpdatingHeading() }
}

// MARK: Détecteur de secousse / toc

@MainActor @Observable
final class ShakeTool {
    var g = 0.0
    var maxG = 0.0
    var knocks = 0
    var status = "Démarrage…"
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored private var armed = true

    func start() {
        guard m.isDeviceMotionAvailable else { status = "Capteur de mouvement indisponible"; return }
        status = "Actif"
        m.deviceMotionUpdateInterval = 1.0 / 50
        m.startDeviceMotionUpdates(to: sensorQueue) { [weak self] motion, _ in
            guard let a = motion?.userAcceleration else { return }
            let mag = sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
            Task { @MainActor in self?.ingest(mag) }
        }
    }
    private func ingest(_ mag: Double) {
        g = mag
        maxG = max(maxG, mag)
        if mag > 1.2, armed { knocks += 1; armed = false; haptic(.click) }
        if mag < 0.4 { armed = true }
    }
    func reset() { maxG = 0; knocks = 0 }
    func stop() { m.stopDeviceMotionUpdates() }
}

// MARK: Chronomètre

@MainActor @Observable
final class ChronoTool {
    var elapsed: TimeInterval = 0
    var running = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var start: Date?
    @ObservationIgnored private var base: TimeInterval = 0

    func toggle() {
        if running { pause() } else { run() }
    }
    private func run() {
        running = true; start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            Task { @MainActor in guard let self, let s = self.start else { return }; self.elapsed = self.base + Date().timeIntervalSince(s) }
        }
    }
    private func pause() {
        running = false; base = elapsed; timer?.invalidate(); timer = nil
    }
    func reset() { pause(); elapsed = 0; base = 0 }
}
