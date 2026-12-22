import BluetoothAnalyzer
import Charts
import CyberCore
import CyberDesign
import Database
import SwiftData
import SwiftUI

@Observable
final class BluetoothModel {
    private let services: AppServices
    private(set) var visible: [UUID: TrackedPeripheral] = [:]
    private(set) var problem: String?
    private(set) var operationID: UUID?
    @ObservationIgnored private var tracker = BLETracker()

    init(_ s: AppServices) { services = s }
    var isScanning: Bool { operationID != nil }

    func start() async {
        guard operationID == nil else { return }
        let id = UUID()
        operationID = id
        problem = nil
        tracker = BLETracker()
        visible = [:]
        // L'écoute dure jusqu'à l'arrêt : une annulation est ici la fin normale.
        await services.operations.run(id: id, module: .bluetooth, action: "Radar Bluetooth") { [self] _ in
            var lastPublish = ContinuousClock.now
            for await event in BLEScanner().events() {
                switch event {
                case .ready: problem = nil
                case .unavailable(let reason): problem = reason; throw CyberError.unavailable(reason)
                case .advertisement(let ad):
                    tracker.ingest(ad)
                    // Regroupe les rafales d'annonces : deux rafraîchissements d'écran par seconde suffisent.
                    if ContinuousClock.now - lastPublish > .milliseconds(500) { visible = tracker.peripherals; lastPublish = .now }
                }
            }
            return "\(tracker.peripherals.count) appareil(s) détecté(s)"
        }
        visible = tracker.peripherals
        operationID = nil
        persist()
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
                if p.name != nil { r.name = p.displayName }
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

    var body: some View {
        let m = app.bluetooth, list = m.filtered(text: search, category: category)
        List {
            Section {
                RadarView(blips: list.map { .init(id: $0.id, strength: $0.strength, highlighted: $0.id == selected) }, isActive: m.isScanning)
                    .frame(maxHeight: 280).frame(maxWidth: .infinity).listRowBackground(Color.clear)
                Button(m.isScanning ? "Arrêter" : "Démarrer l'écoute", systemImage: m.isScanning ? "stop.fill" : "play.fill") {
                    if m.isScanning { m.stop() } else { Task { await m.start() } }
                }.fontWeight(.semibold).cyberRow()
                if let p = m.problem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(CW.orange).font(.caption).cyberRow() }
            } footer: { Text("Plus un point est proche du centre, plus le signal est fort. La direction n'est pas mesurable en BLE.") }
            Section("Appareils (\(list.count))") {
                ForEach(list) { p in
                    NavigationLink { PeripheralView(id: p.id) } label: { PeripheralRow(p: p) }
                        .cyberRow()
                        .swipeActions { Button("Repérer", systemImage: "scope") { selected = p.id }.tint(CW.green) }
                }
            }
            Section { NavigationLink("Historique de détection") { BluetoothHistoryView() }.cyberRow() }
        }
        .searchable(text: $search, prompt: "Nom")
        .navigationTitle("Radar").cyberScreen()
        .toolbar {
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
                Text(p.proximity.title + (p.isConnected ? " · connecté" : "")).font(.caption).foregroundStyle(CW.secondary)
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
    var body: some View {
        if let p = app.bluetooth.visible[id] {
            List {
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
                    if p.services.isEmpty { Text("Aucun").foregroundStyle(CW.secondary).cyberRow() }
                    ForEach(p.serviceNames, id: \.self) { Text($0).font(.callout).cyberRow() }
                } header: { Text("Services annoncés") } footer: { Text("Identifiant propre à cet iPhone : \(p.id.uuidString). iOS ne révèle pas l'adresse Bluetooth.") }
            }.navigationTitle(p.displayName).cyberScreen()
        } else { ContentUnavailableView("Appareil hors de portée", systemImage: "antenna.radiowaves.left.and.right.slash") }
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
