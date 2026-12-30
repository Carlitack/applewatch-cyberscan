import Atlas
import CoreLocation
@preconcurrency import MapKit
import SensorKit
import SwiftUI
import WatchKit

extension GeoPoint {
    init(_ c: CLLocationCoordinate2D) { self.init(latitude: c.latitude, longitude: c.longitude) }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

private final class LocationForwarder: NSObject, CLLocationManagerDelegate {
    var onLocations: (([CLLocation]) -> Void)?
    var onChange: (() -> Void)?
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { onLocations?(locations) }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { onChange?() }
    // Une erreur passagère (tunnel, immeuble) ne doit pas arrêter la sortie : le système réessaie seul.
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}

/// Enregistre une sortie, écran éteint ou autre écran ouvert, et la remet ensuite à l'iPhone.
@Observable
final class OutingModel {
    struct Target: Hashable { let name: String, point: GeoPoint }
    static let shared = OutingModel()

    private(set) var outing: Outing?
    private(set) var here: CLLocation?
    private(set) var status = "Recherche GPS…"
    /// Tracé allégé, recalculé à chaque relevé retenu.
    private(set) var lines: [[GeoPoint]] = []
    private(set) var saved = Atlas()
    private(set) var target: Target?
    private(set) var route: [GeoPoint] = []
    private(set) var instruction: String?
    let heart = HeartTool()
    var message: String?

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let forwarder = LocationForwarder()
    @ObservationIgnored private var guide: RouteGuide?
    @ObservationIgnored private var guidance = GuidanceState(lead: 40)
    @ObservationIgnored private var isRouting = false
    @ObservationIgnored private var routedAt = Date.distantPast
    @ObservationIgnored private var keptAt = Date.distantPast
    /// Vrai si le fichier existe mais n'a pas pu être lu : on n'écrit alors rien par-dessus.
    @ObservationIgnored private var isReadOnly = false

    private static let folder = URL.applicationSupportDirectory.appending(path: "Sorties")
    private static let archive = folder.appending(path: "sorties.json")
    private static let current = folder.appending(path: "en-cours.json")
    private static let outbox = folder.appending(path: "envois")

    private init() {
        do { saved = try Atlas.load(from: Self.archive) } catch { isReadOnly = true }
        try? FileManager.default.createDirectory(at: Self.outbox, withIntermediateDirectories: true)
        // L'app a été arrêtée pendant une sortie : le tracé est gardé jusqu'au dernier enregistrement.
        if let data = try? Data(contentsOf: Self.current) {
            if let t = (try? JSONDecoder().decode(Outing.self, from: data))?.recovered() { keep(t) }
            try? FileManager.default.removeItem(at: Self.current)
        }
    }

    // MARK: Départ, pause, fin

    func start(_ a: Outing.Activity, heart wantsHeart: Bool, to t: Target? = nil) {
        guard outing == nil else { return }
        let now = Date()
        outing = Outing(activity: a, name: "\(a.title) du \(now.formatted(date: .abbreviated, time: .shortened))", at: now)
        lines = []; here = nil; status = "Recherche GPS…"
        listen()
        if wantsHeart { heart.start(limited: false) }
        if let t { go(to: t) }
        WKInterfaceDevice.current().play(.start)
    }
    func togglePause() {
        guard var o = outing else { return }
        if o.isPaused { o.resume(at: Date()) } else { o.pause(at: Date()) }
        outing = o
        WKInterfaceDevice.current().play(o.isPaused ? .stop : .start)
        keepCurrent()
    }
    func finish() {
        guard let o = outing else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        heart.stop()
        forgetTarget()
        outing = nil; lines = []
        if let t = o.finished(at: Date()) { keep(t) } else { message = "Sortie trop courte : rien n'a été enregistré." }
        try? FileManager.default.removeItem(at: Self.current)
        WKInterfaceDevice.current().play(.success)
    }

    // MARK: Position

    private func listen() {
        forwarder.onLocations = { [weak self] in $0.forEach { self?.moved(to: $0) } }
        forwarder.onChange = { [weak self] in self?.checkPermission() }
        manager.delegate = forwarder
        manager.requestWhenInUseAuthorization()
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // Sans séance d'entraînement : fonctionne aussi avec l'IPA sans HealthKit.
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
        checkPermission()
    }
    private func checkPermission() {
        switch manager.authorizationStatus {
        case .denied, .restricted: status = "Localisation refusée (Réglages)"
        case .notDetermined: status = "Autorisez la localisation"
        default: if here == nil { status = "Recherche GPS…" }
        }
    }
    private func moved(to l: CLLocation) {
        guard l.horizontalAccuracy >= 0, var o = outing else { return }
        here = l
        status = l.horizontalAccuracy <= 30 ? "Actif · ±\(Int(l.horizontalAccuracy)) m" : "GPS imprécis : ±\(Int(l.horizontalAccuracy)) m"
        let p = GeoPoint(l.coordinate), count = o.track.fixes.count
        let lap = o.add(p, altitude: l.verticalAccuracy > 0 ? l.altitude : nil, accuracy: l.horizontalAccuracy, at: l.timestamp)
        if o.track.fixes.count != count {
            outing = o
            lines = o.track.lines()
            if Date().timeIntervalSince(keptAt) > 60 { keepCurrent() }
        }
        if lap != nil { WKInterfaceDevice.current().play(.notification) }
        lead(from: p, accuracy: l.horizontalAccuracy)
    }
    /// Vitesse du moment ; nulle si le GPS se tait, plutôt que figée sur la dernière valeur.
    func speed(at now: Date) -> Double {
        guard let here, outing?.isPaused == false, now.timeIntervalSince(here.timestamp) < 10 else { return 0 }
        return max(0, here.speed)
    }

