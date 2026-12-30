import Atlas
import AVFoundation
import CoreLocation
import CyberCore
import CyberDesign
@preconcurrency import MapKit
import SensorKit
import SwiftUI
import WatchBridge

extension GeoPoint {
    init(_ c: CLLocationCoordinate2D) { self.init(latitude: c.latitude, longitude: c.longitude) }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
extension Place.Tint {
    var color: Color {
        switch self { case .green: CW.green; case .blue: .blue; case .purple: .purple; case .yellow: .yellow; case .orange: CW.orange; case .red: CW.red }
    }
}

enum MapLook: String, CaseIterable, Identifiable {
    case plan, hybrid, satellite
    var id: String { rawValue }
    var title: String { switch self { case .plan: "Plan"; case .hybrid: "Satellite et rues"; case .satellite: "Satellite" } }
    var symbol: String { switch self { case .plan: "map"; case .hybrid: "map.fill"; case .satellite: "globe.europe.africa.fill" } }
}

/// Familles de lieux cherchées autour de la zone affichée.
enum NearbyKind: String, CaseIterable, Identifiable {
    case food, coffee, visit, nature, view, hotel, transit, parking, fuel, charge, pharmacy, toilets
    var id: String { rawValue }
    var title: String {
        switch self {
        case .food: "Restaurants"; case .coffee: "Cafés"; case .visit: "À visiter"; case .nature: "Nature"; case .view: "Points de vue"; case .hotel: "Hôtels"
        case .transit: "Transports"; case .parking: "Parkings"; case .fuel: "Carburant"; case .charge: "Recharge"; case .pharmacy: "Pharmacies"; case .toilets: "Toilettes"
        }
    }
    var symbol: String {
        switch self {
        case .food: "fork.knife"; case .coffee: "cup.and.saucer.fill"; case .visit: "building.columns.fill"; case .nature: "leaf.fill"; case .view: "binoculars.fill"; case .hotel: "bed.double.fill"
        case .transit: "tram.fill"; case .parking: "parkingsign"; case .fuel: "fuelpump.fill"; case .charge: "bolt.car.fill"; case .pharmacy: "cross.fill"; case .toilets: "toilet.fill"
        }
    }
    var categories: [MKPointOfInterestCategory] {
        switch self {
        case .food: [.restaurant, .foodMarket]
        case .coffee: [.cafe, .bakery]
        case .visit: [.museum, .castle, .fortress, .landmark, .nationalMonument, .zoo, .aquarium, .theater, .planetarium]
        case .nature: [.park, .nationalPark, .beach, .hiking, .campground]
        case .view: [] // la catégorie d'Apple n'existe qu'à partir d'iOS 27 : cherché par son nom
        case .hotel: [.hotel]
        case .transit: [.publicTransport, .airport]
        case .parking: [.parking]
        case .fuel: [.gasStation]
        case .charge: [.evCharger]
        case .pharmacy: [.pharmacy, .hospital]
        case .toilets: [.restroom]
        }
    }
}

enum TravelMode: String, CaseIterable, Identifiable {
    case walk, bike, car
    var id: String { rawValue }
    var title: String { switch self { case .walk: "À pied"; case .bike: "À vélo"; case .car: "En voiture" } }
    var symbol: String { switch self { case .walk: "figure.walk"; case .bike: "bicycle"; case .car: "car.fill" } }
    var transport: MKDirectionsTransportType { switch self { case .walk: .walking; case .bike: .cycling; case .car: .automobile } }
    /// Distance d'annonce avant une manœuvre, en mètres.
    var lead: Double { switch self { case .walk: 40; case .bike: 80; case .car: 250 } }
}

/// Tout ce qu'on peut toucher sur la carte, quelle que soit son origine.
struct MapSpot: Identifiable {
    let id = UUID()
    var name: String
    var detail: String?
    var point: GeoPoint
    var item: MKMapItem?
    var place: Place?
    var discovery: Discovery?

