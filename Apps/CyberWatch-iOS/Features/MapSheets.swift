import Atlas
import CyberDesign
import MapKit
import SensorKit
import SwiftUI

/// Fiche d'un lieu, d'un point enregistré ou d'une découverte.
struct SpotSheet: View {
    @Environment(AppModel.self) private var app
    let spot: MapSpot
    @State private var scene: MKLookAroundScene?
    @State private var text: String?
    @State private var sent = false
    var body: some View {
        let m = app.map
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        if let d = spot.detail { Text(d).font(.subheadline).foregroundStyle(CW.secondary) }
                        if let l = m.here { Label("\(Measure.distance(GeoPoint(l.coordinate).distance(to: spot.point))) à vol d'oiseau", systemImage: "arrow.up.right").font(.caption) }
                    }.cyberRow()
                    Button("Itinéraire", systemImage: "arrow.triangle.turn.up.right.diamond.fill") { Task { await m.go(to: spot) } }.cyberRow()
                    if let p = spot.place {
                        Button("Modifier", systemImage: "pencil") { m.sheet = .edit(p, isNew: false) }.cyberRow()
                        Button("Déplacer sur la carte", systemImage: "hand.draw") { m.beginPlacing(p) }.cyberRow()
                    } else {
                        Button("Enregistrer dans mes points", systemImage: "star") { m.sheet = .edit(Place(name: spot.name, note: spot.discovery?.detail ?? "", point: spot.point, icon: .star), isNew: true) }.cyberRow()
                    }
                    Button(sent ? "Envoyé à la montre" : "Guider avec la montre", systemImage: sent ? "checkmark" : "applewatch") { m.sendToWatch(spot); sent = true }.disabled(sent).cyberRow()
                }
                if let scene { Section("Vue de la rue") { LookAroundPreview(initialScene: scene).frame(height: 180).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) } }
                if let d = spot.discovery {
                    Section {
                        if let i = d.image { AsyncImage(url: i) { $0.resizable().scaledToFill() } placeholder: { ProgressView().frame(maxWidth: .infinity) }.frame(height: 190).clipped().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                        if let text { Text(text).font(.callout).cyberRow() }
                        Link("Lire l'article", destination: d.page).cyberRow()
                    } header: { Text("À savoir") } footer: { Text("Texte : Wikipédia, licence CC BY-SA. Crédits des images sur la page de l'article.") }
                }
                if let i = spot.item, i.phoneNumber != nil || i.url != nil {
                    Section("Contact") {
                        if let t = i.phoneNumber, let u = URL(string: "tel:" + t.filter { $0.isNumber || $0 == "+" }) { Link(t, destination: u).cyberRow() }
                        if let u = i.url, ["http", "https"].contains(u.scheme) { Link(u.host() ?? "Site web", destination: u).cyberRow() }
                    }
                }
                Section {
                    LabeledContent("Coordonnées", value: String(format: "%.5f, %.5f", spot.point.latitude, spot.point.longitude)).font(.caption.monospaced()).textSelection(.enabled).cyberRow()
                    Button("Ouvrir dans Plans", systemImage: "arrow.up.forward.app") { spot.mapItem.openInMaps() }.cyberRow()
                    if let p = spot.place { Button("Supprimer ce point", systemImage: "trash", role: .destructive) { m.delete(p); m.sheet = nil }.foregroundStyle(CW.red).cyberRow() }
                }
            }
            .scrollContentBackground(.hidden).background(CW.background)
            .navigationTitle(spot.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fermer") { m.sheet = nil } }
        }
        .task {
            if let d = spot.discovery { text = await m.summary(of: d) }
        }
        .task { scene = try? await MKLookAroundSceneRequest(coordinate: spot.point.coordinate).scene }
    }
}

struct PlaceEditor: View {
    @Environment(AppModel.self) private var app
    @State var place: Place
    let isNew: Bool
    var body: some View {
        let m = app.map
        NavigationStack {
            Form {
                Section {
                    TextField("Nom du point", text: $place.name).cyberRow()
                    TextField("Note (facultative)", text: $place.note, axis: .vertical).lineLimit(1...5).cyberRow()
                }
                Section("Icône") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                        ForEach(Place.Icon.allCases) { i in
                            Button { place.icon = i } label: {
                                Image(systemName: i.symbol).font(.title3).frame(width: 44, height: 44).foregroundStyle(place.icon == i ? .white : CW.secondary)
                                    .background(place.icon == i ? place.tint.color : CW.surface, in: .circle)
                            }.buttonStyle(.plain).accessibilityLabel(i.title).accessibilityAddTraits(place.icon == i ? .isSelected : [])
                        }
                    }.listRowBackground(Color.clear)
                }
                Section("Couleur") {
                    HStack {
                        ForEach(Place.Tint.allCases) { t in
                            Button { place.tint = t } label: {
                                Circle().fill(t.color).frame(width: 34, height: 34).overlay { if place.tint == t { Image(systemName: "checkmark").bold().foregroundStyle(.black) } }.frame(maxWidth: .infinity)
                            }.buttonStyle(.plain).accessibilityLabel(t.title).accessibilityAddTraits(place.tint == t ? .isSelected : [])
                        }
                    }.listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden).background(CW.background)
            .navigationTitle(isNew ? "Nouveau point" : "Modifier").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { m.sheet = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { m.store(place); m.sheet = nil } }
            }
        }
    }
}

