import CyberDesign
import Survey
import SwiftUI

/// Scan d'un objet seul, sans murs autour.
extension Capture { nonisolated var isObject: Bool { voxel < 0.008 } }

/// Accueil : quatre portes d'entrée, et les derniers travaux.
struct HomeView: View {
    private enum Room: Hashable { case plans, scans, objects, measures }
    @Environment(AppModel.self) private var app
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        let s = app.survey, scans = s.captures.filter { !$0.isObject }, things = s.captures.filter(\.isObject), furniture = s.buildings.reduce(0) { $0 + $1.plan.items.count }
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if s.draft != nil { resume }
                LazyVGrid(columns: columns, spacing: 14) {
                    tile(.plans, "Mes plans", s.buildings.isEmpty ? "Aucun pour l'instant" : Units.squareMetres(s.buildings.reduce(0) { $0 + $1.plan.area }), s.buildings.count, "house.lodge") {
                        if let b = s.buildings.first { PlanPicture(id: b.id, plan: b.plan) }
                    }
                    tile(.scans, "Mes scans 3D", scans.isEmpty ? "Aucun pour l'instant" : "Dernier : " + scans[0].createdAt.formatted(.dateTime.day().month()), scans.count, "cube.transparent") {
                        if let c = scans.first { Photo(url: s.archive.thumbnail(c.id)) }
                    }
                    tile(.objects, "Mes objets", things.isEmpty && furniture == 0 ? "Aucun pour l'instant" : counted(things.count, furniture), things.count + furniture, "shippingbox") {
                        if let c = things.first { Photo(url: s.archive.thumbnail(c.id)) }
                    }
                    tile(.measures, "Mes mesures", s.measures.first.map { "\($0.name) : \($0.measure.text)" } ?? "Aucune pour l'instant", s.measures.count, "ruler") { EmptyView() }
                }
                recent
                Button { app.page = .scanner } label: { Label("Nouveau scan", systemImage: "viewfinder").fontWeight(.semibold).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large)
            }.padding()
        }
        .background(CW.background).navigationTitle("Accueil")
        .toolbar { NavigationLink { SettingsView() } label: { Label("Réglages", systemImage: "gearshape") } }
        .navigationDestination(for: Room.self) { r in
            switch r {
            case .plans: PlansView()
            case .scans: ScansView()
            case .objects: ObjectsView()
            case .measures: MeasuresView()
            }
        }
    }
    private func counted(_ things: Int, _ furniture: Int) -> String {
        let a = things == 0 ? nil : "\(things) scanné\(things > 1 ? "s" : "")", b = furniture == 0 ? nil : "\(furniture) meuble\(furniture > 1 ? "s" : "")"
        return [a, b].compactMap { $0 }.joined(separator: ", ")
    }
    private var resume: some View {
        Button { app.page = .scanner } label: {
            HStack { Label("Un scan interrompu attend", systemImage: "pause.circle.fill").font(.headline).foregroundStyle(CW.orange); Spacer(); Image(systemName: "chevron.right").foregroundStyle(CW.secondary) }
                .padding().background(CW.surface, in: .rect(cornerRadius: 18))
        }.buttonStyle(.plain)
    }
    private func tile<P: View>(_ room: Room, _ title: String, _ detail: String, _ count: Int, _ symbol: String, @ViewBuilder picture: () -> P) -> some View {
        let shown = picture()
        return NavigationLink(value: room) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    LinearGradient(colors: [CW.tint.opacity(0.22), CW.tint.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: symbol).font(.system(size: 40, weight: .medium)).foregroundStyle(CW.tint)
                    shown
                }
                .frame(height: 112).frame(maxWidth: .infinity).clipped()
                .overlay(alignment: .topTrailing) { Text("\(count)").font(.subheadline.bold().monospacedDigit()).padding(.horizontal, 10).padding(.vertical, 4).background(.regularMaterial, in: .capsule).padding(8) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(CW.ink)
                    Text(detail).font(.caption).foregroundStyle(CW.secondary).lineLimit(1)
                }.padding(12)
            }
            .background(CW.surface).clipShape(.rect(cornerRadius: 20)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(count)").accessibilityHint(detail).accessibilityAddTraits(.isButton)
    }

    /// Un scan et son plan portent le même identifiant : une seule carte pour les deux.
    nonisolated private struct Recent: Identifiable { let id: UUID, name: String, detail: String, date: Date, building: Building?, capture: Capture? }
    private var latest: [Recent] {
        let s = app.survey
        let a = s.captures.map { c in Recent(id: c.id, name: c.name, detail: c.dimensions, date: c.createdAt, building: s.building(c.id), capture: c) }
        let b = s.buildings.filter { s.capture($0.id) == nil }.map { Recent(id: $0.id, name: $0.name, detail: $0.plan.summary, date: $0.createdAt, building: $0, capture: nil) }
        return Array((a + b).sorted { $0.date > $1.date }.prefix(8))
    }
    @ViewBuilder private var recent: some View {
        let all = latest
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Derniers travaux").font(.title3.bold())
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(all) { r in
                            NavigationLink { if let c = r.capture { CaptureView(id: c.id) } else { BuildingView(id: r.id) } } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Group { if let b = r.building { PlanPicture(id: b.id, plan: b.plan) } else { Photo(url: app.survey.archive.thumbnail(r.id)) } }
                                        .frame(width: 190, height: 130).background(CW.surface).clipShape(.rect(cornerRadius: 16)).accessibilityHidden(true)
                                    Text(r.name).font(.subheadline.bold()).foregroundStyle(CW.ink).lineLimit(1)
                                    Text(r.detail).font(.caption.monospacedDigit()).foregroundStyle(CW.secondary).lineLimit(1)
                                }.frame(width: 190, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }.scrollIndicators(.hidden).scrollClipDisabled()
            }
        }
    }
}

