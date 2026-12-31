import Atlas
import CyberDesign
import MapKit
import SensorKit
import SwiftUI

/// Prépare une sortie, puis la suit sur la carte. L'enregistrement continue si l'on quitte cet écran.
struct OutingScreen: View {
    var target: OutingModel.Target?
    @State private var model = OutingModel.shared
    var body: some View {
        Group {
            if model.outing == nil { OutingStart(model: model, target: target) } else { OutingMap(model: model) }
        }
        .navigationTitle("Sortie").navigationBarTitleDisplayMode(.inline)
        .onAppear { if let target, model.outing != nil, model.target != target { model.go(to: target) } }
    }
}

private struct OutingStart: View {
    let model: OutingModel, target: OutingModel.Target?
    @AppStorage("outing.heart") private var wantsHeart = false
    var body: some View {
        List {
            // Dans la page plutôt qu'en alerte : la montre perd une alerte demandée pendant que « Mesures » se ferme.
            if let m = model.message { Text(m).font(.caption).foregroundStyle(CW.orange).listRowBackground(Color.clear) }
            if let target { Label("Vers \(target.name)", systemImage: "flag.checkered").font(.caption).foregroundStyle(CW.orange).listRowBackground(Color.clear) }
            ForEach(Outing.Activity.allCases) { a in
                Button { model.start(a, heart: wantsHeart, to: target) } label: { Label(a.title, systemImage: a.symbol).foregroundStyle(CW.green) }
            }
            Toggle("Mesurer le cœur", systemImage: "heart.fill", isOn: $wantsHeart).font(.caption)
            Section("Mes sorties") {
                if model.saved.tracks.isEmpty { Text("Elles s'ajouteront aussi à la carte de l'iPhone.").font(.caption2).foregroundStyle(CW.secondary) }
                ForEach(model.saved.tracks) { t in
                    NavigationLink { OutingDetail(track: t) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).font(.caption.bold()).lineLimit(2)
                            Text("\(Measure.odometer(t.distance)) · \(Measure.clock(t.activeDuration))").font(.caption2.monospacedDigit()).foregroundStyle(CW.secondary)
                        }
                    }
                    .swipeActions { Button("Supprimer", systemImage: "trash", role: .destructive) { model.delete(t) } }
                }
            }
        }
        .onDisappear { model.message = nil }
    }
}

