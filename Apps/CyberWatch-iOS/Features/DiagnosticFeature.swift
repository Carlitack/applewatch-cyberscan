import BluetoothAnalyzer
import CyberCore
import CyberDesign
import Database
import SwiftData
import SwiftUI

/// Relevé technique à partager volontairement. Ni nom d'appareil, ni adresse, ni SSID, ni nom de serveur ou de site.
struct Diagnostic: Encodable {
    struct Operation: Encodable { let module, action, status: String; let error: String? }
    var app: String
    var system = "iOS " + UIDevice.current.systemVersion
    var interface: String?
    var hasLocalIP: Bool
    var hasGateway: Bool
    var watchInstalled: Bool
    var watchReachable: Bool
    var counts: [String: Int]
    var openPorts: [Int: Int]
    var bonjourTypes: [String: Int]
    var operations: [Operation]
    var bluetoothProblem: String?
    var bluetooth: [RadarSample]

    init(_ a: AppModel) throws {
        let info = Bundle.main.infoDictionary, r = a.services.repository
        app = "\(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))"
        interface = a.wifi.current?.interface.rawValue
        hasLocalIP = a.wifi.current?.ip != nil
        hasGateway = a.wifi.current?.gateway != nil
        watchInstalled = a.watch.link.isCounterpartInstalled
        watchReachable = a.watch.link.isReachable
        let devices = try r.fetch(nil as Predicate<DeviceRecord>?)
        let servers = try r.fetch(nil as Predicate<ServerRecord>?)
        let knownNames = servers.flatMap { [$0.name, $0.host, $0.user] } + devices.compactMap(\.customName) + devices.compactMap(\.hostname)
        func clean(_ t: String) -> String { Redactor.scrub(t, names: knownNames) }
        counts = ["appareils": devices.count, "appareils_en_ligne": devices.count(where: \.respondedLastScan),
                  "appareils_avec_nom": devices.count { $0.hostname != nil },
                  "serveurs": servers.count, "logiciels": try r.fetch(nil as Predicate<SoftwareRecord>?).count]
        let seen = devices.compactMap(\.decodedObservation)
        openPorts = seen.flatMap(\.openPorts).reduce(into: [:]) { $0[Int($1.port), default: 0] += 1 }
        bonjourTypes = seen.flatMap(\.services).reduce(into: [:]) { $0[$1.type, default: 0] += 1 }
        operations = try r.fetch(nil as Predicate<CommandHistoryRecord>?, sort: [SortDescriptor(\.sequence, order: .reverse)], limit: 40).map {
            // Le résultat n'est joint qu'en cas d'échec, noms et adresses masqués.
            Operation(module: $0.module, action: clean($0.action), status: $0.status, error: $0.status == OperationStatus.failed.rawValue ? $0.result.map(clean) : nil)
        }
        bluetoothProblem = a.bluetooth.problem
        bluetooth = a.bluetooth.visible.values.sorted { $0.smoothedRSSI > $1.smoothedRSSI }.prefix(150).map(RadarSample.init)
    }
}

struct DiagnosticView: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var export: ExportFile?
    var body: some View {
        List {
            Section {
                Text("Sans nom d'appareil, adresse, réseau, serveur ni site. Rien n'est envoyé tant que vous ne partagez pas le fichier.").font(.callout).cyberRow()
                Button("Partager le fichier", systemImage: "square.and.arrow.up") {
                    export = app.services.attempt { try ExportFile(name: "cyberwatch-diagnostic.json", data: Data(text.utf8)) }
                }.fontWeight(.semibold).disabled(text.isEmpty).cyberRow()
            } footer: { Text("Laissez d'abord le radar écouter une minute : il s'ajoute au relevé (\(app.bluetooth.visible.count) appareils).") }
            Section("Contenu exact") { Text(text).font(.system(size: 10, design: .monospaced)).textSelection(.enabled).cyberRow() }
        }
        .navigationTitle("Diagnostic").cyberScreen()
        .onAppear { text = app.services.attempt { String(decoding: try JSONEncoder.export.encode(Diagnostic(app)), as: UTF8.self) } ?? "" }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }
}
