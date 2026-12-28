import Atlas
import CoreLocation
import CyberCore
import CyberDesign
import MapKit
import SensorKit
import SwiftUI
import UIKit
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
    /// La zone regardée part vers un service extérieur : demandé une fois.
    @AppStorage("map.satellite.accepted") private var accepted = false
    @State private var asking = false
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var recentering = 0
    @State private var showsList = false
    @State private var location = CLLocationManager()
    var body: some View {
        let s = model.snapshot
        Group {
            // MapKit ignore la vue satellite sur la montre : elle vient d'un service de photos aériennes.
            if satellite { AerialMap(places: (s.places ?? []) + (s.destination.map { [$0] } ?? []), recentering: recentering) }
            else {
                Map(position: $camera) {
                    UserAnnotation()
                    ForEach(s.places ?? []) { p in Marker(p.name, systemImage: p.symbol, coordinate: p.coordinate).tint(p.color) }
                    if let d = s.destination { Marker(d.name, systemImage: "flag.checkered", coordinate: d.coordinate).tint(CW.red) }
                }
                .mapStyle(.standard(elevation: .flat))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: 6) {
                mapButton(satellite ? "map" : "globe.europe.africa.fill", satellite ? "Vue plan" : "Vue satellite") {
                    if satellite { satellite = false } else if accepted { satellite = true } else { asking = true }
                }
                mapButton("location.fill", "Me localiser") { camera = .userLocation(followsHeading: true, fallback: .automatic); recentering += 1 }
                mapButton("list.bullet", "Mes points") { showsList = true }
            }
            .padding(8)
        }
        .alert("Vue satellite", isPresented: $asking) {
            Button("Continuer") { accepted = true; satellite = true }
            Button("Annuler", role: .cancel) {}
        } message: { Text("La zone affichée sera demandée à l'IGN (France) ou à EOX (ailleurs). Rien d'autre n'est envoyé.") }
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
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle()).contentShape(Circle())
                .overlay(Circle().strokeBorder(CW.green.opacity(0.5)))
        }
        .buttonStyle(.plain).foregroundStyle(CW.green).accessibilityLabel(label)
    }
}

/// Photo aérienne : le doigt déplace, la couronne zoome.
private struct AerialMap: View {
    struct Photo { let image: UIImage, view: AerialView, size: CGSize, credit: String }
    struct Request: Hashable { let latitude: Double, longitude: Double, zoom: Double, width: Double, height: Double }

    let places: [DashboardSnapshot.PlaceItem]
    /// Change à chaque appui sur « Me localiser ».
    let recentering: Int
    @Environment(\.displayScale) private var scale
    @State private var gps = WaypointTool()
    @State private var center: GeoPoint?
    /// Vrai tant que le doigt n'a pas déplacé la vue.
    @State private var follows = true
    @State private var zoom = 17.0
    @State private var photo: Photo?
    @State private var problem: String?
    @State private var isLoading = false
    @GestureState private var drag = CGSize.zero
    @FocusState private var hasCrown: Bool
    private static let http = SecureHTTPClient()

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                if let center {
                    let v = AerialView(center: center, zoom: zoom)
                    if let photo {
                        // La photo connue suit le doigt et la couronne en attendant la suivante.
                        let k = photo.view.unitsPerPoint / v.unitsPerPoint, o = v.offset(of: photo.view.center)
                        Image(uiImage: photo.image).resizable().frame(width: photo.size.width * k, height: photo.size.height * k)
                            .offset(x: o.x + drag.width, y: o.y + drag.height)
                            .accessibilityLabel("Photo aérienne").accessibilityValue(photo.credit)
                    }
                    ForEach(places) { p in
                        let o = v.offset(of: p.point)
                        if abs(o.x) < g.size.width, abs(o.y) < g.size.height {
                            Image(systemName: p.symbol).font(.system(size: 11)).padding(4).background(p.color, in: Circle()).foregroundStyle(.black)
                                .offset(x: o.x + drag.width, y: o.y + drag.height).accessibilityLabel(p.name)
                        }
                    }
                    if let here = gps.here {
                        let o = v.offset(of: here)
                        Circle().fill(.blue).frame(width: 12, height: 12).overlay(Circle().stroke(.white, lineWidth: 2))
                            .offset(x: o.x + drag.width, y: o.y + drag.height).accessibilityLabel("Ma position")
                    }
                } else { VStack { ProgressView(); Text(gps.status).font(.caption2).foregroundStyle(CW.secondary) } }
            }
            .frame(width: g.size.width, height: g.size.height).clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6).updating($drag) { v, s, _ in s = v.translation }.onEnded { v in
                guard let c = center else { return }
                follows = false
                center = AerialView(center: c, zoom: zoom).dragged(x: v.translation.width, y: v.translation.height).center
            })
            .task(id: center.map { Request(latitude: $0.latitude, longitude: $0.longitude, zoom: zoom, width: g.size.width, height: g.size.height) }) { await load(g.size) }
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 2) {
                if isLoading { ProgressView().controlSize(.small).frame(width: 20, height: 20) }
                if let problem { Text(problem).foregroundStyle(CW.orange) }
                if let photo { Text(photo.credit) }
            }
            .font(.system(size: 9)).shadow(color: .black, radius: 2).frame(maxWidth: 110, alignment: .leading).padding(8).allowsHitTesting(false)
        }
        .focusable().focused($hasCrown)
        .digitalCrownRotation($zoom, from: AerialView.zooms.lowerBound, through: AerialView.zooms.upperBound, by: 0.25, sensitivity: .medium)
        .onAppear { gps.start(); hasCrown = true }
        .onDisappear { gps.stop() }
        .onChange(of: gps.here) { _, here in
            guard follows, let here else { return }
            // Un pas ne vaut pas une nouvelle photo : la vue ne bouge que si le point s'éloigne du centre.
            if let c = center {
                let o = AerialView(center: c, zoom: zoom).offset(of: here)
                guard hypot(o.x, o.y) > 45 else { return }
            }
            center = here
        }
        .onChange(of: recentering) { follows = true; if let here = gps.here { center = here } }
    }

    private func load(_ size: CGSize) async {
        guard let center, size.width > 0, size.height > 0 else { return }
        // Attend que le doigt et la couronne se posent : une photo par geste.
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        let v = AerialView(center: center, zoom: zoom)
        isLoading = true
        do {
            let r = try await v.photo(width: size.width, height: size.height, scale: min(scale, 2), http: Self.http)
            guard !Task.isCancelled else { return }
            if let image = UIImage(data: r.data) { photo = Photo(image: image, view: v, size: size, credit: r.source.credit); problem = nil }
            else { problem = "Photo illisible." }
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        isLoading = false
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
