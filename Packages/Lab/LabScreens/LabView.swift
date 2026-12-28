#if os(iOS)
import BluetoothAnalyzer
import CyberDesign
import LabClient
import LabCore
import LabEngine
import LabLink
import SwiftUI
import WatchBridge

/// The lab in the app: a server of the person, its agents, and what they know.
@Observable
public final class Lab {
    /// Nil when what the phone kept cannot be read. It is not erased behind the
    /// back of the person, and the rest of the app works.
    let model: LabModel?
    let obstacle: String?
    /// What a link asked for. Any page can hold such a link: the person decides.
    var proposed: Server?

    public init(testing: Bool) {
        do {
            model = LabModel(secrets: testing ? MemorySecrets() : Keychain(), store: try PhoneStore.open(inMemory: testing))
            obstacle = nil
        } catch {
            model = nil
            obstacle = error.localizedDescription
        }
    }

    public var isPaired: Bool { model.map { $0.phase != .unpaired } ?? false }
    /// Somebody who may add evidence is signed in.
    public var canKeep: Bool { model.map { $0.phase == .ready && $0.may(.analyse) } ?? false }

    /// The app is on screen.
    public func wake() { Task { await model?.start(quietly: true) } }
    /// The system stops the network of an app that is not on screen.
    public func rest() { model?.pause() }

    /// Reads a link of the dashboard, such as the one in its QR code.
    public func open(_ url: URL) {
        do { proposed = try Server(pairing: url.absoluteString) } catch { model?.message = error.localizedDescription }
    }

    /// Puts a file in the vault, and says what happened.
    public func keep(_ file: Data, named name: String, note: String, collectedAt: Date = Date()) async -> String {
        guard let model else { return obstacle ?? "" }
        do {
            return try await model.keep(file, named: name, note: note, collectedAt: collectedAt) ? "« \(name) » est dans le coffre du labo."
                : "Le serveur du labo ne répond pas. « \(name) » attend sur l’iPhone et partira tout seul."
        } catch { return error.localizedDescription }
    }

    /// Puts what the radar of the iPhone heard in the vault.
    public func keep(heard: [TrackedPeripheral]) async -> String {
        let sweep = BluetoothSweep(of: heard, recorder: "iPhone")
        do {
            return await keep(try sweep.file(), named: sweep.fileName, note: "Écoute Bluetooth faite avec l’iPhone", collectedAt: sweep.startedAt)
        } catch { return error.localizedDescription }
    }

    // MARK: Watch

    /// The watch gets what changed.
    public func onChange(_ send: @escaping (WatchMessage) -> Void) {
        model?.onChange = { if let message = try? $0.wrapped() { send(message) } }
    }

    /// Answers the watch.
    public func answer(_ message: WatchMessage) async -> WatchMessage? {
        do {
            guard let order = try message.lab() else { return nil }
            guard let model else { return WatchMessage(module: message.module, payload: .failure(obstacle ?? "")) }
            return try await model.handle(order)?.wrapped()
        } catch { return WatchMessage(module: message.module, payload: .failure(error.localizedDescription)) }
    }
}

extension View {
    /// Gives the lab to every screen. It goes around the whole app: a page that a
    /// navigation opens does not get what its first page has.
    public func lab(_ lab: Lab) -> some View { environment(lab).environment(lab.model) }

    /// What the lab says from any screen. It goes on what the person sees only
    /// when the app is unlocked.
    public func labNotices(_ lab: Lab) -> some View { modifier(Notices(lab: lab)) }
}

private struct Notices: ViewModifier {
    @Bindable var lab: Lab

    func body(content: Content) -> some View {
        content
            .sheet(item: $lab.proposed) { server in NavigationStack { ConfirmServerView(server: server) } }
            .alert("Labo", isPresented: Binding { lab.model?.message != nil } set: { if !$0 { lab.model?.message = nil } }) {
                Button("OK") {}
            } message: { Text(lab.model?.message ?? "") }
    }
}

/// The first page of the lab. It lives in the navigation of the app.
public struct LabView: View {
    @Environment(Lab.self) private var lab
    public init() {}

    public var body: some View {
        if let model = lab.model {
            Group {
                switch model.phase {
                case .unpaired: PairView()
                case .signedOut: SignInView()
                case .ready: OverviewView()
                }
            }
            .scrollContentBackground(.hidden).background(CW.background)
            .task { if model.phase == .ready { await model.start() } }
        } else {
            // The store is not erased behind the back of the person.
            ContentUnavailableView("Les données du labo sont illisibles", systemImage: "externaldrive.badge.xmark", description: Text(lab.obstacle ?? ""))
        }
    }
}

/// The lab in one row.
public struct LabRow: View {
    @Environment(Lab.self) private var lab
    public init() {}

