import CoreLocation
import CoreMotion
import Foundation
import SensorKit
import SwiftUI
import AVFoundation
#if canImport(WatchKit)
import WatchKit
#endif

/// Micro ouvert hors du fil principal : `record()` peut attendre indéfiniment le service audio.
/// L'enregistreur n'est touché que sur `queue` ; l'état partagé est protégé par `lock`. Rien n'est conservé.
nonisolated private final class MicrophoneMeter: @unchecked Sendable {
    enum State: Sendable { case opening, level(Double), failed(String) }
    private let queue = DispatchQueue(label: "cyberwatch.micro", qos: .userInitiated)
    private let lock = NSLock()
    private var shared = State.opening
    private var wanted = false
    private var recorder: AVAudioRecorder?
    /// Une mesure est programmée. Lu et écrit sur `queue`.
    private var isMeasuring = false

    var state: State { lock.withLock { shared } }
    private var isWanted: Bool { lock.withLock { wanted } }
    private func set(_ s: State) { lock.withLock { shared = s } }

    func open() {
        lock.withLock { wanted = true; shared = .opening }
        queue.async { [self] in
            guard isWanted else { return }
            guard recorder == nil else { if !isMeasuring { measure() }; return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record)
                try session.setActive(true)
                let r = try AVAudioRecorder(url: URL(fileURLWithPath: "/dev/null"), settings: [
                    AVFormatIDKey: Int(kAudioFormatAppleLossless), AVSampleRateKey: 44100.0, AVNumberOfChannelsKey: 1,
                ])
                r.isMeteringEnabled = true
                guard r.record() else { set(.failed("il n'a pas démarré")); return }
                recorder = r
                measure()
            } catch { set(.failed(error.localizedDescription)) }
        }
    }
    private func measure() {
        isMeasuring = false
        guard isWanted, let r = recorder else { return }
        // Interrompu par le système (appel, passage au cadran) : le dernier niveau serait répété indéfiniment.
        guard r.isRecording || r.record() else { recorder = nil; set(.failed("mesure interrompue, rouvrez cet écran")); return }
        r.updateMeters()
        isMeasuring = true
        set(.level(Double(r.averagePower(forChannel: 0))))
        queue.asyncAfter(deadline: .now() + 0.2) { [self] in measure() }
    }
    func close() {
        lock.withLock { wanted = false }
        queue.async { [self] in
            guard !isWanted, let r = recorder else { return }
            r.stop(); recorder = nil
            try? AVAudioSession.sharedInstance().setActive(false)
        }
    }
}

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
    @ObservationIgnored private var warmup: [Double] = []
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
        // Référence : moyenne des 15 premières mesures (1 s), car la montre a son propre champ.
        if warmup.count < 15 {
            warmup.append(mag)
            baseline = warmup.reduce(0, +) / Double(warmup.count)
            ema = EMA(factor: 0.03); _ = ema.update(baseline)
            return
        }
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
    func resetBaseline() { warmup = []; maxField = 0; intensity = 0; level = .calm }
    func stop() { m.stopMagnetometerUpdates(); m.stopDeviceMotionUpdates() }
}

// MARK: Trace d'arrêt

/// Retient l'outil en cours : s'il est encore noté au lancement suivant, l'app s'est arrêtée dedans.
enum ToolTrace {
    private static let key = "tool.trace"
    /// Lu une seule fois, avant que l'outil suivant n'écrase la trace.
    static let previous = UserDefaults.standard.string(forKey: key)
    static func mark(_ step: String) { _ = previous; UserDefaults.standard.set(step, forKey: key) }
    static func clear() { _ = previous; UserDefaults.standard.removeObject(forKey: key) }
}

// MARK: Baromètre / altimètre

@Observable
final class BaroTool {
    private(set) var pressure: Double?
    private(set) var relativeAltitude = 0.0
    private(set) var samples: [Barometer.Sample] = UserDefaults.standard.data(forKey: "baro.samples").flatMap { try? JSONDecoder().decode([Barometer.Sample].self, from: $0) } ?? []
    private(set) var status = "Démarrage…"
    @ObservationIgnored private var altimeter: CMAltimeter?
    var trend: Barometer.Trend? { Barometer.trend(samples, at: Date()) }

