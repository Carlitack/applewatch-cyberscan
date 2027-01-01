import CoreLocation
import CoreMotion
import CyberDesign
import SensorKit
import Survey
import SwiftUI

private final class NorthForwarder: NSObject, CLLocationManagerDelegate {
    var onHeading: ((Double, Double, Double) -> Void)?
    func locationManager(_ manager: CLLocationManager, didUpdateHeading h: CLHeading) { onHeading?(h.magneticHeading, h.trueHeading, h.headingAccuracy) }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}

@Observable
final class CompassModel {
    private(set) var magnetic: Double?
    private(set) var roll = 0.0
    private(set) var elevation = 0.0
    private(set) var accuracy = -1.0
    private(set) var isMissing = false
    /// Écart entre le nord magnétique et le nord des cartes. Connu seulement si la position est déjà autorisée.
    private(set) var declination: Double?
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let forward = NorthForwarder()
    /// Cap visé, arrondi au nord des cartes si possible.
    var heading: Double? { magnetic.map { ($0 + (declination ?? 0) + 360).truncatingRemainder(dividingBy: 360) } }
    var north: String { declination == nil ? "nord magnétique" : "nord géographique" }

    func start() {
        guard m.isDeviceMotionAvailable, CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical) else { isMissing = true; return }
        forward.onHeading = { [weak self] magnetic, geographic, accuracy in
            DispatchQueue.main.async {
                guard let self else { return }
                self.accuracy = accuracy
                if accuracy >= 0, geographic >= 0 { self.declination = (geographic - magnetic + 540).truncatingRemainder(dividingBy: 360) - 180 }
            }
        }
        manager.delegate = forward; manager.startUpdatingHeading()
        if [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) { manager.desiredAccuracy = kCLLocationAccuracyKilometer; manager.startUpdatingLocation() }
        m.deviceMotionUpdateInterval = 1.0 / 30
        m.startDeviceMotionUpdates(using: .xMagneticNorthZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let r = motion.attitude.rotationMatrix, g = motion.gravity
            let h = Sighting.heading(m21: r.m21, m22: r.m22, m31: r.m31, m32: r.m32, m33: r.m33)
            // Lissé par le plus court chemin : sans cela, 359° et 1° feraient 180°.
            if let old = magnetic {
                let way = (h - old + 540).truncatingRemainder(dividingBy: 360) - 180
                magnetic = (old + way * 0.25 + 360).truncatingRemainder(dividingBy: 360)
            } else { magnetic = h }
            roll = LevelMath.roll(gx: g.x, gy: g.y); elevation = LevelMath.elevation(gz: g.z)
        }
    }
    func stop() { m.stopDeviceMotionUpdates(); manager.stopUpdatingHeading(); manager.stopUpdatingLocation(); magnetic = nil }
}

struct CompassView: View {
    @State private var model = CompassModel()
    @State private var isAiming = false
    private var heading: String { model.heading.map { "\(Int($0.rounded()) % 360)° \(GeoPoint.cardinal($0))" } ?? "…" }
    private var up: String { "Visée \(Units.number(model.elevation, 1))° \(model.elevation >= 0 ? "au-dessus" : "au-dessous") de l'horizon" }
    var body: some View {
        InstrumentPage(title: "Boussole") {
            if model.isMissing { ContentUnavailableView("Boussole indisponible", systemImage: "location.north.line") }
            else {
                if isAiming { SightView(roll: model.roll, elevation: model.elevation, lines: { ["Cap \(heading), \(model.north)", "\(up) · \(Date().formatted(date: .numeric, time: .shortened))"] }, name: "Boussole") } else { dial }
                Reading(value: heading, detail: "\(model.north) · \(up)")
                if model.accuracy < 0 || model.accuracy > 20 { Label("Champ perturbé : éloignez les aimants et le métal, puis tracez un 8 avec l'iPhone.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(CW.orange) }
                Button(isAiming ? "Revenir au cadran" : "Viser avec la caméra", systemImage: isAiming ? "safari" : "camera.viewfinder") { isAiming.toggle() }.buttonStyle(.bordered).controlSize(.large)
                KeepBar(isReady: model.heading != nil) { InstrumentRecord(tool: "Boussole", value: heading, details: [up, model.north]) }
            }
            Note("Debout, le cap est celui que vise la caméra. À plat, celui du haut de l'iPhone. Une coque aimantée fausse la mesure.")
        }
        .onAppear { model.start() }.onDisappear { model.stop() }
    }
    private var dial: some View {
        ZStack {
            Circle().fill(CW.surface); Circle().stroke(CW.stroke, lineWidth: 2)
            ForEach(0..<36, id: \.self) { i in Rectangle().fill(CW.secondary).frame(width: 2, height: i % 9 == 0 ? 16 : 8).offset(y: -118).rotationEffect(.degrees(Double(i) * 10)) }
            ForEach(Array(["N", "E", "S", "O"].enumerated()), id: \.offset) { i, t in Text(t).font(.title2.bold()).foregroundStyle(i == 0 ? CW.red : CW.ink).offset(y: -90).rotationEffect(.degrees(Double(i) * 90)) }
        }.rotationEffect(.degrees(-(model.heading ?? 0))).frame(width: 260, height: 260)
            .overlay(alignment: .top) { Image(systemName: "arrowtriangle.down.fill").foregroundStyle(CW.tint).offset(y: -14) }
            .padding(.top, 14).accessibilityElement().accessibilityLabel("Cadran")
    }
}