struct PlacesSheet: View {
    @Environment(AppModel.self) private var app
    @State private var export: ExportFile?
    var body: some View {
        let m = app.map
        NavigationStack {
            List {
                if m.isReadOnly { Label("Vos points n'ont pas pu être lus. Le fichier est intact et ne sera pas modifié.", systemImage: "exclamationmark.triangle").foregroundStyle(CW.orange).cyberRow() }
                Section("Mes points") {
                    if m.atlas.places.isEmpty { Text("Touchez + sur la carte pour en ajouter un.").foregroundStyle(CW.secondary).cyberRow() }
                    ForEach(m.atlas.places) { p in
                        Button { m.show(MapSpot(p)) } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(p.name).foregroundStyle(.white)
                                    if let l = m.here { Text(Measure.distance(GeoPoint(l.coordinate).distance(to: p.point))).font(.caption).foregroundStyle(CW.secondary) }
                                }
                            } icon: { Image(systemName: p.icon.symbol).foregroundStyle(p.tint.color) }
                        }.cyberRow().swipeActions { Button("Supprimer", systemImage: "trash", role: .destructive) { m.delete(p) } }
                    }
                }
                if !m.atlas.tracks.isEmpty {
                    Section("Mes trajets") {
                        ForEach(m.atlas.tracks) { t in
                            Button { m.show(t) } label: {
                                VStack(alignment: .leading) {
                                    Text(t.name).foregroundStyle(.white)
                                    Text("\(Measure.distance(t.distance)) · \(Measure.duration(t.activeDuration)) · +\(Int(t.ascent)) m").font(.caption).foregroundStyle(CW.secondary)
                                    // À quelques mètres près : une idée de la taille, pas une limite de propriété.
                                    if let a = t.enclosedText { Text("Terrain entouré : \(a)").font(.caption).foregroundStyle(CW.green) }
                                }
                            }.cyberRow().swipeActions { Button("Supprimer", systemImage: "trash", role: .destructive) { m.delete(t) } }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(CW.background)
            .navigationTitle("Mes points").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Exporter en GPX", systemImage: "square.and.arrow.up") { export = m.export() }.disabled(m.atlas.places.isEmpty && m.atlas.tracks.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { m.sheet = nil } }
            }
            .sheet(item: $export) { ShareSheet(file: $0) }
        }
    }
}

struct DiscoveriesSheet: View {
    @Environment(AppModel.self) private var app
    @State private var kind: Discovery.Kind?
    var body: some View {
        let m = app.map, kinds = Discovery.Kind.allCases.filter { k in m.discoveries.contains { $0.kind == k } }
        NavigationStack {
            List {
                Section {
                    ForEach(m.discoveries.filter { kind == nil || $0.kind == kind }) { d in
                        Button { m.show(MapSpot(d)) } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: d.image) { $0.resizable().scaledToFill() } placeholder: { Image(systemName: d.kind.symbol).foregroundStyle(.purple) }
                                    .frame(width: 72, height: 56).clipShape(.rect(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.title).font(.subheadline.bold()).foregroundStyle(.white)
                                    if let t = d.detail { Text(t).font(.caption).foregroundStyle(CW.secondary).lineLimit(2) }
                                }
                            }
                        }.cyberRow()
                    }
                } footer: { Text("Source : Wikipédia. Les plus cités d'abord. Les horaires et l'accès au public sont à vérifier.") }
            }
            .scrollContentBackground(.hidden).background(CW.background)
            .navigationTitle("À découvrir").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Filtrer", systemImage: "line.3.horizontal.decrease.circle") {
                        Picker("Type", selection: $kind) {
                            Text("Tout").tag(Discovery.Kind?.none)
                            ForEach(kinds) { Label($0.title, systemImage: $0.symbol).tag(Discovery.Kind?.some($0)) }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { m.sheet = nil } }
            }
        }
    }
}

struct ResultsSheet: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let m = app.map
        NavigationStack {
            List(m.results) { s in
                Button { m.show(s) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).font(.subheadline.bold()).foregroundStyle(.white)
                        if let d = s.detail { Text(d).font(.caption).foregroundStyle(CW.secondary).lineLimit(2) }
                    }
                }.cyberRow()
            }
            .scrollContentBackground(.hidden).background(CW.background)
            .navigationTitle(m.resultsTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fermer") { m.sheet = nil } }
        }
    }
}
