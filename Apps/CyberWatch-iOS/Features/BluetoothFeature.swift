import BluetoothAnalyzer
import Charts
import CyberCore
import CyberDesign
import Database
import LabScreens
import SwiftData
import SwiftUI

@Observable
final class BluetoothModel {
    private let services: AppServices
    private(set) var visible: [UUID: TrackedPeripheral] = [:]
    private(set) var problem: String?
    private(set) var operationID: UUID?
    /// Vrai une fois l'autorisation accordée et la radio active.
    private(set) var isListening = false
    /// L'écoute démarre à l'ouverture du radar, sauf si l'utilisateur l'a arrêtée.
    private(set) var stoppedByUser = false
    @ObservationIgnored private var tracker = BLETracker()

    init(_ s: AppServices) { services = s }

    /// Surnoms donnés par l'utilisateur. iOS peut changer l'identifiant d'un appareil : le surnom est alors perdu.
    private var nicknames: [UUID: String] {
        get { (UserDefaults.standard.dictionary(forKey: "bluetooth.nicknames") as? [String: String] ?? [:]).reduce(into: [:]) { if let id = UUID(uuidString: $1.key) { $0[id] = $1.value } } }
        set { UserDefaults.standard.set(newValue.reduce(into: [String: String]()) { $0[$1.key.uuidString] = $1.value }, forKey: "bluetooth.nicknames") }
    }
    func rename(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        nicknames[id] = n.isEmpty ? nil : n
        tracker.setNickname(n.isEmpty ? nil : n, for: id)
        visible = tracker.peripherals
    }
    var isScanning: Bool { operationID != nil }

