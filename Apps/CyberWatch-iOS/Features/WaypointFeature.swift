import CoreLocation
import CyberDesign
import MapKit
import SensorKit
import Survey
import SwiftUI

@Observable
final class WaypointModel {
    struct Mark: Codable { let point: GeoPoint, date: Date }
    private(set) var mark: Mark? = UserDefaults.standard.data(forKey: "waypoint").flatMap { try? JSONDecoder().decode(Mark.self, from: $0) }
    private(set) var here: GeoPoint?
    private(set) var accuracy = 0.0
    private(set) var problem: String?
    /// La personne a demandé à marquer : le premier point assez précis sera gardé.
    private(set) var isMarking = false
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        problem = nil
        manager.requestWhenInUseAuthorization()
        task = Task { [weak self] in
            do {
                let began = Date()
                for try await u in CLLocationUpdate.liveUpdates() {
                    guard let self, !Task.isCancelled else { return }
                    if u.authorizationDenied { problem = "Localisation refusée. Autorisez-la dans Réglages › CYBER WATCH."; isMarking = false }
                    guard let l = u.location, l.horizontalAccuracy >= 0, l.timestamp > began.addingTimeInterval(-5) else { continue }
                    problem = nil
                    here = GeoPoint(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude); accuracy = l.horizontalAccuracy
                    if isMarking, accuracy <= 12 || Date().timeIntervalSince(began) > 15 { save() }
                }
            } catch { self?.problem = error.localizedDescription }
        }
    }
    func ask() { isMarking = true; start(); if here != nil, accuracy <= 12 { save() } }
    private func save() {
        guard let here else { return }
        isMarking = false
        mark = Mark(point: here, date: Date())
        UserDefaults.standard.set(try? JSONEncoder().encode(mark), forKey: "waypoint")
    }
    func forget() { mark = nil; UserDefaults.standard.removeObject(forKey: "waypoint") }
    func stop() { task?.cancel(); task = nil; isMarking = false }
}

struct WaypointView: View {
    @State private var model = WaypointModel()
    @State private var compass = CompassModel()
    @State private var isForgetting = false
    private func length(_ m: Double) -> String { m < 1000 ? "\(Units.number(m, 0)) m" : "\(Units.number(m / 1000, 2)) km" }
    var body: some View {
        InstrumentPage(title: "Retour au point") {
            if let m = model.mark {
                if let here = model.here { way(here, m.point) } else if model.problem == nil { ProgressView("Recherche de votre position…").padding(40) }
                let spot = CLLocationCoordinate2D(latitude: m.point.latitude, longitude: m.point.longitude)
                Map { Marker("Votre point", systemImage: "mappin", coordinate: spot); UserAnnotation() }.frame(height: 240).clipShape(.rect(cornerRadius: 18))
                VStack(spacing: 10) {
                    LabeledContent("Marqué", value: m.date.formatted(.relative(presentation: .named)))
                    if model.here != nil { LabeledContent("Précision du GPS", value: "± \(Int(model.accuracy)) m") }
                }.card()
                Button("Oublier ce point", systemImage: "trash", role: .destructive) { isForgetting = true }.buttonStyle(.bordered).controlSize(.large)
            } else {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 72)).foregroundStyle(CW.tint).padding(30).accessibilityHidden(true)
                Button { model.ask() } label: { HStack { if model.isMarking { ProgressView() }; Text(model.isMarking ? "Recherche d'une position précise…" : "Marquer ici") }.frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.isMarking)
            }
            if let p = model.problem { Label(p, systemImage: "location.slash").font(.footnote).foregroundStyle(CW.orange) }
            Note("Voiture, tente, entrée du parc : la flèche vous y ramène en ligne droite. La position reste sur cet iPhone. En intérieur, le GPS est imprécis.")
        }
        .sensoryFeedback(.success, trigger: model.mark?.date) { $0 == nil && $1 != nil }
        .confirmationDialog("Oublier ce point ?", isPresented: $isForgetting, titleVisibility: .visible) { Button("Oublier", role: .destructive) { model.forget() } }
        // La position n'est demandée que pour s'en servir.
        .onAppear { if model.mark != nil { model.start() }; compass.start() }
        .onDisappear { model.stop(); compass.stop() }
        // Une fois la position autorisée, la boussole connaît le nord des cartes.
        .onChange(of: model.here == nil) { compass.stop(); compass.start() }
    }
    @ViewBuilder private func way(_ here: GeoPoint, _ there: GeoPoint) -> some View {
        let d = here.distance(to: there), b = here.bearing(to: there)
        VStack(spacing: 12) {
            // Sans nord géographique, une flèche enverrait dans une mauvaise direction.
            if let h = compass.heading, compass.declination != nil { Image(systemName: "location.north.fill").font(.system(size: 110)).foregroundStyle(CW.tint).rotationEffect(.degrees(b - h)).accessibilityLabel("Vers \(GeoPoint.cardinal(b))") }
            else { Text("Vers \(GeoPoint.cardinal(b)), \(Int(b))°").font(.title2.bold()); Text("Boussole pas encore prête").font(.footnote).foregroundStyle(CW.secondary) }
            Reading(value: length(d), detail: d <= max(model.accuracy, 5) ? "Vous y êtes, à la précision du GPS" : "en ligne droite")
        }.padding(.vertical, 12)
    }
}