    init(name: String, detail: String? = nil, point: GeoPoint) { self.name = name; self.detail = detail; self.point = point }
    init(_ i: MKMapItem) {
        name = i.name ?? "Lieu"; detail = i.placemark.title; point = GeoPoint(i.placemark.coordinate); item = i
    }
    init(_ p: Place) { name = p.name; detail = p.note.isEmpty ? nil : p.note; point = p.point; place = p }
    init(_ d: Discovery) { name = d.title; detail = d.detail; point = d.point; discovery = d }
    var mapItem: MKMapItem {
        if let item { return item }
        let i = MKMapItem(placemark: MKPlacemark(coordinate: point.coordinate))
        i.name = name
        return i
    }
}

enum MapSheet: Identifiable {
    case spot(MapSpot), edit(Place, isNew: Bool), places, discoveries, results
    var id: String {
        switch self {
        case .spot(let s): s.id.uuidString
        case .edit(let p, _): "edit" + p.id.uuidString
        case .places: "places"; case .discoveries: "discoveries"; case .results: "results"
        }
    }
}

@Observable
final class MapModel {
    private let services: AppServices
    private let discovery: DiscoveryService
    private let file: URL?
    /// Vrai si le fichier existe mais n'a pas pu être lu : on n'écrit alors rien par-dessus.
    private(set) var isReadOnly = false
    private(set) var atlas = Atlas()

    var camera: MapCameraPosition
    var region: MKCoordinateRegion?
    var sheet: MapSheet?
    /// Point en attente d'être posé d'un toucher : nouveau, ou existant à déplacer.
    var placing: Place?
    private(set) var results: [MapSpot] = []
    private(set) var resultsTitle = ""
    private(set) var discoveries: [Discovery] = []
    private(set) var isBusy = false

    private(set) var destination: MapSpot?
    private(set) var routes: [MKRoute] = []
    var chosen = 0
    var mode = TravelMode.walk { didSet { if mode != oldValue, destination != nil, !isGuiding { Task { await computeRoutes() } } } }

    private(set) var here: CLLocation?
    private(set) var isGuiding = false
    private(set) var position: RouteGuide.Position?
    private(set) var instruction: String?
    private(set) var hasArrived = false
    var speaks = true { didSet { if !speaks { voice.stopSpeaking(at: .immediate) } } }
    private(set) var track: Track?
    /// Trajet enregistré, affiché à la demande.
    private(set) var shown: Track?

    @ObservationIgnored var onPlacesChange: (() -> Void)?
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var background: CLBackgroundActivitySession?
    @ObservationIgnored private var guide: RouteGuide?
    @ObservationIgnored private var guidance = GuidanceState(lead: 40)
    @ObservationIgnored private var request = 0