    public var body: some View {
        if let model = lab.model { Row(model: model) }
    }

    private struct Row: View {
        let model: LabModel
        @State private var summary = Loader<Summary>()

        var body: some View {
            NavigationLink { LabView() } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.workspace.map { "Labo : \($0.name)" } ?? "Labo").font(.headline)
                        Text(state).font(.caption).foregroundStyle(CW.secondary)
                    }
                } icon: { Image(systemName: "server.rack").foregroundStyle(color) }
            }
            .task(id: model.revision) { await summary.load(model.api?.summary, from: model) }
            .onChange(of: model.workspace?.id) { Task { await summary.load(model.api?.summary, from: model) } }
        }

        private var grave: Int { (summary.value?.openFindings.critical ?? 0) + (summary.value?.openFindings.high ?? 0) }
        private var color: Color { model.phase != .ready || summary.value == nil ? CW.secondary : grave > 0 ? CW.orange : CW.green }
        private var state: String {
            switch model.phase {
            case .unpaired: return "Relier mon serveur"
            case .signedOut: return "Connexion nécessaire"
            case .ready:
                guard let s = summary.value else { return summary.problem == nil ? "Lecture…" : model.server?.isOnTailnet == true ? "Serveur injoignable : Tailscale est allumé ?" : "Serveur injoignable" }
                var parts = [grave == 0 ? "aucun constat grave" : plural(grave, "constat grave", "constats graves")]
                if s.operations.awaitingApproval > 0 { parts.append("\(s.operations.awaitingApproval) à approuver") }
                if s.agents.offline > 0 { parts.append(plural(s.agents.offline, "agent hors ligne", "agents hors ligne")) }
                if summary.isOld, let at = summary.at { parts.append("données \(at.ago)") }
                return parts.joined(separator: " · ")
            }
        }
    }
}

/// Where a tap leads, from any screen.
enum Place: Hashable {
    case asset(String), finding(String), operation(String), scope(String), agent(String), evidence(String), analysis(String), report(Report)
    case observation(String), vulnerability(String), technique(String)
}

/// A row that opens a page. The app opens its own pages this way too: links by
/// value did not always work once a page was opened by the other kind of link.
struct Open<Content: View>: View {
    private let place: Place
    private let content: Content

    init(_ place: Place, @ViewBuilder label: () -> Content) {
        self.place = place
        content = label()
    }

    var body: some View { NavigationLink { PlaceView(place: place) } label: { content } }
}

extension Open where Content == Text {
    init(_ title: String, _ place: Place) { self.init(place) { Text(title) } }
}

struct PlaceView: View {
    let place: Place

    var body: some View {
        switch place {
        case .asset(let id): AssetView(id: id)
        case .finding(let id): FindingView(id: id)
        case .operation(let id): OperationView(id: id)
        case .scope(let id): ScopeView(id: id)
        case .agent(let id): AgentView(id: id)
        case .evidence(let id): EvidenceView(id: id)
        case .analysis(let id): AnalysisView(id: id)
        case .report(let report): ReportView(report: report)
        case .observation(let id): ObservationView(id: id)
        case .vulnerability(let id): VulnerabilityView(id: id)
        case .technique(let id): TechniqueView(id: id)
        }
    }
}

/// The parts of the lab.
struct Doors: View {
    @Environment(LabModel.self) private var model

    var body: some View {
        NavigationLink { SetupView() } label: { Label("Tout régler", systemImage: "wand.and.stars") }
        NavigationLink { AssetsView() } label: { Label("Machines", systemImage: "desktopcomputer") }
        NavigationLink { FindingsView() } label: { Label("Constats", systemImage: "exclamationmark.shield") }
        NavigationLink { OperationsView() } label: { Label("Opérations", systemImage: "play.square.stack") }
        NavigationLink { ScopesView() } label: { Label("Périmètres", systemImage: "scope") }
        NavigationLink { AgentsView() } label: { Label("Agents", systemImage: "cpu") }
        NavigationLink { EvidenceListView() } label: { Label("Preuves", systemImage: "archivebox").badge(model.waiting.count) }
        NavigationLink { ReportsView() } label: { Label("Rapports", systemImage: "doc.richtext") }
        NavigationLink { AnalystView() } label: { Label("Analyste IA", systemImage: "sparkles") }
        NavigationLink { NetworkView() } label: { Label("Réseau du labo", systemImage: "point.3.connected.trianglepath.dotted") }
        NavigationLink { IntelligenceView() } label: { Label("Menaces", systemImage: "eye.trianglebadge.exclamationmark") }
        NavigationLink { HistoryView() } label: { Label("Historique", systemImage: "clock.arrow.circlepath") }
        NavigationLink { SettingsView() } label: { Label("Réglages du labo", systemImage: "gearshape") }
    }
}
#endif
