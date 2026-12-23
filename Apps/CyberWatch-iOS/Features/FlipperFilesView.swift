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

    private static let analyzable = ["sub", "nfc", "rfid", "pcap", "pcapng", "cap"]

    var body: some View {
        List {
            if loading { HStack { ProgressView(); Text("Lecture du dossier…").foregroundStyle(CW.secondary) }.cyberRow() }
            else if files.isEmpty { Text("Dossier vide ou illisible. Vérifiez l'appairage et réessayez.").foregroundStyle(CW.secondary).cyberRow() }
            ForEach(files, id: \.name) { f in
                if f.isDir {
                    NavigationLink { FlipperFilesView(id: id, path: path + "/" + f.name) } label: { Label(f.name, systemImage: "folder").cyberRow() }
                } else if Self.analyzable.contains((f.name as NSString).pathExtension.lowercased()) {
                    Button { Task { await open(f) } } label: {
                        HStack { Label(f.name, systemImage: "doc.text.magnifyingglass"); Spacer(); Text(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file)).font(.caption2).foregroundStyle(CW.secondary) }
                    }.cyberRow()
                } else {
                    HStack { Label(f.name, systemImage: "doc").foregroundStyle(CW.secondary); Spacer() }.cyberRow()
                }
            }
        }
        .navigationTitle(path == "/ext" ? "Carte SD" : (path as NSString).lastPathComponent).cyberScreen()
        .navigationDestination(isPresented: $goCapture) { CaptureView() }
        .task { files = await app.flipper.listFiles(id, path: path); loading = false }
    }

    private func open(_ f: FlipperRPC.FileEntry) async {
        guard let bytes = await app.flipper.download(id, path: path + "/" + f.name) else { return }
        await app.capture.analyze(bytes: bytes, filename: f.name)
        if app.capture.report != nil { goCapture = true }
    }
}
