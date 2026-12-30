#if os(iOS)
import CyberDesign
import LabEngine
import LabClient
import LabCore
import SwiftUI

// MARK: What every screen does the same way

/// Shows an answer of the server: the last known one at once, then the new one.
struct Loaded<Value: Sendable, Content: View, Always: View>: View {
    @Environment(LabModel.self) private var model
    let loader: Loader<Value>
    let endpoint: Endpoint<Value>?
    let content: (Value) -> Content
    /// What is there without the server.
    let always: Always

    init(loader: Loader<Value>, endpoint: Endpoint<Value>?, @ViewBuilder content: @escaping (Value) -> Content, @ViewBuilder always: () -> Always = { EmptyView() }) {
        self.loader = loader
        self.endpoint = endpoint
        self.content = content
        self.always = always()
    }

    private struct Question: Hashable { var key: String?; var revision: Int }

    var body: some View {
        List {
            Group {
                if loader.isOld, let at = loader.at {
                    Label("Hors ligne : données du \(at.formatted(date: .abbreviated, time: .shortened))", systemImage: "wifi.slash").font(.footnote).foregroundStyle(.orange)
                }
                if let problem = loader.problem { ProblemRow(problem) }
                if loader.problem != nil || loader.isOld { TailscaleHint() }
                if let value = loader.value {
                    content(value)
                } else if loader.isLoading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
                always
            }
            .listRowBackground(CW.surface)
        }
        .scrollContentBackground(.hidden).background(CW.background)
        .task(id: Question(key: endpoint?.key, revision: model.revision)) { await loader.load(endpoint, from: model) }
        .refreshable { await loader.load(endpoint, from: model) }
    }
}

/// The label of a button that stops or ends something. A list gives its own
/// colour to the symbol, whatever the role of the button.
struct GraveLabel: View {
    let title: String, symbol: String
    init(_ title: String, _ symbol: String) { self.title = title; self.symbol = symbol }

    var body: some View { Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(.red) } }
}

struct ProblemRow: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Label(text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red) }
}

/// An iPhone runs one VPN at a time: installing an app with LocalDevVPN turns
/// Tailscale off, and the server seems to be gone.
struct TailscaleHint: View {
    @Environment(LabModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        if model.server?.isOnTailnet == true, model.link != .live {
            VStack(alignment: .leading, spacing: 8) {
                Label("Tailscale est peut-être éteint", systemImage: "network.slash").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text("Ce serveur ne répond qu’à travers Tailscale. L’iPhone n’accepte qu’un VPN à la fois : installer une app avec LocalDevVPN l’éteint. Rallumez-le, puis revenez ici.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Ouvrir Tailscale") {
                    openURL(URL(string: "tailscale://")!) { opened in
                        // Its page in the App Store has a button that opens it.
                        if !opened { openURL(URL(string: "https://apps.apple.com/app/id1470499037")!) }
                    }
                }.buttonStyle(.bordered)
            }
        }
    }
}

/// A form in a sheet, that closes when its action worked.
struct ActionForm<Content: View>: View {
    @Environment(LabModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var action = Action()
    let title: String
    let button: String
    var isReady = true
    var role: ButtonRole?
    let work: @MainActor (Client, WorkspaceAPI, UUID) async throws -> Void
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            Form {
                content
                if let problem = action.problem { ProblemRow(problem) }
                Section {
                    Button(role: role) {
                        Task { if await action.run(model, work) { dismiss() } }
                    } label: {
                        HStack {
                            Text(button).fontWeight(.semibold)
                            if action.isRunning { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(!isReady || action.isRunning)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .interactiveDismissDisabled(action.isRunning)
    }
}

/// Confirms an action. Its reason goes in the history.
struct ReasonForm: View {
    let title: String
    let explanation: String
    let button: String
    var role: ButtonRole?
    let work: @MainActor (Client, WorkspaceAPI, String) async throws -> Void
    @State private var reason = ""

    var body: some View {
        let clean = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        ActionForm(title: title, button: button, isReady: !clean.isEmpty, role: role) { client, api, _ in try await work(client, api, clean) } content: {
            Section { Text(explanation).font(.callout) }
            Section("Raison") { TextField("Pourquoi ?", text: $reason, axis: .vertical).lineLimit(2...5) }
        }
    }
}

/// A button for an action that needs no form.
struct ActionButton: View {
    @Environment(LabModel.self) private var model
    @State private var action = Action()
    let title: String
    let symbol: String
    let work: @MainActor (Client, WorkspaceAPI, UUID) async throws -> Void

    var body: some View {
        Button { Task { await action.run(model, work) } } label: {
            HStack {
                Label(title, systemImage: symbol)
                if action.isRunning { Spacer(); ProgressView() }
            }
        }
        .disabled(action.isRunning)
        if let problem = action.problem { ProblemRow(problem) }
    }
}

// MARK: Small things

extension Severity {
    var color: Color {
        switch self {
        case .critical: .purple
        case .high: .red
        case .medium: .orange
        case .low: .yellow
        case .info, .unknown: .gray
        }
    }
    var word: String { French.word(.severity, self) }
    static let shown: [Severity] = [.critical, .high, .medium, .low, .info]
}

extension RiskLevel {
    var color: Color {
        switch self {
        case .critical: .purple
        case .high: .red
        case .medium: .orange
        case .low: .yellow
        case .nothing: .green
        case .notAssessed, .unknown: .gray
        }
    }
    var word: String { French.word(.riskLevel, self) }
}

extension OperationState {
    var color: Color {
        switch self {
        case .running, .approved: .blue
        case .awaitingApproval, .cancelling: .orange
        case .completed: .green
        case .failed, .rejected: .red
        case .draft, .cancelled, .expired, .unknown: .gray
        }
    }
    var isOver: Bool { [.completed, .failed, .cancelled, .rejected, .expired].contains(self) }
}

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        // The word says it. The colour only helps.
        Text(text).font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.2), in: .capsule).overlay { Capsule().strokeBorder(color.opacity(0.6)) }
    }
}

/// A name on the left, and something that can be copied on the right.
struct Fact: View {
    let name: String
    let value: String
    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }
    init(_ name: String, _ date: Date?) { self.init(name, date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—") }

    var body: some View { LabeledContent(name) { Text(value).textSelection(.enabled).multilineTextAlignment(.trailing) } }
}

extension Date {
    var ago: String { formatted(.relative(presentation: .named)) }
}

func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n.formatted()) \(n < 2 ? one : many ?? one + "s")" }
#endif
