import Atlas
import CoreLocation
import CyberDesign
import MapKit
import SensorKit
import SwiftUI
import WatchBridge

private extension DashboardSnapshot.PlaceItem {
    var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    // Une valeur inconnue vient d'une app iPhone plus récente : repère vert.
    var symbol: String { (Place.Icon(rawValue: icon) ?? .pin).symbol }
    var color: Color {
        switch Place.Tint(rawValue: tint) ?? .green { case .green: CW.green; case .blue: .blue; case .purple: .purple; case .yellow: .yellow; case .orange: CW.orange; case .red: CW.red }
    }
}

struct MapScreen: View {
    @Environment(WatchModel.self) private var model
    @AppStorage("map.satellite") private var satellite = false
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var showsList = false
    @State private var location = CLLocationManager()
    var body: some View {
        let s = model.snapshot
        Map(position: $camera) {
            UserAnnotation()
            ForEach(s.places ?? []) { p in Marker(p.name, systemImage: p.symbol, coordinate: p.coordinate).tint(p.color) }
            if let d = s.destination { Marker(d.name, systemImage: "flag.checkered", coordinate: d.coordinate).tint(CW.red) }
        }
        .mapStyle(satellite ? .hybrid(elevation: .flat) : .standard(elevation: .flat))
        // Les boutons sont HORS de la carte : posés dessus (overlay ou barre d'outils), watchOS laisse la carte capter l'appui et ils ne répondent pas.
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 16) {
                mapButton(satellite ? "map" : "globe.europe.africa.fill", "Changer la vue") { satellite.toggle() }
                mapButton("location.fill", "Me localiser") { camera = .userLocation(followsHeading: true, fallback: .automatic) }
                mapButton("list.bullet", "Mes points") { showsList = true }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            .background(.ultraThinMaterial)
        }
        .navigationTitle("Carte")
        .onAppear { location.requestWhenInUseAuthorization() }
        .sheet(isPresented: $showsList) {
            NavigationStack {
                List {
                    if let d = s.destination { Section("Destination") { row(d, "flag.checkered") } }
                    Section("Mes points") {
                        if (s.places ?? []).isEmpty { Text("Ajoutez des points sur la carte de l'iPhone.").font(.caption).foregroundStyle(CW.secondary) }
                        ForEach(s.places ?? []) { row($0, $0.symbol) }
                    }
                }.navigationTitle("Aller à")
            }
        }
    }
    private func row(_ p: DashboardSnapshot.PlaceItem, _ symbol: String) -> some View {
        NavigationLink { GuideScreen(name: p.name, target: p.point) } label: { Label(p.name, systemImage: symbol).foregroundStyle(p.color) }
    }
    private func mapButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(CW.green.opacity(0.5)))
        }
        .buttonStyle(.plain).foregroundStyle(CW.green).accessibilityLabel(label)
    }
}

/// Flèche et distance vers un point, à vol d'oiseau.
struct GuideScreen: View {
    let name: String, target: GeoPoint
    @State private var gps = WaypointTool()
    @State private var compass = CompassTool()
    var body: some View {
        VStack(spacing: 6) {
            if let here = gps.here {
                let d = here.distance(to: target)
                BearingArrow(bearing: here.bearing(to: target), compass: compass, size: 64)
                Text(Measure.distance(d)).font(.title2.bold())
                Text(d <= max(gps.accuracy, 10) ? "Vous y êtes" : "à vol d'oiseau").font(.caption2).foregroundStyle(CW.secondary)
            } else { ProgressView() }
            Text(gps.status).font(.caption2).foregroundStyle(gps.here == nil ? CW.orange : CW.secondary)
        }
        .navigationTitle(name).onAppear { gps.start(); compass.start(geographic: true) }.onDisappear { gps.stop(); compass.stop() }
    }
}
