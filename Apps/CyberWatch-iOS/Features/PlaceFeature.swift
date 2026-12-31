import CoreLocation
import CoreMotion
import CyberCore
import CyberDesign
import MapKit
import Survey
import SwiftUI

/// Endroit et nord d'un scan : seulement pendant le scan, et seulement si la personne l'a demandé.
@Observable
final class PlaceFinder {
    /// Éteint au départ : un fichier qui porte l'endroit dit aussi où l'on habite.
    var isOn: Bool { didSet { if !isTesting { UserDefaults.standard.set(isOn, forKey: Self.key) } } }
    /// Précision de la meilleure position reçue, en mètres.
    private(set) var accuracy: Double?
    private(set) var isRefused = false
    private static let key = "cwScanPlace"
    private let isTesting: Bool
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var fresh: CLLocation?
    @ObservationIgnored private var best: (fix: CLLocation, spot: V3)?
    @ObservationIgnored private var headings: [Double] = []

    init(testing: Bool) {
        isTesting = testing
        isOn = testing ? false : UserDefaults.standard.bool(forKey: Self.key)
    }

    /// Oublie le scan d'avant.
    func begin() { best = nil; fresh = nil; headings = []; accuracy = nil }
    func start() {
        guard isOn, updates == nil else { return }
        if isTesting { return pretend() }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        isRefused = [.denied, .restricted].contains(manager.authorizationStatus)
        guard !isRefused else { return }
        if CMMotionManager.availableAttitudeReferenceFrames().contains(.xTrueNorthZVertical) {
            motion.deviceMotionUpdateInterval = 0.02
            motion.startDeviceMotionUpdates(using: .xTrueNorthZVertical)
        }
        updates = Task { [weak self] in
            do {
                for try await u in CLLocationUpdate.liveUpdates() {
                    guard let self, !Task.isCancelled else { return }
                    isRefused = u.authorizationDenied || u.authorizationDeniedGlobally || u.authorizationRestricted
                    if let l = u.location, l.horizontalAccuracy > 0 { fresh = l }
                }
            } catch {}
        }
    }
    func stop() {
        updates?.cancel(); updates = nil
        motion.stopDeviceMotionUpdates()
    }
    /// À chaque image du scan : `pose` est la place de l'iPhone dans le scan, `time` l'heure de l'image.
    func look(_ pose: Pose, at time: TimeInterval) {
        guard updates != nil else { return }
        if let l = fresh {
            fresh = nil
            if abs(l.timestamp.timeIntervalSinceNow) < 5, best.map({ l.horizontalAccuracy < $0.fix.horizontalAccuracy }) ?? true {
                best = (l, pose.center)
                accuracy = l.horizontalAccuracy
            }
        }
        guard headings.count < 20_000, let m = motion.deviceMotion, abs(m.timestamp - time) < 0.06, m.magneticField.accuracy.rawValue > CMMagneticFieldCalibrationAccuracy.uncalibrated.rawValue else { return }
        let r = m.attitude.rotationMatrix, g = m.gravity
        if let h = Georeference.heading(rows: (V3(r.m11, r.m12, r.m13), V3(r.m21, r.m22, r.m23), V3(r.m31, r.m32, r.m33)), gravity: V3(g.x, g.y, g.z), aim: pose.z * -1) { headings.append(h) }
    }
    /// Au-delà de 100 m, une position ne dit plus dans quel bâtiment on est : rien n'est gardé.
    var place: Georeference? {
        guard isOn else { return nil }
        #if DEBUG
        if isTesting { return accuracy == nil ? nil : .example }
        #endif
        guard let best, best.fix.horizontalAccuracy <= 100 else { return nil }
        let c = best.fix.coordinate, n = Georeference.north(headings)
        return Georeference(latitude: c.latitude, longitude: c.longitude, altitude: best.fix.verticalAccuracy > 0 ? best.fix.altitude : nil, accuracy: best.fix.horizontalAccuracy,
                            heading: n?.heading, headingAccuracy: n?.accuracy, spot: best.spot)
    }
    private func pretend() {
        #if DEBUG
        accuracy = Georeference.example.accuracy
        #endif
    }