    // MARK: Itinéraire

    func go(to t: Target) {
        target = t; route = []; guide = nil; routedAt = .distantPast
        instruction = "Vers \(t.name)"
        if let here { lead(from: GeoPoint(here.coordinate), accuracy: here.horizontalAccuracy) }
    }
    func forgetTarget() { target = nil; route = []; guide = nil; instruction = nil }

    private func lead(from p: GeoPoint, accuracy: Double) {
        guard let t = target, let o = outing else { return }
        guard var g = guide else {
            let d = p.distance(to: t.point)
            if d <= max(20, min(accuracy, 40)) { return arrive(at: t) }
            instruction = "\(t.name) : \(Measure.distance(d)) à vol d'oiseau, \(GeoPoint.cardinal(p.bearing(to: t.point)))"
            // Sans réseau, nouvel essai chaque minute.
            if !isRouting, Date().timeIntervalSince(routedAt) > 60 { Task { await computeRoute(from: p, to: t, by: o.activity) } }
            return
        }
        let now = g.update(p)
        guide = g
        instruction = now.nextStep.map { "\(Measure.distance(now.distanceToNext)) : \(g.steps[$0].instruction)" } ?? "\(t.name) : \(Measure.distance(now.remaining))"
        switch guidance.react(to: now, accuracy: accuracy, steps: g.steps) {
        case .announce: WKInterfaceDevice.current().play(.directionUp)
        case .arrived: arrive(at: t)
        case .reroute:
            guide = nil; routedAt = .distantPast
            WKInterfaceDevice.current().play(.retry)
        case nil: break
        }
    }
    private func arrive(at t: Target) {
        forgetTarget()
        instruction = "Arrivé : \(t.name)"
        WKInterfaceDevice.current().play(.success)
    }
    private func computeRoute(from p: GeoPoint, to t: Target, by a: Outing.Activity) async {
        isRouting = true; routedAt = Date()
        defer { isRouting = false }
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: t.point.coordinate))
        r.transportType = a == .bike ? .cycling : .walking
        // Un échec n'est pas une erreur à montrer : la distance à vol d'oiseau reste affichée.
        guard let best = try? await MKDirections(request: r).calculate().routes.first, target == t, outing != nil else { return }
        var c = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: best.polyline.pointCount)
        best.polyline.getCoordinates(&c, range: NSRange(location: 0, length: c.count))
        let path = c.map { GeoPoint($0) }
        guide = RouteGuide(path: path, steps: best.steps.map { .init(instruction: $0.instructions, distance: $0.distance) })
        guidance = GuidanceState(lead: a.lead)
        route = path
        if let here { lead(from: GeoPoint(here.coordinate), accuracy: here.horizontalAccuracy) }
    }

    // MARK: Fichiers et iPhone

    private func keepCurrent() {
        guard let outing else { return }
        keptAt = Date()
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(outing).write(to: Self.current, options: .atomic)
    }
    private func keep(_ t: Track) {
        try? JSONEncoder().encode(t).write(to: Self.parcel(t.id), options: .atomic)
        saved.tracks.insert(t, at: 0)
        save()
        deliver()
    }
    private func save() {
        guard !isReadOnly else { message = "Les sorties de la montre n'ont pas pu être lues : le fichier est laissé intact. Celle-ci part vers l'iPhone."; return }
        do { try saved.save(to: Self.archive) } catch { message = error.localizedDescription }
    }
    func delete(_ t: Track) { saved.tracks.removeAll { $0.id == t.id }; save() }

    private static func parcel(_ id: UUID) -> URL { outbox.appending(path: "\(id.uuidString).json") }
    /// Le fichier d'envoi est supprimé une fois remis à l'iPhone.
    func isWaiting(_ t: Track) -> Bool { FileManager.default.fileExists(atPath: Self.parcel(t.id).path) }
    /// Appelé aussi à chaque changement de liaison : rien n'est perdu si l'iPhone était absent.
    func deliver() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.outbox, includingPropertiesForKeys: nil)) ?? []
        for f in files { WatchModel.shared.link.transfer(f) }
    }

    #if DEBUG
    /// Fausse sortie dans Toulouse, pour les captures de Scripts/watch-smoke.sh : aucun GPS dans le simulateur.
    func demo() {
        let corners = [GeoPoint(latitude: 43.6043, longitude: 1.4433), GeoPoint(latitude: 43.6085, longitude: 1.4421), GeoPoint(latitude: 43.6079, longitude: 1.4411),
                       GeoPoint(latitude: 43.6039, longitude: 1.4402), GeoPoint(latitude: 43.5994, longitude: 1.4397), GeoPoint(latitude: 43.6003, longitude: 1.4440)]
        let begin = Date(timeIntervalSinceNow: -1500)
        outing = Outing(activity: .walk, name: "Démonstration", at: begin)
        var path: [GeoPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let n = max(1, Int(a.distance(to: b) / 10))
            path += (0..<n).map { i in GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * Double(i) / Double(n), longitude: a.longitude + (b.longitude - a.longitude) * Double(i) / Double(n)) }
        }
        for (i, p) in path.enumerated() {
            moved(to: CLLocation(coordinate: p.coordinate, altitude: 140 + 12 * sin(Double(i) / 20), horizontalAccuracy: 4, verticalAccuracy: 3, course: 0, speed: 1.4,
                                 timestamp: begin.addingTimeInterval(1499 * Double(i) / Double(path.count - 1))))
        }
        keepCurrent()
        go(to: Target(name: "Capitole", point: corners[0]))
    }
    #endif
}