/// Aperçu gardé avec un scan. Rien ne s'affiche s'il manque.
private struct Photo: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Color.clear.overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }.clipped()
            .task(id: url) { image = await UIImage(contentsOfFile: url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 520, height: 520)) ?? UIImage(contentsOfFile: url.path) }
    }
}

private enum Order: String, CaseIterable, Identifiable {
    case date = "Plus récents", name = "Nom", size = "Plus grands"
    var id: String { rawValue }
}
private struct OrderMenu: View {
    @Binding var order: Order
    var body: some View { Menu { Picker("Trier", selection: $order) { ForEach(Order.allCases) { Text($0.rawValue).tag($0) } } } label: { Label("Trier", systemImage: "arrow.up.arrow.down") } }
}

struct PlansView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var order = Order.date
    private var found: [Building] {
        let all = search.isEmpty ? app.survey.buildings : app.survey.buildings.filter { $0.name.localizedStandardContains(search) }
        return switch order {
        case .date: all
        case .name: all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: all.sorted { $0.plan.area > $1.plan.area }
        }
    }
    var body: some View {
        List { ForEach(found) { b in NavigationLink { BuildingView(id: b.id) } label: { ProjectRow(building: b) }.cyberRow() } }
            .overlay { if app.survey.buildings.isEmpty { Nothing(title: "Aucun plan", symbol: "house.lodge", text: "Scannez un bâtiment ou une pièce pour obtenir son plan coté.") } else if found.isEmpty { ContentUnavailableView.search(text: search) } }
            .searchable(text: $search, prompt: "Nom d'un plan").navigationTitle("Mes plans").cyberScreen().toolbar { OrderMenu(order: $order) }
    }
}

struct ScansView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var order = Order.date
    private var found: [Capture] {
        let rooms = app.survey.captures.filter { !$0.isObject }, all = search.isEmpty ? rooms : rooms.filter { $0.name.localizedStandardContains(search) }
        return switch order {
        case .date: all
        case .name: all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: all.sorted { $0.realArea > $1.realArea }
        }
    }
    var body: some View {
        List { ForEach(found) { c in NavigationLink { CaptureView(id: c.id) } label: { CaptureRow(capture: c, thumbnail: app.survey.archive.thumbnail(c.id)) }.cyberRow() } }
            .overlay { if !app.survey.captures.contains(where: { !$0.isObject }) { Nothing(title: "Aucun scan 3D", symbol: "cube.transparent", text: "Un scan 3D libre garde la pièce en couleurs, son plan et sa visite.") } else if found.isEmpty { ContentUnavailableView.search(text: search) } }
            .searchable(text: $search, prompt: "Nom d'un scan").navigationTitle("Mes scans 3D").cyberScreen().toolbar { OrderMenu(order: $order) }
    }
}