    /// Une position maintenant, pour poser un plan déjà scanné : la meilleure en vingt secondes, ou la première à 10 m près.
    func now() async -> CLLocation? {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        let listening = Task { () -> CLLocation? in
            var found: CLLocation?
            do {
                for try await u in CLLocationUpdate.liveUpdates() {
                    if Task.isCancelled || u.authorizationDenied || u.authorizationDeniedGlobally || u.authorizationRestricted { break }
                    guard let l = u.location, l.horizontalAccuracy > 0, abs(l.timestamp.timeIntervalSinceNow) < 5 else { continue }
                    if found.map({ l.horizontalAccuracy < $0.horizontalAccuracy }) ?? true { found = l }
                    if l.horizontalAccuracy <= 10 { break }
                }
            } catch {}
            return found
        }
        let limit = Task { try? await Task.sleep(for: .seconds(20)); listening.cancel() }
        defer { limit.cancel() }
        return await listening.value
    }
}

#if DEBUG
extension Georeference {
    /// Endroit public inventé pour les essais : le Champ-de-Mars, à Paris.
    static let example = Georeference(latitude: 48.8558, longitude: 2.2986, altitude: 33, accuracy: 6, heading: 30, headingAccuracy: 12)
}
#endif

extension Georeference {
    /// « ± 6 m, nord ± 12° », ou ce qui manque.
    var summary: String {
        let spot = accuracy.map { "± \(Units.number($0.rounded(.up), 0)) m" } ?? "Posé à la main"
        let north = heading == nil ? "nord inconnu" : headingAccuracy.map { "nord ± \(Units.number($0.rounded(.up), 0))°" }
        return [spot, north].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Réglage proposé avant un scan.
struct PlaceToggle: View {
    @Bindable var finder: PlaceFinder
    var body: some View {
        Toggle(isOn: $finder.isOn) {
            VStack(alignment: .leading) {
                Text("Noter l'endroit")
                Text("Position GPS et nord, écrits dans les fichiers que vous partagez.").font(.caption).foregroundStyle(CW.secondary)
            }
        }
    }
}
/// Pendant le scan : la précision obtenue, ou pourquoi il n'y en a pas.
struct PlaceBadge: View {
    let finder: PlaceFinder
    var body: some View {
        if finder.isOn {
            let text = finder.isRefused ? "refusé" : finder.accuracy.map { "± \(Units.number($0.rounded(.up), 0)) m" } ?? "…"
            Label(text, systemImage: finder.isRefused ? "location.slash" : "location").font(.callout.monospacedDigit()).foregroundStyle(CW.secondary)
                .accessibilityLabel(finder.isRefused ? "Localisation refusée" : finder.accuracy == nil ? "Recherche de la position" : "Endroit noté, \(text)")
        }
    }
}

/// Contours vus du dessus, dans le repère du scan.
struct Footprint {
    var shapes: [[V3]]
    var center: V3 {
        let p = shapes.flatMap { $0 }
        guard let f = p.first else { return .zero }
        let low = p.reduce(f) { pointwiseMin($0, $1) }, high = p.reduce(f) { pointwiseMax($0, $1) }
        return (low + high) / 2
    }
    /// Distance du milieu au point le plus loin.
    var reach: Double { let c = center; return shapes.flatMap { $0 }.map { hypot($0.x - c.x, $0.z - c.z) }.max() ?? 5 }

    init(_ p: FloorPlan) { shapes = p.rooms.map { r in r.outline.map { V3($0.x, 0, $0.y) } }.filter { $0.count > 2 } }
    /// Un scan libre : le rectangle qui l'entoure.
    init(_ s: Skin) {
        let b = s.bounds, x = (Double(b.min.x), Double(b.max.x)), z = (Double(b.min.z), Double(b.max.z))
        shapes = [[V3(x.0, 0, z.0), V3(x.1, 0, z.0), V3(x.1, 0, z.1), V3(x.0, 0, z.1)]]
    }
}

/// Le plan posé sur la photo aérienne.
struct PlaceMap: View {
    let footprint: Footprint, place: Georeference
    var body: some View {
        Map(initialPosition: .region(Self.region(footprint, place)), interactionModes: []) { PlaceShapes(footprint: footprint, place: place) }.mapStyle(.hybrid)
    }
    static func region(_ f: Footprint, _ g: Georeference) -> MKCoordinateRegion {
        let c = g.position(of: f.center), side = max(f.reach * 5, 40)
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude), latitudinalMeters: side, longitudinalMeters: side)
    }
}
private struct PlaceShapes: MapContent {
    let footprint: Footprint, place: Georeference
    var body: some MapContent {
        ForEach(footprint.shapes.indices, id: \.self) { i in
            MapPolygon(coordinates: footprint.shapes[i].map(at)).foregroundStyle(CW.green.opacity(0.35)).stroke(CW.green, lineWidth: 2)
        }
        if let r = place.accuracy { MapCircle(center: at(place.spot), radius: r).foregroundStyle(.clear).stroke(.white.opacity(0.7), lineWidth: 1) }
    }
    private func at(_ p: V3) -> CLLocationCoordinate2D { let q = place.position(of: p); return CLLocationCoordinate2D(latitude: q.latitude, longitude: q.longitude) }
}

