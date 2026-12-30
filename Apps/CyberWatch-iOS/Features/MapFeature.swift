import Atlas
import CyberDesign
import MapKit
import SensorKit
import SwiftUI

struct MapView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("map.look") private var look = MapLook.plan
    @AppStorage("map.relief") private var relief = true
    @AppStorage("map.traffic") private var traffic = false
    @AppStorage("map.pois") private var showsPOI = true
    @AppStorage("map.mine") private var showsMine = true
    @AppStorage("map.wikipedia") private var acceptsWikipedia = false
    @State private var query = ""
    @State private var feature: MapFeature?
    @State private var asksWikipedia = false

    private var style: MapStyle {
        let e: MapStyle.Elevation = relief ? .realistic : .flat, poi: PointOfInterestCategories = showsPOI ? .all : .excludingAll
        return switch look {
        case .plan: .standard(elevation: e, pointsOfInterest: poi, showsTraffic: traffic)
        case .hybrid: .hybrid(elevation: e, pointsOfInterest: poi, showsTraffic: traffic)
        case .satellite: .imagery(elevation: e)
        }
    }

    var body: some View {
        @Bindable var m = app.map
        MapReader { proxy in
            Map(position: $m.camera, selection: $feature) {
                UserAnnotation()
                if showsMine {
                    ForEach(m.atlas.places) { p in
                        Annotation(p.name, coordinate: p.point.coordinate, anchor: .bottom) {
                            pin(p.icon.symbol, p.tint.color, label: p.name) { m.show(MapSpot(p)) }
                        }
                    }
                }
                ForEach(m.discoveries) { d in
                    Annotation(d.title, coordinate: d.point.coordinate, anchor: .bottom) {
                        pin(d.kind.symbol, .purple, label: d.title) { m.show(MapSpot(d)) }
                    }
                }
                ForEach(m.results) { s in
                    Annotation(s.name, coordinate: s.point.coordinate, anchor: .bottom) {
                        pin("mappin", CW.orange, label: s.name) { m.show(s) }
                    }
                }
                if let d = m.destination { Marker(d.name, systemImage: "flag.checkered", coordinate: d.point.coordinate).tint(CW.red) }
                ForEach(Array(m.routes.enumerated()).filter { !m.isGuiding || $0.offset == m.chosen }, id: \.offset) { i, r in
                    MapPolyline(r.polyline).stroke(i == m.chosen ? Color.blue : Color.gray.opacity(0.7), lineWidth: i == m.chosen ? 7 : 5)
                }
                if let t = m.shown { ForEach(Array(t.lines(limit: 2000).enumerated()), id: \.offset) { _, l in MapPolyline(coordinates: l.map(\.coordinate)).stroke(CW.orange, lineWidth: 5) } }
                if let t = m.track, t.fixes.count > 1 { MapPolyline(coordinates: t.fixes.map(\.point.coordinate)).stroke(CW.orange, lineWidth: 5) }
            }
            .mapStyle(style)
            .mapControls { MapCompass(); MapScaleView(); MapPitchToggle() }
            .onMapCameraChange(frequency: .onEnd) { m.region = $0.region }
            .onTapGesture { at in
                guard m.placing != nil, let c = proxy.convert(at, from: .local) else { return }
                m.drop(at: c)
            }
        }
        .onChange(of: feature) { _, f in
            guard let f else { return }
            feature = nil
            if m.placing == nil { Task { await m.open(f) } }
        }
        .safeAreaInset(edge: .top, spacing: 0) { top }
        .overlay(alignment: .trailing) { if m.placing == nil { buttons } }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        .navigationTitle("Carte").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Ville, adresse, lieu")
        .onSubmit(of: .search) { Task { await m.search(query) } }
        .sheet(item: $m.sheet) { s in
            Group {
                switch s {
                case .spot(let spot): SpotSheet(spot: spot)
                case .edit(let p, let isNew): PlaceEditor(place: p, isNew: isNew)
                case .places: PlacesSheet()
                case .discoveries: DiscoveriesSheet()
                case .results: ResultsSheet()
                }
            }
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .confirmationDialog("Chercher sur Wikipédia ?", isPresented: $asksWikipedia, titleVisibility: .visible) {
            Button("Chercher") { acceptsWikipedia = true; Task { await m.discover() } }
        } message: { Text("Le centre de la carte, arrondi à une centaine de mètres, sera envoyé à Wikipédia pour trouver les lieux remarquables autour.") }
        .onAppear { if m.isAuthorized { m.follow() } }
        .onDisappear { m.pause() }
    }

    private func pin(_ symbol: String, _ color: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(color.gradient, in: .circle).overlay(Circle().stroke(.white, lineWidth: 2)).shadow(radius: 2)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    // MARK: Haut

    @ViewBuilder private var top: some View {
        let m = app.map
        if m.isGuiding {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").font(.title).foregroundStyle(CW.green)
                VStack(alignment: .leading) {
                    if let p = m.position { Text(Measure.distance(p.distanceToNext)).font(.title2.bold()) }
                    Text(m.instruction ?? "Recherche de la position…").font(.subheadline)
                }
                Spacer(minLength: 0)
            }
            .padding().background(.regularMaterial, in: .rect(cornerRadius: 16)).padding(.horizontal, 8)
            .accessibilityElement(children: .combine)
        } else if let p = m.placing {
            HStack {
                Label(p.name.isEmpty ? "Touchez la carte pour poser le point" : "Touchez le nouvel endroit de « \(p.name) »", systemImage: "hand.tap.fill").font(.subheadline)
                Spacer()
                Button("Annuler") { m.placing = nil }
            }
            .padding().background(.regularMaterial, in: .rect(cornerRadius: 16)).padding(.horizontal, 8)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("À découvrir", "sparkles", tint: .purple) { if acceptsWikipedia { Task { await m.discover() } } else { asksWikipedia = true } }
                    ForEach(NearbyKind.allCases) { k in chip(k.title, k.symbol, tint: CW.green) { Task { await m.nearby(k) } } }
                }.padding(.horizontal, 10).padding(.vertical, 6)
            }
        }
    }
    private func chip(_ title: String, _ symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title).foregroundStyle(.white) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
                .font(.subheadline.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8).background(.regularMaterial, in: .capsule)
        }.buttonStyle(.plain).disabled(app.map.isBusy)
    }

    // MARK: Boutons

    private var buttons: some View {
        let m = app.map
        return VStack(spacing: 10) {
            Menu {
                Picker("Vue", selection: $look) { ForEach(MapLook.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } }
                Section("Afficher") {
                    Toggle("Relief et bâtiments 3D", systemImage: "mountain.2", isOn: $relief)
                    Toggle("Circulation", systemImage: "car.2", isOn: $traffic).disabled(look == .satellite)
                    Toggle("Commerces et lieux", systemImage: "building.2", isOn: $showsPOI).disabled(look == .satellite)
                    Toggle("Mes points", systemImage: "mappin.circle", isOn: $showsMine)
                }
            } label: { round("square.3.layers.3d") }.accessibilityLabel("Vue de la carte")
            Button { m.locate() } label: { round("location.fill") }.accessibilityLabel("Me localiser")
            Button { m.beginPlacing() } label: { round("plus") }.accessibilityLabel("Ajouter un point")
            Button { m.sheet = .places } label: { round("list.star") }.accessibilityLabel("Mes points et trajets")
            Button { m.track == nil ? m.startTrack() : m.stopTrack() } label: { round(m.track == nil ? "record.circle" : "stop.circle.fill", m.track == nil ? CW.green : CW.red) }
                .accessibilityLabel(m.track == nil ? "Enregistrer mon trajet" : "Arrêter l'enregistrement")
            if !m.results.isEmpty || !m.discoveries.isEmpty || m.shown != nil { Button { m.clearResults() } label: { round("xmark") }.accessibilityLabel("Effacer les résultats") }
        }.padding(.trailing, 10)
    }
    private func round(_ symbol: String, _ color: Color = CW.green) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(color).frame(width: 46, height: 46).background(.regularMaterial, in: .circle)
    }

    // MARK: Bas

    @ViewBuilder private var bottom: some View {
        let m = app.map
        VStack(spacing: 8) {
            if m.isBusy { ProgressView().padding(10).background(.regularMaterial, in: .capsule) }
            if let t = m.track {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    Label("\(Measure.distance(t.distance)) · \(Measure.duration(c.date.timeIntervalSince(t.fixes.first?.date ?? c.date)))", systemImage: "record.circle").font(.subheadline.monospacedDigit()).foregroundStyle(CW.orange)
                }.padding(10).background(.regularMaterial, in: .capsule)
            }
            if let d = m.destination { RouteCard(destination: d) }
        }.padding(8)
    }
}

