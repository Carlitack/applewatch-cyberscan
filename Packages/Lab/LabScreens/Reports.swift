#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ReportsView: View {
    @Environment(LabModel.self) private var model
    @State private var reports = Loader<Page<Report>>()
    @State private var isAdding = false

    var body: some View {
        Loaded(loader: reports, endpoint: model.api?.reports) { page in
            ForEach(page.items, id: \.id) { r in
                NavigationLink(value: Place.report(r)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.title).fontWeight(.medium)
                        Text("\(r.createdAt.ago) · par \(model.name(of: r.createdBy))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if page.items.isEmpty { Text("Aucun rapport.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Rapports")
        .toolbar { if model.may(.analyse) { Button("Écrire", systemImage: "plus") { isAdding = true } } }
        .sheet(isPresented: $isAdding) { NewReportForm() }
    }
}

private struct NewReportForm: View {
    @Environment(LabModel.self) private var model
    @State private var assets = Loader<Ranking>()
    @State private var title = ""
    @State private var introduction = ""
    @State private var chosen: Set<String> = []
    @State private var findings = WorkspaceAPI.NewReport.Findings.open

    var body: some View {
        ActionForm(title: "Nouveau rapport", button: "Écrire le rapport", isReady: !title.isEmpty) { client, api, key in
            _ = try await client.call(api.create(.init(title: title, introduction: introduction, assets: chosen.sorted(), findings: findings)), key: key)
        } content: {
            Section {
                TextField("Titre", text: $title)
                TextField("Introduction", text: $introduction, axis: .vertical).lineLimit(2...6)
                Picker("Constats", selection: $findings) {
                    Text("Ouverts").tag(WorkspaceAPI.NewReport.Findings.open)
                    Text("Confirmés").tag(WorkspaceAPI.NewReport.Findings.confirmed)
                    Text("Tous").tag(WorkspaceAPI.NewReport.Findings.all)
                }
            }
            Section {
                ForEach(assets.value?.items ?? [], id: \.assetId) { a in
                    Toggle(a.name, isOn: Binding { chosen.contains(a.assetId) } set: { if $0 { chosen.insert(a.assetId) } else { chosen.remove(a.assetId) } })
                }
            } header: { Text("Machines") } footer: { Text("Sans choix, le rapport parle de toutes les machines.") }
        }
        .task { await assets.load(model.api?.risks, from: model) }
    }
}

struct ReportView: View {
    @Environment(LabModel.self) private var model
    @State private var document = Loader<Data>()
    let report: Report

    var body: some View {
        Group {
            if let data = document.value { ReportPage(html: data) }
            else if let problem = document.problem { ContentUnavailableView("Rapport illisible", systemImage: "doc.badge.ellipsis", description: Text(problem)) }
            else { ProgressView() }
        }
        .navigationTitle(report.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let data = document.value {
                ShareLink(item: ReportFile(name: report.title, data: data), preview: SharePreview(report.title, image: Image(systemName: "doc.richtext")))
            }
        }
        .task { await document.load(model.api?.document(of: report.id), from: model) }
    }
}

private nonisolated struct ReportFile: Transferable {
    let name: String, data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation<ReportFile>(exportedContentType: .html) { file in file.data }.suggestedFileName { file in file.name.replacingOccurrences(of: "/", with: "-") + ".html" }
    }
}

/// Shows the page of the server. It holds words that tools and strangers wrote,
/// so it runs no script, loads nothing, and leads nowhere.
private struct ReportPage: UIViewRepresentable {
    let html: Data

    func makeCoordinator() -> Guard { Guard() }

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.defaultWebpagePreferences.allowsContentJavaScript = false
        settings.dataDetectorTypes = []
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator
        view.allowsLinkPreview = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        view.load(html, mimeType: "text/html", characterEncodingName: "utf-8", baseURL: URL(string: "about:blank")!)
    }

    final class Guard: NSObject, WKNavigationDelegate {
        var shown: Data?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // The page itself, and its own table of contents.
            action.request.url?.scheme == "about" ? .allow : .cancel
        }
    }
}
#endif