/// Objets scannés seuls, puis meubles reconnus dans les pièces, rangés par sorte.
struct ObjectsView: View {
    nonisolated private struct Piece: Identifiable { let id: String, item: FloorPlan.Item, building: Building, room: String? }
    nonisolated private struct Sort: Identifiable { let kind: FloorPlan.Item.Kind, all: [Piece]; var id: FloorPlan.Item.Kind { kind } }
    @Environment(AppModel.self) private var app
    private var pieces: [Sort] {
        let all = app.survey.buildings.flatMap { b in b.plan.items.map { i in Piece(id: "\(b.id)\(i.id)", item: i, building: b, room: b.plan.rooms.first { $0.id == i.room }?.name) } }
        let sorted = Dictionary(grouping: all, by: { $0.item.kind })
        return FloorPlan.Item.Kind.allCases.compactMap { k in sorted[k].map { Sort(kind: k, all: $0) } }
    }
    var body: some View {
        let things = app.survey.captures.filter(\.isObject), found = pieces
        List {
            if !things.isEmpty { Section("Objets scannés") { ForEach(things) { c in NavigationLink { CaptureView(id: c.id) } label: { CaptureRow(capture: c, thumbnail: app.survey.archive.thumbnail(c.id)) }.cyberRow() } } }
            ForEach(found) { k in
                Section("\(k.kind.title) (\(k.all.count))") {
                    ForEach(k.all) { p in
                        NavigationLink { BuildingView(id: p.building.id) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(Units.number(p.item.size.x, 2)) × \(Units.number(p.item.size.y, 2)) × \(Units.number(p.item.height, 2)) m").font(.headline.monospacedDigit())
                                Text([p.room, p.building.name].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(CW.secondary).lineLimit(1)
                            }
                        }.cyberRow()
                    }
                }
            }
        }
        .overlay { if things.isEmpty, found.isEmpty { Nothing(title: "Aucun objet", symbol: "shippingbox", text: "Scannez un objet seul avec la taille « Objet ». Les meubles de vos plans se rangent ici tout seuls.") } }
        .navigationTitle("Mes objets").cyberScreen()
    }
}

struct MeasuresView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let s = app.survey
        List {
            ForEach(s.measures) { m in
                HStack {
                    Label(m.name, systemImage: m.measure.kind.symbol)
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(m.measure.text).font(.body.monospacedDigit().bold()).foregroundStyle(CW.ink)
                        Text(m.measure.marginText).font(.caption2).foregroundStyle(CW.secondary)
                    }
                }.accessibilityElement(children: .combine).cyberRow()
            }.onDelete { s.deleteMeasures($0) }
        }
        .overlay { if s.measures.isEmpty { Nothing(title: "Aucune mesure", symbol: "ruler", text: "Les longueurs, surfaces et volumes que vous gardez se rangent ici.") } }
        .navigationTitle("Mes mesures").cyberScreen()
        .toolbar { if !s.measures.isEmpty { ShareLink(item: s.measures.map { "\($0.name) : \($0.measure.text) (\($0.measure.marginText))" }.joined(separator: "\n")) { Label("Partager les mesures", systemImage: "square.and.arrow.up") } } }
    }
}

private struct Nothing: View {
    @Environment(AppModel.self) private var app
    let title: String, symbol: String, text: String
    var body: some View { ContentUnavailableView { Label(title, systemImage: symbol) } description: { Text(text) } actions: { Button("Scanner", systemImage: "viewfinder") { app.page = .scanner }.buttonStyle(.borderedProminent) } }
}