/// Pose un plan sur la carte, ou corrige sa place : une photo aérienne est souvent plus juste qu'un GPS à l'intérieur.
struct GeoEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let footprint: Footprint
    /// Reçoit la nouvelle place, ou rien si elle doit être oubliée.
    let save: (Georeference?) -> Void
    private let isNew: Bool
    @State private var place: Georeference?
    @State private var angle: Double
    @State private var camera: MapCameraPosition
    @State private var isSearching = false
    @State private var hasChanged = false

    init(footprint: Footprint, place: Georeference?, save: @escaping (Georeference?) -> Void) {
        self.footprint = footprint; self.save = save
        isNew = place == nil
        _place = State(initialValue: place)
        _angle = State(initialValue: place?.heading ?? 0)
        _camera = State(initialValue: place.map { .region(PlaceMap.region(footprint, $0)) } ?? .userLocation(fallback: .automatic))
    }
    var body: some View {
        MapReader { proxy in
            Map(position: $camera) { if let place { PlaceShapes(footprint: footprint, place: place) } }
                .mapStyle(.hybrid)
                .onTapGesture { p in if let c = proxy.convert(p, from: .local) { put(c) } }
        }
        .ignoresSafeArea(edges: .horizontal)
        .safeAreaInset(edge: .bottom) { panel }
        .navigationTitle("Endroit").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save(place); dismiss() }.disabled(place == nil || !hasChanged) }
        }
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(place?.summary ?? "Pas encore posé").font(.headline).foregroundStyle(CW.green)
            Text("Touchez la carte là où se trouve le milieu du plan, puis tournez-le pour qu'il suive les murs du bâtiment.").font(.callout).foregroundStyle(CW.secondary)
            if place != nil {
                HStack {
                    Image(systemName: "rotate.right").foregroundStyle(CW.secondary).accessibilityHidden(true)
                    Slider(value: $angle, in: 0...360, step: 1) { Text("Sens du plan") }.onChange(of: angle) { turn() }
                    Text("\(Units.number(angle, 0))°").monospacedDigit().frame(width: 48, alignment: .trailing)
                }
            }
            HStack {
                Button { locate() } label: { if isSearching { HStack { ProgressView(); Text("Recherche…") } } else { Label("Ma position", systemImage: "location") } }.disabled(isSearching)
                Spacer()
                if !isNew { Button("Oublier l'endroit", role: .destructive) { save(nil); dismiss() } }
            }.buttonStyle(.bordered)
        }.padding().background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    /// Pose le milieu du plan à cet endroit.
    private func put(_ c: CLLocationCoordinate2D, accuracy: Double? = nil) {
        let middle = footprint.center, height = place?.position(of: middle).altitude
        place = Georeference(latitude: c.latitude, longitude: c.longitude, altitude: height, accuracy: accuracy, heading: angle, spot: middle)
        hasChanged = true
    }
    /// Tourne autour du milieu du plan : il ne s'éloigne pas de l'endroit où on l'a posé.
    private func turn() {
        guard var g = place?.anchored(at: footprint.center), g.heading != angle else { return }
        g.heading = angle; g.headingAccuracy = nil
        place = g
        hasChanged = true
    }
    private func locate() {
        isSearching = true
        Task {
            if let l = await app.survey.finder.now() {
                put(l.coordinate, accuracy: l.horizontalAccuracy)
                if let place { camera = .region(PlaceMap.region(footprint, place)) }
            } else { app.survey.report("Position introuvable. Autorisez la localisation, ou touchez la carte.") }
            isSearching = false
        }
    }
}
