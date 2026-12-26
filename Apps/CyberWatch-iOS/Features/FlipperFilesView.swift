import BluetoothAnalyzer
import CyberCore
import CyberDesign
import SwiftUI

/// Parcourt la carte SD du Flipper par Bluetooth (RPC StorageList) et analyse un fichier choisi (StorageRead).
struct FlipperFilesView: View {
    @Environment(AppModel.self) private var app
    let id: UUID
    var path: String = "/ext"
    @State private var files: [FlipperRPC.FileEntry] = []
    @State private var loading = true
    @State private var goCapture = false
    @State private var failure: String?

    private static let analyzable = ["sub", "nfc", "rfid", "pcap", "pcapng", "cap"]

    var body: some View {
        List {
            if loading { HStack { ProgressView(); Text("Lecture du dossier…").foregroundStyle(CW.secondary) }.cyberRow() }
            else if files.isEmpty, failure == nil { Text("Dossier vide").foregroundStyle(CW.secondary).cyberRow() }
            RunningRow(module: .bluetooth)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(CW.orange).cyberRow()
                if files.isEmpty { Button("Réessayer", systemImage: "arrow.clockwise") { Task { await load() } }.cyberRow() }
            }
            ForEach(files, id: \.name) { f in
                if f.isDir {
                    NavigationLink { FlipperFilesView(id: id, path: path + "/" + f.name) } label: { Label(f.name, systemImage: "folder").cyberRow() }
                } else if Self.analyzable.contains((f.name as NSString).pathExtension.lowercased()) {
                    Button { Task { await open(f) } } label: {
                        HStack { Label(f.name, systemImage: "doc.text.magnifyingglass"); Spacer(); Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: f.size), countStyle: .file)).font(.caption2).foregroundStyle(CW.secondary) }
                    }.disabled(app.services.operations.isRunning(.bluetooth)).cyberRow()
                } else {
                    HStack { Label(f.name, systemImage: "doc").foregroundStyle(CW.secondary); Spacer() }.cyberRow()
                }
            }
        }
        .navigationTitle(path == "/ext" ? "Carte SD" : (path as NSString).lastPathComponent).cyberScreen()
        .navigationDestination(isPresented: $goCapture) { CaptureView() }
        .task { if files.isEmpty { await load() } }
    }

    private func load() async {
        loading = true; failure = nil
        do { files = try await app.flipper.listFiles(id, path: path) } catch { failure = error.localizedDescription }
        loading = false
    }
    private func open(_ f: FlipperRPC.FileEntry) async {
        failure = nil
        let bytes: [UInt8]
        do { bytes = try await app.flipper.download(id, path: path + "/" + f.name, size: f.size) } catch { return failure = error.localizedDescription }
        await app.capture.analyze(bytes: bytes, filename: f.name)
        if app.capture.report != nil { goCapture = true }
    }
}