/// Choix du trajet, puis suivi pendant le guidage.
private struct RouteCard: View {
    @Environment(AppModel.self) private var app
    let destination: MapSpot
    var body: some View {
        @Bindable var m = app.map
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(m.hasArrived ? "Arrivé : \(destination.name)" : destination.name).font(.headline).lineLimit(1)
                Spacer()
                Button("Fermer", systemImage: "xmark.circle.fill") { m.clearRoute() }.labelStyle(.iconOnly).foregroundStyle(CW.secondary)
            }
            if m.isGuiding {
                HStack {
                    if let p = m.position, let r = m.route {
                        let left = r.expectedTravelTime * p.remaining / max(1, p.remaining + p.along)
                        Text(Measure.distance(p.remaining)).bold()
                        Text("\(Measure.duration(left)) · arrivée \(Date(timeIntervalSinceNow: left).formatted(date: .omitted, time: .shortened))").foregroundStyle(CW.secondary)
                    }
                    Spacer()
                    Button(m.speaks ? "Couper la voix" : "Activer la voix", systemImage: m.speaks ? "speaker.wave.2.fill" : "speaker.slash.fill") { m.speaks.toggle() }.labelStyle(.iconOnly)
                    Button("Arrêter") { m.stopGuiding() }.buttonStyle(.borderedProminent).tint(CW.red)
                }
            } else {
                Picker("Déplacement", selection: $m.mode) { ForEach(TravelMode.allCases) { Image(systemName: $0.symbol).accessibilityLabel($0.title).tag($0) } }.pickerStyle(.segmented)
                ForEach(Array(m.routes.prefix(3).enumerated()), id: \.offset) { i, r in
                    Button { m.chosen = i } label: {
                        HStack {
                            Image(systemName: i == m.chosen ? "largecircle.fill.circle" : "circle").foregroundStyle(i == m.chosen ? CW.green : CW.secondary)
                            Text(Measure.duration(r.expectedTravelTime)).bold()
                            Text(Measure.distance(r.distance) + (r.name.isEmpty ? "" : " · \(r.name)")).foregroundStyle(CW.secondary).lineLimit(1)
                        }.font(.subheadline)
                    }.buttonStyle(.plain)
                }
                HStack {
                    if m.route != nil { Button("Démarrer", systemImage: "location.north.line.fill") { m.startGuiding() }.buttonStyle(.borderedProminent).foregroundStyle(.black) }
                    else { Button("Recalculer", systemImage: "arrow.clockwise") { Task { await m.computeRoutes() } }.buttonStyle(.bordered).disabled(m.isBusy) }
                    Spacer()
                    Menu("Plans", systemImage: "arrow.up.forward.app") {
                        Button("Transports en commun", systemImage: "tram") { openMaps(MKLaunchOptionsDirectionsModeTransit) }
                        Button("À pied", systemImage: "figure.walk") { openMaps(MKLaunchOptionsDirectionsModeWalking) }
                        Button("En voiture", systemImage: "car") { openMaps(MKLaunchOptionsDirectionsModeDriving) }
                    }.buttonStyle(.bordered)
                }
            }
        }
        .padding().background(.regularMaterial, in: .rect(cornerRadius: 18))
    }
    private func openMaps(_ mode: String) { destination.mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode]) }
}