    private static let france = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 46.6, longitude: 2.4), span: MKCoordinateSpan(latitudeDelta: 11, longitudeDelta: 11))

    init(_ s: AppServices, testing: Bool) {
        services = s
        discovery = DiscoveryService(http: s.http)
        file = testing ? nil : URL.applicationSupportDirectory.appending(path: "Atlas/atlas.json")
        camera = .userLocation(fallback: .region(Self.france))
        if let file {
            do { atlas = try Atlas.load(from: file) }
            catch { isReadOnly = true }
        }
    }

    var isAuthorized: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }
    var route: MKRoute? { routes.indices.contains(chosen) ? routes[chosen] : nil }
    private func report(_ e: any Error) { if !(e is CancellationError) { services.message = Self.explain(e) } }
    private static func explain(_ e: any Error) -> String {
        if case CyberError.http(status: 429, host: _) = e { return "Trop de demandes à Wikipédia : réessayez dans une minute." }
        return switch (e as? MKError)?.code {
        case .directionsNotFound: "Aucun itinéraire trouvé pour ce trajet."
        case .placemarkNotFound: "Aucun résultat ici."
        case .loadingThrottled: "Trop de demandes : réessayez dans une minute."
        case .serverFailure: "Le service de cartes d'Apple ne répond pas. Vérifiez la connexion."
        default: e.localizedDescription
        }
    }

    // MARK: Position

    func locate() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            services.message = "Localisation refusée. Réglages › Confidentialité › Service de localisation › CYBER WATCH."
            return
        default: break
        }
        follow()
        withAnimation { camera = .userLocation(followsHeading: isGuiding, fallback: .region(searchRegion)) }
    }

    /// Écoute la position tant que la carte est ouverte, ou qu'un guidage ou un trajet est en cours.
    func follow() {
        guard updates == nil, isAuthorized || manager.authorizationStatus == .notDetermined else { return }
        updates = Task { [weak self] in
            do {
                for try await u in CLLocationUpdate.liveUpdates() {
                    guard let self, !Task.isCancelled else { return }
                    if let l = u.location, l.horizontalAccuracy >= 0 { moved(to: l) }
                }
            } catch { self?.report(error) }
            self?.updates = nil
        }
    }
    func pause() {
        guard !isGuiding, track == nil else { return }
        updates?.cancel(); updates = nil
    }
    /// Autorise le suivi écran éteint, seulement pendant un guidage ou un enregistrement : iOS affiche alors son indicateur.
    private func updateBackground() {
        let needed = isGuiding || track != nil
        if needed, background == nil { background = CLBackgroundActivitySession() }
        if !needed { background?.invalidate(); background = nil }
        UIApplication.shared.isIdleTimerDisabled = isGuiding
    }

    private func moved(to l: CLLocation) {
        here = l
        let p = GeoPoint(l.coordinate)
        if track != nil { track?.add(p, altitude: l.verticalAccuracy > 0 ? l.altitude : nil, accuracy: l.horizontalAccuracy, at: l.timestamp) }
        guard isGuiding, var g = guide else { return }
        let now = g.update(p)
        guide = g
        position = now
        instruction = now.nextStep.map { g.steps[$0].instruction } ?? "Continuez jusqu'à la destination"
        switch guidance.react(to: now, accuracy: l.horizontalAccuracy, steps: g.steps) {
        case .announce(let text): say(text)
        case .arrived:
            hasArrived = true
            say("Vous êtes arrivé.")
            stopGuiding()
        case .reroute:
            say("Nouvel itinéraire.")
            Task { await reroute() }
        case nil: break
        }
    }

    // MARK: Recherche

    private var searchRegion: MKCoordinateRegion { region ?? Self.france }
    private var searchRadius: Double {
        let r = searchRegion
        return GeoPoint(r.center).distance(to: GeoPoint(latitude: r.center.latitude + r.span.latitudeDelta / 2, longitude: r.center.longitude))
    }

    private func present(_ items: [MKMapItem], title: String) {
        results = items.map(MapSpot.init)
        resultsTitle = title
        guard !results.isEmpty else { services.message = "Aucun résultat pour « \(title) » dans cette zone."; return }
        if results.count == 1 { show(results[0]) } else { sheet = .results; frame(results.map(\.point)) }
    }
    func search(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = q
        r.region = searchRegion
        await run { [self] in present(try await MKLocalSearch(request: r).start().mapItems, title: q) }
    }
    func nearby(_ k: NearbyKind) async {
        guard searchRadius < 60_000 else { services.message = "Zoomez sur une ville ou un quartier d'abord."; return }
        guard !k.categories.isEmpty else {
            let r = MKLocalSearch.Request()
            r.naturalLanguageQuery = "point de vue panoramique"
            r.region = searchRegion
            r.regionPriority = .required
            await run { [self] in present(try await MKLocalSearch(request: r).start().mapItems, title: k.title) }
            return
        }
        let r = MKLocalPointsOfInterestRequest(center: searchRegion.center, radius: min(max(searchRadius, 300), MKLocalPointsOfInterestRequest.maxRadius))
        r.pointOfInterestFilter = MKPointOfInterestFilter(including: k.categories)
        await run { [self] in present(try await MKLocalSearch(request: r).start().mapItems, title: k.title) }
    }
    func discover() async {
        guard searchRadius < 60_000 else { services.message = "Zoomez sur une ville d'abord."; return }
        let c = GeoPoint(searchRegion.center), radius = searchRadius
        await run { [self] in
            discoveries = try await discovery.around(c, radius: radius)
            if discoveries.isEmpty { services.message = "Rien de remarquable trouvé ici sur Wikipédia." } else { sheet = .discoveries }
        }
    }
    func summary(of d: Discovery) async -> String? { try? await discovery.summary(of: d.id) }
    func clearResults() { results = []; discoveries = []; resultsTitle = ""; shown = nil }

    private func run(_ body: () async throws -> Void) async {
        request += 1
        let mine = request
        isBusy = true
        do { try await body() } catch { report(error) }
        if mine == request { isBusy = false }
    }

    /// Lieu de la carte d'Apple touché par l'utilisateur.
    func open(_ f: MapFeature) async {
        do { show(MapSpot(try await MKMapItemRequest(feature: f).mapItem)) }
        catch { show(MapSpot(name: f.title ?? "Lieu", point: GeoPoint(f.coordinate))) }
    }
    func show(_ s: MapSpot) {
        sheet = .spot(s)
        withAnimation { camera = .region(MKCoordinateRegion(center: s.point.coordinate, latitudinalMeters: 900, longitudinalMeters: 900)) }
    }
    private func frame(_ points: [GeoPoint]) {
        let rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize(width: 1, height: 1))) }
        guard !rect.isNull else { return }
        withAnimation { camera = .rect(rect.insetBy(dx: -max(rect.width * 0.25, 2000), dy: -max(rect.height * 0.5, 2000))) }
    }

    // MARK: Mes points

    private func save() {
        guard let file else { onPlacesChange?(); return }
        guard !isReadOnly else { services.message = "Vos points n'ont pas pu être lus : rien n'est modifié pour ne pas les perdre."; return }
        do { try atlas.save(to: file) } catch { report(error) }
        onPlacesChange?()
    }
    func beginPlacing(_ p: Place? = nil) {
        sheet = nil
        placing = p ?? Place(name: "", point: GeoPoint(searchRegion.center))
    }
    func drop(at c: CLLocationCoordinate2D) {
        guard var p = placing else { return }
        placing = nil
        p.point = GeoPoint(c)
        if atlas.places.contains(where: { $0.id == p.id }) { store(p) } else { sheet = .edit(p, isNew: true) }
    }
    func store(_ p: Place) {
        var p = p
        p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.name.isEmpty { p.name = p.icon.title }
        if let i = atlas.places.firstIndex(where: { $0.id == p.id }) { atlas.places[i] = p } else { atlas.places.insert(p, at: 0) }
        save()
    }
    /// Pose un point là où l'on se trouve. Attend une position à 15 m près, vingt secondes au plus, et dit la précision obtenue.
    func dropHere(name: String, note: String) async {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        guard ![.denied, .restricted].contains(manager.authorizationStatus) else { services.message = "Localisation refusée. Réglages › Confidentialité › Service de localisation › CYBER WATCH."; return }
        let wasFollowing = updates != nil, start = Date()
        follow()
        defer { if !wasFollowing { pause() } }
        while start.timeIntervalSinceNow > -20, !Task.isCancelled {
            if let h = here, h.timestamp.timeIntervalSince(start) > -5, h.horizontalAccuracy <= 15 { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard let h = here, h.timestamp.timeIntervalSince(start) > -30 else { services.message = "Position introuvable. Réessayez près d'une fenêtre ou dehors."; return }
        let margin = Int(h.horizontalAccuracy.rounded(.up))
        store(Place(name: name, note: "\(note). Position GPS à ± \(margin) m.", point: GeoPoint(h.coordinate), icon: .home))
        services.message = "« \(name) » est sur la carte, à ± \(margin) m."
    }
    func delete(_ p: Place) { atlas.places.removeAll { $0.id == p.id }; save() }
    /// Ajoute les points et trajets absents. Ceux déjà là ne changent pas.
    func merge(_ other: Atlas) -> Int {
        guard !isReadOnly else { return 0 }
        let p = other.places.filter { n in !atlas.places.contains { $0.id == n.id } }, t = other.tracks.filter { n in !atlas.tracks.contains { $0.id == n.id } }
        guard !p.isEmpty || !t.isEmpty else { return 0 }
        atlas.places += p; atlas.tracks += t
        save()
        return p.count + t.count
    }
    func delete(_ t: Track) { if shown?.id == t.id { shown = nil }; atlas.tracks.removeAll { $0.id == t.id }; save() }
    func export() -> ExportFile? {
        services.attempt { try ExportFile(name: "cyberwatch-carte.gpx", data: GPX.export(places: atlas.places, tracks: atlas.tracks)) }
    }

    // MARK: Trajet enregistré

    func startTrack() {
        guard isAuthorized else { locate(); return }
        track = Track(name: "Trajet du \(Date().formatted(date: .abbreviated, time: .shortened))")
        follow(); updateBackground()
    }
    func stopTrack() {
        guard let t = track else { return }
        track = nil
        updateBackground()
        if t.fixes.count > 1 { atlas.tracks.insert(t, at: 0); save() } else { services.message = "Trajet trop court : rien n'a été enregistré." }
    }

    func show(_ t: Track) {
        sheet = nil; shown = t
        frame(t.fixes.map(\.point))
    }
    /// Sortie enregistrée par la montre. Peut arriver deux fois si la confirmation s'est perdue.
    func receive(_ file: Data) {
        guard let t = try? JSONDecoder().decode(Track.self, from: file), t.fixes.count > 1, !atlas.tracks.contains(where: { $0.id == t.id }) else { return }
        atlas.tracks.insert(t, at: 0)
        save()
    }

    // MARK: Itinéraire et guidage

    func go(to s: MapSpot) async {
        sheet = nil
        destination = s; hasArrived = false
        onPlacesChange?()
        await computeRoutes()
    }
    /// Envoie seulement la destination : la montre guide à la boussole.
    func sendToWatch(_ s: MapSpot) { destination = s; routes = []; onPlacesChange?() }

    private func directions(from: MKMapItem, to: MapSpot) async throws -> [MKRoute] {
        let r = MKDirections.Request()
        r.source = from; r.destination = to.mapItem
        r.transportType = mode.transport
        r.requestsAlternateRoutes = true
        return try await MKDirections(request: r).calculate().routes
    }
    func computeRoutes() async {
        guard let d = destination else { return }
        routes = []; chosen = 0
        guard isAuthorized else {
            locate()
            if manager.authorizationStatus == .notDetermined { services.message = "Autorisez la localisation, puis touchez « Recalculer »." }
            return
        }
        let wanted = mode
        await run { [self] in
            let found = try await directions(from: .forCurrentLocation(), to: d)
            guard destination?.id == d.id, mode == wanted else { return }
            routes = found
            if let r = found.first { withAnimation { camera = .rect(r.polyline.boundingMapRect.insetBy(dx: -r.polyline.boundingMapRect.width * 0.2 - 500, dy: -r.polyline.boundingMapRect.height * 0.4 - 500)) } }
        }
    }
    private static func path(_ l: MKPolyline) -> [GeoPoint] {
        var c = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: l.pointCount)
        l.getCoordinates(&c, range: NSRange(location: 0, length: l.pointCount))
        return c.map(GeoPoint.init)
    }
    private func load(_ r: MKRoute) -> Bool {
        guide = RouteGuide(path: Self.path(r.polyline), steps: r.steps.map { .init(instruction: $0.instructions, distance: $0.distance) })
        guidance = GuidanceState(lead: mode.lead)
        return guide != nil
    }
    func startGuiding() {
        guard let r = route, load(r) else { return }
        isGuiding = true; hasArrived = false; position = nil
        instruction = r.steps.first { !$0.instructions.isEmpty }?.instructions
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        updateBackground(); follow()
        withAnimation { camera = .userLocation(followsHeading: true, fallback: .region(searchRegion)) }
        if let instruction { say(instruction) }
    }
    private func reroute() async {
        guard isGuiding, let d = destination else { return }
        do {
            let found = try await directions(from: .forCurrentLocation(), to: d)
            guard isGuiding, destination?.id == d.id, let r = found.first else { return }
            routes = found; chosen = 0
            _ = load(r)
        } catch { instruction = "Recalcul impossible : revenez sur l'itinéraire." }
    }
    func stopGuiding() {
        isGuiding = false; guide = nil; position = nil; instruction = nil
        updateBackground()
    }
    func clearRoute() {
        stopGuiding()
        destination = nil; routes = []; hasArrived = false
        onPlacesChange?()
    }
    private func say(_ text: String) {
        guard speaks else { return }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        voice.speak(u)
    }

    // MARK: Montre

    var watchPlaces: [PhoneSnapshot.PlaceItem] {
        atlas.places.map { .init(id: $0.id, name: $0.name, latitude: $0.latitude, longitude: $0.longitude, icon: $0.icon.rawValue, tint: $0.tint.rawValue) }
    }
    var watchDestination: PhoneSnapshot.PlaceItem? {
        destination.map { .init(id: $0.place?.id ?? $0.id, name: $0.name, latitude: $0.point.latitude, longitude: $0.point.longitude, icon: $0.place?.icon.rawValue ?? "pin", tint: $0.place?.tint.rawValue ?? "orange") }
    }
}