    func start() async {
        guard operationID == nil else { return }
        let id = UUID()
        operationID = id
        problem = nil
        isListening = false
        stoppedByUser = false
        // Au-delà d'une journée, l'identifiant d'une balise a changé : l'ancienneté ne voudrait plus rien dire.
        let limit = Date().addingTimeInterval(-86400)
        let recent = services.attempt { try services.repository.fetch(#Predicate<BluetoothDeviceRecord> { $0.lastSeen > limit }) } ?? []
        tracker = BLETracker(nicknames: nicknames, firstSeen: recent.reduce(into: [:]) { $0[$1.uuid] = max($1.firstSeen, limit) })
        visible = [:]
        // L'écoute dure jusqu'à l'arrêt : une annulation est ici la fin normale.
        await services.operations.run(id: id, module: .bluetooth, action: "Radar Bluetooth") { [self] _ in
            var lastPublish = ContinuousClock.now
            for await event in BLEScanner().events() {
                switch event {
                case .ready: problem = nil; isListening = true
                case .unavailable(let reason): problem = reason; throw CyberError.unavailable(reason)
                case .advertisement(let ad):
                    let isNew = tracker.ingest(ad)
                    // Regroupe les rafales d'annonces : deux rafraîchissements d'écran par seconde suffisent.
                    if isNew && visible.count < 5 || ContinuousClock.now - lastPublish > .milliseconds(500) { visible = tracker.peripherals; lastPublish = .now }
                }
            }
            return "\(tracker.peripherals.count) appareil(s) détecté(s)"
        }
        visible = tracker.peripherals
        operationID = nil
        isListening = false
        persist()
    }
    func stopByUser() { stoppedByUser = true; stop() }
    /// Lecture ponctuelle des informations standard, après accord explicite. Rien n'est écrit sur l'appareil.
    func inspect(_ p: TrackedPeripheral) async -> PeripheralReport? {
        var report: PeripheralReport?
        let o = await services.operations.run(module: .bluetooth, action: "Lecture Bluetooth", scope: p.displayName) { _ in
            let r = try await PeripheralInspector.read(p.id)
            report = r
            if let name = r.name { self.tracker.setName(name, for: p.id); self.visible = self.tracker.peripherals }
            return "\(r.services.count) service(s), \(r.values.count) information(s)"
        }
        if o.status == .failed { services.message = o.result }
        return report
    }
    func stop() { if let id = operationID { services.operations.cancel(id) } }

    func filtered(text: String, category: BLECategory?) -> [TrackedPeripheral] {
        visible.values.filter { (category == nil || $0.category == category) && (text.isEmpty || $0.displayName.localizedCaseInsensitiveContains(text)) }
            .sorted { $0.smoothedRSSI > $1.smoothedRSSI }
    }

    private func persist() {
        services.attempt {
            for p in tracker.peripherals.values {
                let id = p.id
                let r: BluetoothDeviceRecord
                if let e = try services.repository.fetch(#Predicate<BluetoothDeviceRecord> { $0.uuid == id }, limit: 1).first { r = e }
                else {
                    r = BluetoothDeviceRecord(uuid: p.id, name: p.displayName, services: p.services, company: p.company, lastRSSI: Int(p.smoothedRSSI), seen: p.firstSeen)
                    services.repository.context.insert(r)
                }
                if p.isIdentified { r.name = p.displayName }
                r.services = p.services; r.lastRSSI = Int(p.smoothedRSSI); r.lastSeen = p.lastSeen
            }
            try services.repository.save()
        }
    }
}

struct BluetoothView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var category: BLECategory?
    @State private var selected: UUID?
    @State private var isKeeping = false

    private func keep(_ heard: [TrackedPeripheral]) async {
        isKeeping = true
        defer { isKeeping = false }
        app.services.message = await app.lab.keep(heard: heard)
    }

    var body: some View {
        let m = app.bluetooth, list = m.filtered(text: search, category: category)
        List {
            Section {
                RadarView(blips: list.filter { $0.isRecent(at: .now) }.map { .init(id: $0.id, strength: $0.strength, highlighted: $0.id == selected, color: $0.attention.color) }, isActive: m.isScanning)
                    .frame(maxHeight: 280).frame(maxWidth: .infinity).listRowBackground(Color.clear)
                Button(m.isScanning ? "Arrêter" : "Démarrer l'écoute", systemImage: m.isScanning ? "stop.fill" : "play.fill") {
                    if m.isScanning { m.stopByUser() } else { Task { await m.start() } }
                }.fontWeight(.semibold).cyberRow()
                if m.isScanning, m.visible.isEmpty {
                    Text(m.isListening ? "En écoute. Aucun appareil reçu pour l'instant." : "Activation du Bluetooth… Acceptez la demande d'autorisation si elle s'affiche.")
                        .font(.caption).foregroundStyle(CW.secondary).cyberRow()
                }
                if let p = m.problem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(CW.orange).font(.caption).cyberRow() }
            } footer: { Text("Plus un point est proche du centre, plus le signal est fort. La direction n'est pas mesurable en BLE. Jaune ou orange : à regarder. Le Bluetooth ne dit pas si un appareil est vulnérable ; pour cela, ouvrez Réseau.") }
            let flagged = list.filter { $0.notice != nil }
            if !flagged.isEmpty {
                Section("À regarder (\(flagged.count))") {
                    ForEach(flagged) { p in NavigationLink { PeripheralView(id: p.id) } label: { PeripheralRow(p: p) }.cyberRow() }
                }
            }
            let named = list.filter(\.isIdentified), anonymous = list.filter { !$0.isIdentified }
            Section("Identifiés (\(named.count))") {
                ForEach(named) { p in
                    NavigationLink { PeripheralView(id: p.id) } label: { PeripheralRow(p: p) }
                        .cyberRow()
                        .swipeActions { Button("Repérer", systemImage: "scope") { selected = p.id }.tint(CW.green) }
                }
            }
            if !anonymous.isEmpty {
                Section {
                    DisclosureGroup("Anonymes (\(anonymous.count))") {
                        ForEach(anonymous) { p in NavigationLink { PeripheralView(id: p.id) } label: { PeripheralRow(p: p) } }
                    }.cyberRow()
                } footer: { Text("Ces appareils n'émettent ni nom ni marque, volontairement. Ouvrez-en un pour le localiser ou lui donner un nom.") }
            }
            Section {
                NavigationLink("Historique de détection") { BluetoothHistoryView() }.cyberRow()
                if app.lab.canKeep, !m.visible.isEmpty {
                    Button("Garder ce relevé dans le labo", systemImage: "archivebox") { Task { await keep(Array(m.visible.values)) } }.disabled(isKeeping).cyberRow()
                }
            } footer: { if app.lab.canKeep { Text("Le coffre du labo reçoit la liste des appareils entendus, avec les noms que vous leur avez donnés.") } }
        }
        .searchable(text: $search, prompt: "Nom")
        .navigationTitle("Radar").cyberScreen()
        .onAppear { if !m.stoppedByUser { Task { await m.start() } } }
        .toolbar {
            NavigationLink { DiagnosticView() } label: { Label("Partager un relevé", systemImage: "square.and.arrow.up") }
            Menu {
                Picker("Type", selection: $category) {
                    Text("Tous les types").tag(BLECategory?.none)
                    ForEach(BLECategory.allCases) { Text($0.title).tag(BLECategory?.some($0)) }
                }
            } label: { Label("Filtrer par type", systemImage: category == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
        }
    }
}

struct PeripheralRow: View {
    let p: TrackedPeripheral
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(p.displayName).font(.subheadline.bold()).lineLimit(1)
                Text((p.isNameGuessed ? "Supposé · " : "") + p.proximity.title + (p.isConnected ? " · connecté" : "")).font(.caption).foregroundStyle(CW.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text("\(Int(p.smoothedRSSI)) dBm").font(.callout.monospaced()).foregroundStyle(p.proximity == .near ? CW.green : p.proximity == .medium ? CW.orange : CW.secondary)
                Text(p.lastSeen, format: .dateTime.hour().minute().second()).font(.caption2).foregroundStyle(CW.secondary)
            }
        }
    }
}

struct PeripheralView: View {
    @Environment(AppModel.self) private var app
    let id: UUID
    @State private var report: PeripheralReport?
    @State private var isReading = false
    @State private var confirming = false
    @State private var nickname = ""
    var body: some View {
        if let p = app.bluetooth.visible[id] {
            List {
                if let n = p.notice { Label(n, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange).cyberRow() }
                NavigationLink { FinderView(id: id) } label: { Label("Localiser (chaud / froid)", systemImage: "scope").fontWeight(.semibold) }.cyberRow()
                if BluetoothAnalyzer.FlipperID.isFlipper(name: p.name, services: p.services) {
                    NavigationLink { FlipperView(directID: id, directName: p.displayName) } label: { Label("Interroger ce Flipper Zero", systemImage: "bolt.horizontal.circle").fontWeight(.semibold) }.cyberRow()
                }
                Section("Nom") {
                    TextField("Donner un nom", text: $nickname).onSubmit { app.bluetooth.rename(id, to: nickname) }.cyberRow()
                    LabeledContent("Nom annoncé", value: p.name ?? "Aucun").cyberRow()
                    if let g = p.guess { LabeledContent("Nature supposée", value: g).cyberRow() }
                }
                Section("Signal") {
                    Chart(p.history, id: \.date) { LineMark(x: .value("Heure", $0.date), y: .value("RSSI", $0.rssi)) }
                        .chartYScale(domain: -105 ... -25).chartYAxisLabel("dBm").foregroundStyle(CW.green).frame(height: 180).cyberRow()
                }
                Section("Informations") {
                    LabeledContent("Constructeur (déclaré)", value: p.company ?? p.companyID.map { String(format: "Code 0x%04X", $0) } ?? "Non annoncé").cyberRow()
                    LabeledContent("Type (déduit des services)", value: p.category.title).cyberRow()
                    LabeledContent("Accepte une connexion", value: p.isConnectable ? "Oui" : "Non annoncé").cyberRow()
                    LabeledContent("Connecté à l'iPhone", value: p.isConnected ? "Oui" : "Non").cyberRow()
                    LabeledContent("Première détection", value: p.firstSeen.formatted(date: .omitted, time: .standard)).cyberRow()
                }
                Section {
                    ForEach(report?.values ?? []) { LabeledContent($0.label, value: $0.text).cyberRow() }
                    if let r = report {
                        LabeledContent("Services présents", value: r.services.isEmpty ? "Aucun" : r.services.joined(separator: "\n")).cyberRow()
                    }
                    if isReading { HStack { ProgressView(); Text("Connexion…").foregroundStyle(CW.secondary) }.cyberRow() }
                    else { Button("Lire nom, batterie, modèle et fabricant", systemImage: "info.circle") { confirming = true }.disabled(!p.isConnectable).cyberRow() }
                } header: { Text("Lecture détaillée") } footer: { Text(p.isConnectable ? "Établit une connexion brève, sans rien modifier." : "Cet appareil n'accepte pas de connexion.") }
                Section {
                    if p.services.isEmpty { Text("Aucun").foregroundStyle(CW.secondary).cyberRow() }
                    ForEach(p.serviceNames, id: \.self) { Text($0).font(.callout).cyberRow() }
                } header: { Text("Services annoncés") } footer: { Text("Identifiant propre à cet iPhone : \(p.id.uuidString). iOS ne révèle pas l'adresse Bluetooth.") }
            }.navigationTitle(p.displayName).cyberScreen()
            .onAppear { nickname = p.nickname ?? "" }
            .confirmationDialog("Cet appareil est-il à vous, ou avez-vous l'accord de son propriétaire ?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Oui, me connecter") {
                    isReading = true
                    Task { report = await app.bluetooth.inspect(p) ?? report; isReading = false }
                }
            }
        } else { ContentUnavailableView("Appareil hors de portée", systemImage: "antenna.radiowaves.left.and.right.slash") }
    }
}

