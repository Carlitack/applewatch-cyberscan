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

/// Un seul gestionnaire de mouvement partagé par les instruments (recommandation Apple).
enum Motion { static let manager = CMMotionManager() }

private func haptic(_ type: WKHapticType) {
    #if canImport(WatchKit)
    WKInterfaceDevice.current().play(type)
    #endif
}

// MARK: Niveau à bulle / inclinomètre

@Observable
final class LevelTool {
    var pitch = 0.0
    var roll = 0.0
    var tilt = 0.0
    var bubble: CGPoint = .zero
    var level = false
    @ObservationIgnored private var wasLevel = false

    func start() {
        let m = Motion.manager
        guard m.isDeviceMotionAvailable, !m.isDeviceMotionActive else { return }
        m.deviceMotionUpdateInterval = 1.0 / 20
        m.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            let a = LevelMath.angles(gx: g.x, gy: g.y, gz: g.z)
            pitch = a.pitch; roll = a.roll; tilt = a.tilt
            let b = LevelMath.bubble(gx: g.x, gy: g.y, radius: 1)
            bubble = CGPoint(x: b.x, y: b.y)
            let now = LevelMath.isLevel(pitch: a.pitch, roll: a.roll)
            if now, !wasLevel { haptic(.success) }
            wasLevel = now; level = now
        }
    }
    func stop() { Motion.manager.stopDeviceMotionUpdates() }
}

// MARK: Magnétomètre / détecteur de métal

@Observable
final class MagnetTool {
    var field = 0.0            // µT
    var baseline = 48.0
    var level = MagnetMath.Level.calm
    var intensity = 0.0
    var maxField = 0.0
    @ObservationIgnored private var ema = EMA(factor: 0.03)
    @ObservationIgnored private var lastPulse = Date.distantPast

    func start() {
        let m = Motion.manager
        guard m.isMagnetometerAvailable, !m.isMagnetometerActive else { return }
        m.magnetometerUpdateInterval = 1.0 / 15
        m.startMagnetometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let f = data?.magneticField else { return }
            let mag = MagnetMath.magnitude(x: f.x, y: f.y, z: f.z)
            field = mag
            maxField = max(maxField, mag)
            // La référence suit lentement le champ ambiant pour ignorer le biais de l'appareil.
            if level == .calm { baseline = ema.update(mag) }
            level = MagnetMath.level(magnitude: mag, baseline: baseline)
            intensity = MagnetMath.intensity(magnitude: mag, baseline: baseline)
            pulse()
        }
    }
    /// Vibre d'autant plus souvent que le champ est fort (métal proche).
    private func pulse() {
        guard intensity > 0.05 else { return }
        let interval = 0.6 - 0.5 * intensity           // 0,6 s (faible) → 0,1 s (fort)
        if Date().timeIntervalSince(lastPulse) >= interval {
            haptic(intensity > 0.6 ? .notification : .click)
            lastPulse = Date()
        }
    }
    func resetBaseline() { baseline = field; maxField = field; ema = EMA(factor: 0.03) }
    func stop() { Motion.manager.stopMagnetometerUpdates() }
}

// MARK: Baromètre / altimètre

@Observable
final class BaroTool {
    var pressure = 0.0         // hPa
    var relativeAltitude = 0.0 // m depuis le départ
    var trendText = "Mesure en cours…"
    @ObservationIgnored private let altimeter = CMAltimeter()
    @ObservationIgnored private var samples: [Barometer.Sample] = []

    func start() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { trendText = "Baromètre indisponible."; return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let self, let d = data else { return }
            pressure = d.pressure.doubleValue * 10     // kPa → hPa
            relativeAltitude = d.relativeAltitude.doubleValue
            samples.append(.init(date: Date(), hPa: pressure))
            if samples.count > 240 { samples.removeFirst(samples.count - 240) }
            if let t = Barometer.trend(samples) { trendText = t.rawValue }
        }
    }
    func stop() { altimeter.stopRelativeAltitudeUpdates() }
}

// MARK: Sonomètre

@Observable
final class SoundTool {
    var spl = 0.0
    var scaleText = "—"
    var denied = false
    #if canImport(AVFoundation)
    @ObservationIgnored private let engine = AVAudioEngine()
    #endif

    func start() {
        #if canImport(AVFoundation) && os(watchOS)
        let session = AVAudioSession.sharedInstance()
        session.requestRecordPermission { [weak self] granted in
            guard let self else { return }
            guard granted else { DispatchQueue.main.async { self.denied = true }; return }
            do {
                try session.setCategory(.record, mode: .measurement)
                try session.setActive(true)
                let input = engine.inputNode
                let format = input.inputFormat(forBus: 0)
                input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                    guard let self, let ch = buffer.floatChannelData?[0] else { return }
                    let n = Int(buffer.frameLength)
                    guard n > 0 else { return }
                    var sum = 0.0
                    for i in 0..<n { let v = Double(ch[i]); sum += v * v }
                    let rms = (sum / Double(n)).squareRoot()
                    let spl = SoundMeter.estimatedSPL(dBFS: SoundMeter.dBFS(amplitude: rms))
                    DispatchQueue.main.async {
                        self.spl = spl
                        self.scaleText = SoundMeter.scale(spl: spl).rawValue
                    }
                }
                try engine.start()
            } catch { DispatchQueue.main.async { self.denied = true } }
        }
        #endif
    }
    func stop() {
        #if canImport(AVFoundation) && os(watchOS)
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        try? AVAudioSession.sharedInstance().setActive(false)
        #endif
    }
}

// MARK: Podomètre

@Observable
final class StepTool {
    var steps = 0
    var distance = 0.0         // m
    var cadence = 0.0          // pas/s
    var available = CMPedometer.isStepCountingAvailable()
    @ObservationIgnored private let pedometer = CMPedometer()

    func start() {
        guard CMPedometer.isStepCountingAvailable() else { available = false; return }
        pedometer.startUpdates(from: Calendar.current.startOfDay(for: Date())) { [weak self] data, _ in
            guard let self, let d = data else { return }
            DispatchQueue.main.async {
                self.steps = d.numberOfSteps.intValue
                self.distance = d.distance?.doubleValue ?? 0
                self.cadence = d.currentCadence?.doubleValue ?? 0
            }
        }
    }
    func stop() { pedometer.stopUpdates() }
}
