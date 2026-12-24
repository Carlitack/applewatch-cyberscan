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

@MainActor private func haptic(_ type: WKHapticType) {
    #if canImport(WatchKit)
    WKInterfaceDevice.current().play(type)
    #endif
}

// MARK: Niveau à bulle / inclinomètre  (livraison directe sur .main — schéma prouvé)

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
        m.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            let a = LevelMath.angles(gx: g.x, gy: g.y, gz: g.z)
            self.pitch = a.pitch; self.roll = a.roll; self.tilt = a.tilt
            let b = LevelMath.bubble(gx: g.x, gy: g.y, radius: 1)
            self.bubble = CGPoint(x: b.x, y: b.y)
            let now = LevelMath.isLevel(pitch: a.pitch, roll: a.roll)
            if now, !self.wasLevel { haptic(.success) }
            self.wasLevel = now; self.level = now
        }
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
            m.startMagnetometerUpdates(to: .main) { [weak self] data, _ in
                guard let self, let f = data?.magneticField else { return }
                self.ingest(MagnetMath.magnitude(x: f.x, y: f.y, z: f.z))
            }
        } else if m.isDeviceMotionAvailable {
            status = "Actif (calibré)"
            m.deviceMotionUpdateInterval = 1.0 / 15
            m.startDeviceMotionUpdates(using: .xMagneticNorthZVertical, to: .main) { [weak self] motion, _ in
                guard let self, let f = motion?.magneticField, f.accuracy != .uncalibrated else { return }
                self.ingest(MagnetMath.magnitude(x: f.field.x, y: f.field.y, z: f.field.z))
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
        status = "Démarrage…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if let self, self.pressure == 0 { self.status = "Capteur silencieux (aucune donnée)" }
        }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let self, let d = data else { return }
            self.status = "Actif"
            self.pressure = d.pressure.doubleValue * 10
            self.relativeAltitude = d.relativeAltitude.doubleValue
            self.samples.append(.init(date: Date(), hPa: self.pressure))
            if self.samples.count > 240 { self.samples.removeFirst(self.samples.count - 240) }
            if let t = Barometer.trend(self.samples) { self.trendText = t.rawValue }
        }
    }
    func stop() { altimeter.stopRelativeAltitudeUpdates() }
}

// MARK: Sonomètre  (tout le montage audio sur le thread principal — correction du crash)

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
        status = "Autorisation micro…"
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted else { self.status = "Micro refusé (Réglages)"; return }
                self.begin()
            }
        }
        #else
        status = "Micro indisponible"
        #endif
    }
    #if canImport(AVFoundation) && os(watchOS)
    private func begin() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .default)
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
                DispatchQueue.main.async { self?.spl = spl; self?.scaleText = SoundMeter.scale(spl: spl).rawValue }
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
            DispatchQueue.main.async { self?.steps = s; self?.distance = dist; self?.cadence = cad }
        }
    }
    func stop() { pedometer.stopUpdates() }
}

// MARK: Boussole (cap magnétique)

private final class HeadingForwarder: NSObject, CLLocationManagerDelegate {
    var onHeading: ((Double, Double) -> Void)?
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
        fwd.onHeading = { [weak self] h, a in
            DispatchQueue.main.async { self?.heading = h; self?.accuracy = a; self?.status = "Actif" }
        }
        mgr.delegate = fwd
        mgr.requestWhenInUseAuthorization()
        mgr.headingFilter = 1
        mgr.startUpdatingHeading()
    }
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
        m.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let a = motion?.userAcceleration else { return }
            let mag = sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
            self.g = mag
            self.maxG = max(self.maxG, mag)
            if mag > 1.2, self.armed { self.knocks += 1; self.armed = false; haptic(.click) }
            if mag < 0.4 { self.armed = true }
        }
    }
    func reset() { maxG = 0; knocks = 0 }
    func stop() { m.stopDeviceMotionUpdates() }
}