/// Guide « chaud / froid » : les vibrations s'accélèrent quand le signal se renforce.
struct FinderView: View {
    @Environment(AppModel.self) private var app
    let id: UUID
    @State private var beat = 0
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let p = app.bluetooth.visible[id], heard = p?.isRecent(at: t.date) == true, s = heard ? p?.strength ?? 0 : 0
            VStack(spacing: 24) {
                ZStack {
                    Circle().stroke(CW.stroke, lineWidth: 18)
                    Circle().trim(from: 0, to: s).stroke(CW.green, style: .init(lineWidth: 18, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.easeOut, value: s)
                    VStack {
                        Text(heard ? "\(Int(s * 100)) %" : "—").font(.system(size: 56, design: .monospaced).bold())
                        Text(heard ? "\(Int(p?.smoothedRSSI ?? 0)) dBm" : "Signal perdu").foregroundStyle(CW.secondary)
                    }
                }.frame(width: 260, height: 260).accessibilityElement(children: .combine)
                Text(!heard ? "Déplacez-vous pour retrouver le signal." : s > 0.75 ? "Très proche" : s > 0.5 ? "Vous chauffez" : "Encore loin").font(.title2.bold())
                Text("Avancez lentement de quelques pas, puis comparez. Le signal n'indique ni direction ni distance exacte.")
                    .font(.caption).foregroundStyle(CW.secondary).multilineTextAlignment(.center).padding(.horizontal)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(CW.background).navigationTitle(app.bluetooth.visible[id]?.displayName ?? "Localiser")
        .sensoryFeedback(.impact(weight: .medium), trigger: beat)
        .task {
            while !Task.isCancelled {
                let p = app.bluetooth.visible[id], heard = p?.isRecent(at: .now) == true
                if heard { beat += 1 }
                try? await Task.sleep(for: .seconds(heard ? max(0.2, 1.6 * (1 - (p?.strength ?? 0))) : 1))
            }
        }
    }
}

struct BluetoothHistoryView: View {
    @Query(sort: \BluetoothDeviceRecord.lastSeen, order: .reverse) private var records: [BluetoothDeviceRecord]
    var body: some View {
        List(records) { r in
            VStack(alignment: .leading) {
                Text(r.name).font(.subheadline.bold())
                Text("Vu du \(r.firstSeen.formatted(date: .numeric, time: .shortened)) au \(r.lastSeen.formatted(date: .numeric, time: .shortened)) · \(r.lastRSSI) dBm").font(.caption).foregroundStyle(CW.secondary)
            }.cyberRow()
        }
        .overlay { if records.isEmpty { ContentUnavailableView("Aucune détection enregistrée", systemImage: "dot.radiowaves.left.and.right") } }
        .navigationTitle("Historique").cyberScreen()
    }
}