    /// `@Sendable` : le rappel n'est lié à aucun thread. Sans cela, Swift arrête l'app si le système l'appelle hors du thread principal.
    private func handler() -> @Sendable (CMAltitudeData?, (any Error)?) -> Void {
        { @Sendable [weak self] data, error in
            let hPa = data.map { $0.pressure.doubleValue * 10 }, altitude = data?.relativeAltitude.doubleValue ?? 0
            let problem = error?.localizedDescription
            Task { @MainActor in self?.receive(hPa, altitude, problem) }
        }
    }
    func start() {
        #if DEBUG
        // Le simulateur n'a pas de baromètre : vérifie au moins que le rappel supporte un thread de fond.
        let h = handler()
        DispatchQueue.global().async { h(nil, nil) }
        #endif
        guard CMAltimeter.isRelativeAltitudeAvailable() else { status = "Baromètre indisponible"; return }
        switch CMAltimeter.authorizationStatus() {
        case .denied, .restricted: status = "Mouvement refusé (Réglages)"; return
        default: break
        }
        ToolTrace.mark("Baromètre")
        let a = CMAltimeter()
        altimeter = a
        a.startRelativeAltitudeUpdates(to: .main, withHandler: handler())
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if let self, altimeter != nil, pressure == nil, status == "Démarrage…" { status = "Aucune mesure reçue" }
        }
    }
    private func receive(_ hPa: Double?, _ altitude: Double, _ problem: String?) {
        if let problem { status = problem }
        guard let hPa else { return }
        status = "Actif"
        pressure = hPa
        relativeAltitude = altitude
        let updated = Barometer.record(.init(date: Date(), hPa: hPa), in: samples)
        guard updated != samples else { return }
        samples = updated
        UserDefaults.standard.set(try? JSONEncoder().encode(updated), forKey: "baro.samples")
    }
    func stop() { altimeter?.stopRelativeAltitudeUpdates(); altimeter = nil; ToolTrace.clear() }
}

// MARK: Sonomètre

