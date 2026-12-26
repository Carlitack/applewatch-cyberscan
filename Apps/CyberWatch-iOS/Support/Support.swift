import CyberCore
import CyberDesign
import Database
import NetworkScanner
import OSINT
import SwiftUI
import UIKit
import VulnerabilityMonitor

extension DomainRecord {
    var decodedReport: OSINTReport? { try? JSONDecoder().decode(OSINTReport.self, from: report) }
}
extension VulnerabilityEntry {
    var matchVerdict: MatchVerdict? { verdict.flatMap(MatchVerdict.init(rawValue:)) }
}
extension OSINTReport {
    var watchSummary: String {
        if let d = registration?.expiresAt { return "Expire le \(d.formatted(date: .numeric, time: .omitted))" }
        return "\(records.count) enregistrement(s) DNS"
    }
}

/// Lecture d'un fichier choisi dans Fichiers. La taille est contrôlée avant tout chargement en mémoire.
enum ImportedFile {
    nonisolated static func read(_ url: URL, limitMB: Int) throws -> [UInt8] {
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limitMB * 1_000_000 {
            throw CyberError.invalidInput("Fichier trop volumineux (\(limitMB) Mo maximum).")
        }
        return [UInt8](try Data(contentsOf: url, options: .mappedIfSafe))
    }
}

/// Fichier temporaire à partager. Écrit avec protection complète, dans le dossier temporaire purgé par iOS.
struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
    init(name: String, data: Data) throws {
        let safe = String(name.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "-" })
        url = URL.temporaryDirectory.appending(path: safe)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let file: ExportFile
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [file.url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// PDF A4 paginé. Interprète uniquement les titres « # » ; le reste est du texte.
enum PDFExport {
    static func render(_ markdown: String) -> Data {
        let text = NSMutableAttributedString()
        for line in markdown.components(separatedBy: "\n") {
            let level = line.prefix { $0 == "#" }.count
            let font: UIFont = switch level {
            case 1: .boldSystemFont(ofSize: 20)
            case 2: .boldSystemFont(ofSize: 15)
            case 3: .boldSystemFont(ofSize: 12)
            default: .systemFont(ofSize: 10)
            }
            let body = level > 0 ? line.dropFirst(level).trimmingCharacters(in: .whitespaces) : line
            text.append(NSAttributedString(string: body + "\n", attributes: [.font: font, .foregroundColor: UIColor.black]))
        }
        let renderer = A4Renderer()
        renderer.addPrintFormatter(UISimpleTextPrintFormatter(attributedText: text), startingAtPageAt: 0)
        return UIGraphicsPDFRenderer(bounds: A4Renderer.paper).pdfData { context in
            for page in 0..<max(1, renderer.numberOfPages) {
                context.beginPage()
                renderer.drawPage(at: page, in: A4Renderer.paper)
            }
        }
    }
    private nonisolated final class A4Renderer: UIPrintPageRenderer {
        static let paper = CGRect(x: 0, y: 0, width: 595, height: 842)
        override var paperRect: CGRect { Self.paper }
        override var printableRect: CGRect { Self.paper.insetBy(dx: 48, dy: 56) }
    }
}

// MARK: Composants communs

struct CyberScreen: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(CW.background)
            .toolbar {
                if !app.services.operations.running.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { app.services.operations.stopAll() } label: { Label("Tout arrêter", systemImage: "stop.circle.fill").foregroundStyle(CW.red) }
                    }
                }
            }
    }
}
extension View {
    func cyberScreen() -> some View { modifier(CyberScreen()) }
    func cyberRow() -> some View { listRowBackground(CW.surface).listRowSeparatorTint(CW.stroke) }
}

struct StatTile: View {
    let title: String, value: String, symbol: String
    var color = CW.green
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(CW.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(.title2, design: .monospaced).bold()).foregroundStyle(color).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(CW.surface, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Progression de l'opération en cours d'un module, avec annulation.
struct RunningRow: View {
    @Environment(AppModel.self) private var app
    let module: ModuleID
    var body: some View {
        ForEach(app.services.operations.running.filter { $0.module == module }) { o in
            HStack {
                VStack(alignment: .leading) {
                    Text(o.action + (o.scope.map { " · \($0)" } ?? "")).font(.subheadline)
                    if let p = o.progress { ProgressView(value: p) } else { ProgressView().controlSize(.small) }
                }
                Button("Annuler", systemImage: "stop.circle") { app.services.operations.cancel(o.id) }.labelStyle(.iconOnly).buttonStyle(.borderless).tint(CW.red)
            }.cyberRow()
        }
    }
}