private struct TrackLines: MapContent {
    let lines: [[GeoPoint]]
    var body: some MapContent {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
            MapPolyline(coordinates: l.map(\.coordinate)).stroke(CW.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct OutingMap: View {
    let model: OutingModel
    @AppStorage("map.satellite") private var satellite = false
    @State private var camera = MapCameraPosition.userLocation(followsHeading: true, fallback: .automatic)
    @State private var recentering = 0
    @State private var showsStats = false
    var body: some View {
        Group {
            // MapKit ignore la vue satellite sur la montre : le tracé est posé sur la photo aérienne de la carte.
            if satellite {
                AerialMap(places: [], recentering: recentering, trip: .init(here: model.here.map { GeoPoint($0.coordinate) }, lines: model.lines, route: model.route, start: model.lines.first?.first, target: model.target?.point))
            } else {
                Map(position: $camera) {
                    UserAnnotation()
                    if model.route.count > 1 { MapPolyline(coordinates: model.route.map(\.coordinate)).stroke(.blue, lineWidth: 6) }
                    TrackLines(lines: model.lines)
                    if let s = model.lines.first?.first { Marker("Départ", systemImage: "figure.walk.departure", coordinate: s.coordinate).tint(CW.green) }
                    if let t = model.target { Marker(t.name, systemImage: "flag.checkered", coordinate: t.point.coordinate).tint(CW.red) }
                }
                .mapStyle(.standard(elevation: .flat))
            }
        }
        .overlay(alignment: .top) { banner }
        .overlay(alignment: .bottomTrailing) {
            let isPaused = model.outing?.isPaused == true
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    SatelliteButton()
                    MapButton("location.fill", "Me suivre") { camera = .userLocation(followsHeading: true, fallback: .automatic); recentering += 1 }
                }
                GridRow {
                    MapButton(isPaused ? "play.fill" : "pause.fill", isPaused ? "Reprendre" : "Pause", color: isPaused ? CW.green : CW.orange) { model.togglePause() }
                    MapButton("list.bullet", "Mesures") { showsStats = true }
                }
            }.padding(8)
        }
        .sheet(isPresented: $showsStats) { NavigationStack { OutingStats(model: model) } }
        #if DEBUG
        .onAppear {
            guard let demo = UserDefaults.standard.string(forKey: "cwDemo"), demo != "aucune" else { return }
            camera = .automatic
            showsStats = demo == "mesures"
        }
        #endif
    }
    private var banner: some View {
        TimelineView(.periodic(from: .now, by: 1)) { c in
            VStack(spacing: 0) {
                if let o = model.outing {
                    HStack {
                        Text(Measure.odometer(o.track.distance)).foregroundStyle(CW.orange)
                        Spacer(minLength: 4)
                        Text(o.isPaused ? "PAUSE" : Measure.clock(o.elapsed(at: c.date))).foregroundStyle(o.isPaused ? CW.orange : .white)
                    }.font(.system(.body, design: .rounded).monospacedDigit().bold())
                }
                // Sans position, le dire passe avant l'itinéraire.
                if let text = model.here == nil ? model.status : model.instruction { Text(text).font(.caption2).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.75), in: .rect(cornerRadius: 12))
            .padding(.horizontal, 6)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct OutingStats: View {
    let model: OutingModel
    @Environment(\.dismiss) private var dismiss
    @State private var asksToFinish = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { c in
            List {
                if let o = model.outing {
                    VStack(spacing: 0) {
                        Text(Measure.odometer(o.track.distance)).font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(CW.orange)
                        Text(Measure.clock(o.elapsed(at: c.date))).font(.system(.title3, design: .rounded).bold())
                    }.monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).frame(maxWidth: .infinity).listRowBackground(Color.clear)
                    let elapsed = o.elapsed(at: c.date)
                    row(o.activity == .bike ? "Vitesse" : "Allure", o.activity.rate(model.speed(at: c.date)))
                    row("Moyenne", o.activity.rate(elapsed > 0 ? o.track.distance / elapsed : 0))
                    row("Dénivelé +", "\(Int(o.track.ascent)) m")
                    if let l = model.here, l.verticalAccuracy > 0 { row("Altitude", "\(Int(l.altitude)) m") }
                    if model.heart.isOn {
                        if model.heart.isMeasuring { row("Cœur", model.heart.stats.isLive(at: c.date) ? "\(Int(model.heart.stats.samples.last?.bpm ?? 0)) bpm" : "—") }
                        else { Text(model.heart.status).font(.caption2).foregroundStyle(CW.orange) }
                    }
                    Text(model.status).font(.caption2).foregroundStyle(model.status.hasPrefix("Actif") ? CW.green : CW.orange)
                    Section {
                        if let t = model.target { Button("Arrêter le guidage vers \(t.name)", systemImage: "xmark") { model.forgetTarget() } }
                        else if let s = o.track.fixes.first { Button("Retour au départ", systemImage: "arrow.uturn.backward") { model.go(to: .init(name: "Départ", point: s.point)); dismiss() } }
                        Button("Terminer", systemImage: "stop.fill") { asksToFinish = true }.foregroundStyle(CW.red)
                    }
                    if !o.laps.isEmpty { Section("Kilomètres") { ForEach(o.laps.reversed(), id: \.number) { row("\($0.number)", Measure.clock($0.duration)) } } }
                }
            }
        }
        .navigationTitle("Mesures")
        .confirmationDialog("Terminer la sortie ?", isPresented: $asksToFinish, titleVisibility: .visible) {
            Button("Terminer", role: .destructive) { dismiss(); model.finish() }
        }
    }
    private func row(_ title: String, _ value: String) -> some View { LabeledContent(title) { Text(value).monospacedDigit().bold() }.font(.caption) }
}

struct OutingDetail: View {
    let track: Track
    @State private var model = OutingModel.shared
    var body: some View {
        List {
            Map(interactionModes: []) { TrackLines(lines: track.lines()) }
                .frame(height: 120).clipShape(.rect(cornerRadius: 12)).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .accessibilityLabel("Tracé de la sortie")
            row("Distance", Measure.odometer(track.distance))
            row("Durée", Measure.clock(track.activeDuration))
            row("Allure", Measure.pace(track.averageSpeed))
            row("Vitesse", Measure.speed(track.averageSpeed))
            row("Dénivelé +", "\(Int(track.ascent)) m")
            if let a = track.enclosedText { row("Terrain entouré", a) }
            Label(model.isWaiting(track) ? "En attente de l'iPhone" : "Remise à l'iPhone", systemImage: model.isWaiting(track) ? "iphone.slash" : "iphone").font(.caption2).foregroundStyle(CW.secondary)
        }
        .navigationTitle(track.name).navigationBarTitleDisplayMode(.inline)
    }
    private func row(_ title: String, _ value: String) -> some View { LabeledContent(title) { Text(value).monospacedDigit().bold() }.font(.caption) }
}
