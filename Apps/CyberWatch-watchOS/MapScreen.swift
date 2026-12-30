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
    var coordinate: CLLocationCoordinate2D { point.coordinate }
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
                SatelliteButton()
                MapButton("location.fill", "Me localiser") { camera = .userLocation(followsHeading: true, fallback: .automatic); recentering += 1 }
                MapButton("list.bullet", "Mes points") { showsList = true }
            }
            .padding(8)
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
}

/// Bouton posé sur une carte. Une barre d'outils en bas glisserait sous la carte plein écran et ne répondrait pas au doigt.
struct MapButton: View {
    private let symbol: String, label: String, color: Color, action: () -> Void
    init(_ symbol: String, _ label: String, color: Color = CW.green, action: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.color = color; self.action = action }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle()).contentShape(Circle())
                .overlay(Circle().strokeBorder(color.opacity(0.5)))
        }
        .buttonStyle(.plain).foregroundStyle(color).accessibilityLabel(label)
    }
}

/// Bascule plan ou satellite, la même pour la carte et les sorties.
struct SatelliteButton: View {
    @AppStorage("map.satellite") private var satellite = false
    /// La zone regardée part vers un service extérieur : demandé une fois.
    @AppStorage("map.satellite.accepted") private var accepted = false
    @State private var asking = false
    var body: some View {
        MapButton(satellite ? "map" : "globe.europe.africa.fill", satellite ? "Vue plan" : "Vue satellite") {
            if satellite { satellite = false } else if accepted { satellite = true } else { asking = true }
        }
        .alert("Vue satellite", isPresented: $asking) {
            Button("Continuer") { accepted = true; satellite = true }
            Button("Annuler", role: .cancel) {}
        } message: { Text("La zone affichée sera demandée à l'IGN (France) ou à EOX (ailleurs). Rien d'autre n'est envoyé.") }
    }
}

/// Photo aérienne : le doigt déplace, la couronne zoome.
struct AerialMap: View {
    /// Ce qu'une sortie ajoute à la photo : son tracé, l'itinéraire, le départ et l'arrivée. Elle donne aussi sa position, sans second GPS.
    struct Trip { var here: GeoPoint?; var lines: [[GeoPoint]]; var route: [GeoPoint]; var start: GeoPoint?; var target: GeoPoint? }
    struct Photo { let image: UIImage, view: AerialView, size: CGSize, credit: String }
    struct Request: Hashable { let latitude: Double, longitude: Double, zoom: Double, width: Double, height: Double }

    let places: [DashboardSnapshot.PlaceItem]
    /// Change à chaque appui sur « Me localiser ».
    let recentering: Int
    let trip: Trip?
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
    private var here: GeoPoint? { trip == nil ? gps.here : trip?.here }

    init(places: [DashboardSnapshot.PlaceItem], recentering: Int, trip: Trip? = nil) { self.places = places; self.recentering = recentering; self.trip = trip }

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
                    if let trip {
                        path([trip.route], v, g.size).stroke(.blue, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        // Un bord sombre garde le tracé lisible sur les toits clairs.
                        path(trip.lines, v, g.size).stroke(.black.opacity(0.6), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        path(trip.lines, v, g.size).stroke(CW.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        if let s = trip.start { flag("figure.walk.departure", CW.green, "Départ", v.offset(of: s)) }
                        if let t = trip.target { flag("flag.checkered", CW.red, "Arrivée", v.offset(of: t)) }
                    }
                    ForEach(places) { p in
                        let o = v.offset(of: p.point)
                        if abs(o.x) < g.size.width, abs(o.y) < g.size.height { flag(p.symbol, p.color, p.name, o) }
                    }
                    if let here {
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
        .onAppear {
            hasCrown = true
            if trip == nil { gps.start() } else if let here { center = here }
        }
        .onDisappear { gps.stop() }
        .onChange(of: here) { _, here in
            guard follows, let here else { return }
            // Un pas ne vaut pas une nouvelle photo : la vue ne bouge que si le point s'éloigne du centre.
            if let c = center {
                let o = AerialView(center: c, zoom: zoom).offset(of: here)
                guard hypot(o.x, o.y) > 45 else { return }
            }
            center = here
        }
        .onChange(of: recentering) { follows = true; if let here { center = here } }
    }

    private func flag(_ symbol: String, _ color: Color, _ name: String, _ o: (x: Double, y: Double)) -> some View {
        Image(systemName: symbol).font(.system(size: 11)).padding(4).background(color, in: Circle()).foregroundStyle(.black)
            .offset(x: o.x + drag.width, y: o.y + drag.height).accessibilityLabel(name)
    }
    private func path(_ lines: [[GeoPoint]], _ v: AerialView, _ size: CGSize) -> Path {
        Path { p in
            for l in lines where l.count > 1 {
                p.addLines(l.map { let o = v.offset(of: $0); return CGPoint(x: size.width / 2 + o.x + drag.width, y: size.height / 2 + o.y + drag.height) })
            }
        }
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
            NavigationLink { OutingScreen(target: .init(name: name, point: target)) } label: { Label("Itinéraire", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }.font(.caption)
        }
        .navigationTitle(name).onAppear { gps.start(); compass.start(geographic: true) }.onDisappear { gps.stop(); compass.stop() }
    }
}
