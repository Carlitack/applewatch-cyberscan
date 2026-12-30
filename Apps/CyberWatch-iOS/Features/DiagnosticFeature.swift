import BluetoothAnalyzer
import CyberCore
import CyberDesign
import Survey
import SwiftUI

/// Relevé technique à partager volontairement. Ni nom de plan ou d'appareil, ni adresse, ni position, ni dimension d'une pièce.
struct Diagnostic: Encodable {
    /// De quoi juger la précision d'un scan : l'écart avec les vraies mesures, sans la longueur du mur.
    struct Scan: Encodable {
        let rooms, storeys, walls, remeasuredWalls, frames: Int
        let driftCentimetres: Double
        let gapsCentimetres: [Double]
        init(_ p: FloorPlan) {
            rooms = p.rooms.count; storeys = p.storeys.count; walls = p.walls.count
            remeasuredWalls = p.precision?.walls.count { $0.views > 0 } ?? 0
            frames = p.precision?.frames ?? 0
            driftCentimetres = ((p.precision?.drift ?? 0) * 1000).rounded() / 10
            gapsCentimetres = p.checks.map { (($0.measured - $0.actual) * 1000).rounded() / 10 }
        }
    }
    static var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] ?? "?") (\(i?["CFBundleVersion"] ?? "?"))"
    }

    var app = Diagnostic.version
    var system = "iOS " + UIDevice.current.systemVersion
    var hasLiDAR = ScanModel.isSupported
    var watchInstalled: Bool
    var watchReachable: Bool
    var places: Int
    var tracks: Int
    var scans: [Scan]
    var bluetoothProblem: String?
    var bluetooth: [RadarSample]

    init(_ a: AppModel) {
        watchInstalled = a.watch.link.isCounterpartInstalled
        watchReachable = a.watch.link.isReachable
        places = a.map.atlas.places.count
        tracks = a.map.atlas.tracks.count
        scans = a.survey.buildings.map { Scan($0.plan) }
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
                Text("Sans nom de plan ni d'appareil, adresse, position ou dimension. Rien n'est envoyé tant que vous ne partagez pas le fichier.").font(.callout).cyberRow()
                Button("Partager le fichier", systemImage: "square.and.arrow.up") {
                    export = app.services.attempt { try ExportFile(name: "cyberwatch-diagnostic.json", data: Data(text.utf8)) }
                }.fontWeight(.semibold).disabled(text.isEmpty).cyberRow()
            } footer: { Text("Pour un souci de radar, laissez-le d'abord écouter une minute : \(app.bluetooth.visible.count) appareils dans ce relevé.") }
            Section("Contenu exact") { Text(text).font(.system(size: 10, design: .monospaced)).textSelection(.enabled).cyberRow() }
        }
        .navigationTitle("Diagnostic").cyberScreen()
        .onAppear { text = app.services.attempt { String(decoding: try JSONEncoder.export.encode(Diagnostic(app)), as: UTF8.self) } ?? "" }
        .sheet(item: $export) { ShareSheet(file: $0) }
    }
}