/// `AVAudioRecorder` mesure le niveau sans rappel audio ni `AVAudioEngine`. Il écrit dans /dev/null : aucun son n'est conservé.
@Observable
final class SoundTool {
    private(set) var spl: Double?
    private(set) var stats = SoundStats()
    private(set) var status = "Démarrage…"
    /// Décalage entre le niveau numérique et des décibels réels, à régler avec un sonomètre de référence.
    var calibration = UserDefaults.standard.object(forKey: "sound.calibration") as? Double ?? 100 {
        didSet { UserDefaults.standard.set(calibration, forKey: "sound.calibration"); stats = SoundStats() }
    }
    @ObservationIgnored private let meter = MicrophoneMeter()
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in await self?.run() }
    }
    private func run() async {
        status = "Autorisation micro…"
        guard await AVAudioApplication.requestRecordPermission() else { status = "Micro refusé (Réglages)"; return }
        guard !Task.isCancelled else { return }
        ToolTrace.mark("Sonomètre : ouverture du micro")
        status = "Ouverture du micro…"
        meter.open()
        // L'ouverture peut rester bloquée dans le système : l'écran, lui, doit rester utilisable et le dire.
        let deadline = ContinuousClock.now + .seconds(6)
        while !Task.isCancelled {
            switch meter.state {
            case .opening: if ContinuousClock.now > deadline { status = "Le micro ne répond pas. Fermez l'app et réessayez." }
            case .failed(let reason): status = "Micro : \(reason)"; spl = nil; ToolTrace.clear(); return
            case .level(let dBFS):
                if status != "Actif" { status = "Actif"; ToolTrace.mark("Sonomètre : mesure") }
                let v = SoundMeter.estimatedSPL(dBFS: dBFS, calibration: calibration)
                spl = v
                stats.add(v)
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
    func resetStats() { stats = SoundStats() }
    func stop() {
        task?.cancel(); task = nil; spl = nil
        meter.close()
        ToolTrace.clear()
    }
}

// MARK: Retour au point

/// Enregistre une position (voiture, tente, entrée) et y ramène. Un seul point, gardé sur la montre.
@Observable
final class WaypointTool {
    struct Mark: Codable { let point: GeoPoint, date: Date }
    private(set) var mark: Mark? = UserDefaults.standard.data(forKey: "waypoint").flatMap { try? JSONDecoder().decode(Mark.self, from: $0) }
    private(set) var here: GeoPoint?
    private(set) var accuracy = 0.0
    private(set) var status = "Recherche GPS…"
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        manager.requestWhenInUseAuthorization()
        task = Task { [weak self] in
            do {
                for try await u in CLLocationUpdate.liveUpdates() {
                    guard let self, !Task.isCancelled else { return }
                    if u.authorizationDenied { status = "Localisation refusée (Réglages)" }
                    guard let l = u.location, l.horizontalAccuracy >= 0 else { continue }
                    here = GeoPoint(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
                    accuracy = l.horizontalAccuracy
                    status = "Actif · ±\(Int(accuracy)) m"
                }
            } catch { self?.status = "GPS : \(error.localizedDescription)" }
        }
    }
    func save() {
        guard let here else { return }
        mark = Mark(point: here, date: Date())
        UserDefaults.standard.set(try? JSONEncoder().encode(mark), forKey: "waypoint")
        haptic(.success)
    }
    func forget() { mark = nil; UserDefaults.standard.removeObject(forKey: "waypoint") }
    func stop() { task?.cancel(); task = nil }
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
        pedometer.startUpdates(from: Calendar.current.startOfDay(for: Date())) { @Sendable [weak self] data, _ in
            guard let d = data else { return }
            let s = d.numberOfSteps.intValue, dist = d.distance?.doubleValue ?? 0, cad = d.currentCadence?.doubleValue ?? 0
            DispatchQueue.main.async { self?.steps = s; self?.distance = dist; self?.cadence = cad }
        }
    }
    func stop() { pedometer.stopUpdates() }
}

// MARK: Boussole (cap magnétique)

private final class HeadingForwarder: NSObject, CLLocationManagerDelegate {
    var onHeading: ((Double, Double, Double) -> Void)?
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        onHeading?(newHeading.magneticHeading, newHeading.trueHeading, newHeading.headingAccuracy)
    }
    // La position ne sert qu'à iOS, pour calculer le nord géographique : elle n'est pas lue ici.
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}

@MainActor @Observable
final class CompassTool {
    /// Cap magnétique ; nil tant qu'aucune mesure fiable n'est reçue.
    var heading: Double?
    /// Cap par rapport au nord géographique, celui des cartes et du GPS. Exige la position.
    var trueHeading: Double?
    var accuracy = -1.0
    var status = "Démarrage…"
    @ObservationIgnored private let mgr = CLLocationManager()
    @ObservationIgnored private let fwd = HeadingForwarder()

    /// `geographic` : active aussi la position, sans laquelle le nord géographique n'est pas calculé.
    func start(geographic: Bool = false) {
        guard CLLocationManager.headingAvailable() else { status = "Boussole indisponible"; return }
        fwd.onHeading = { [weak self] magnetic, geographic, accuracy in
            DispatchQueue.main.async {
                guard let self else { return }
                // Précision négative : champ perturbé, le cap n'a pas de sens.
                let isValid = accuracy >= 0
                self.heading = isValid ? magnetic : nil
                self.trueHeading = isValid && geographic >= 0 ? geographic : nil
                self.accuracy = accuracy
                self.status = isValid ? "Actif" : "Champ perturbé : éloignez les aimants et tracez un 8"
            }
        }
        mgr.delegate = fwd
        mgr.requestWhenInUseAuthorization()
        mgr.headingFilter = 1
        mgr.startUpdatingHeading()
        if geographic { mgr.desiredAccuracy = kCLLocationAccuracyKilometer; mgr.startUpdatingLocation() }
    }
    func stop() { mgr.stopUpdatingHeading(); mgr.stopUpdatingLocation() }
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
