#if os(iOS)
import Charts
import LabEngine
import LabCore
import SwiftUI

struct OverviewView: View {
    @Environment(LabModel.self) private var model
    @State private var summary = Loader<Summary>()
    @State private var isStopping = false
    /// Said once the form is gone: the system shows no alert under a sheet.
    @State private var outcome: String?

    var body: some View {
        Loaded(loader: summary, endpoint: model.api?.summary) { s in
            Section {
                let levels: [(RiskLevel, Int)] = [(.critical, s.assetsByLevel.critical), (.high, s.assetsByLevel.high), (.medium, s.assetsByLevel.medium),
                                                  (.low, s.assetsByLevel.low), (.nothing, s.assetsByLevel.none), (.notAssessed, s.assetsByLevel.notAssessed)]
                ForEach(levels.filter { $0.1 > 0 }, id: \.0) { level, count in
                    LabeledContent { Text(count.formatted()).fontWeight(.semibold) } label: { Label(level.word, systemImage: "circle.fill").labelStyle(Dot(color: level.color)) }
                }
            } header: { Text("Machines par niveau de risque") }
            if !s.urgent.isEmpty {
                Section("À traiter d’abord") {
                    ForEach(s.urgent, id: \.assetId) { a in
                        NavigationLink(value: Place.asset(a.assetId)) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text(a.name).fontWeight(.medium); Spacer(); Badge(text: a.level.word, color: a.level.color) }
                                if let worst = a.worst { Text(French.text(worst)).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                            }
                        }
                    }
                }
            }
            Section("Nouveaux constats") {
                NewFindings(days: s.newFindings).frame(height: 160)
                Fact("À examiner", s.toReview.formatted())
            }
            Section("Agents et opérations") {
                Fact("Agents en ligne", "\(s.agents.online) sur \(s.agents.online + s.agents.offline)")
                Fact("Opérations en cours", s.operations.active.formatted())
                Fact("À approuver", s.operations.awaitingApproval.formatted())
                Fact("Règles en pause", s.pausedAutomations.formatted())
            }
            if !model.recent.isEmpty {
                Section("À l’instant") {
                    ForEach(model.recent.prefix(6), id: \.id) { e in
                        LabeledContent(French.word(.action, e.type) ?? e.type) { Text(e.occurredAt.ago) }.font(.footnote)
                    }
                }
            }
        } always: {
            Section("Ouvrir") { Doors() }
            Section { LinkState().font(.footnote) }
            if model.may(.operate) {
                Section {
                    Button("Arrêt d’urgence", systemImage: "octagon.fill", role: .destructive) { isStopping = true }
                } footer: { Text("Annule toutes les opérations de l’espace et met ses règles automatiques en pause.") }
            }
        }
        .navigationTitle(model.workspace?.name ?? "Labo")
        .toolbar {
            if model.workspaces.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Espace", systemImage: "square.stack.3d.up") {
                        ForEach(model.workspaces, id: \.id) { w in Button(w.name) { model.choose(w) }.disabled(w.id == model.workspace?.id) }
                    }
                }
            }
        }
        .overlay { if model.workspaces.isEmpty, model.user != nil { ContentUnavailableView("Aucun espace", systemImage: "square.stack.3d.up.slash", description: Text("Créez un espace dans le dashboard, ou demandez à y être ajouté.")) } }
        .sheet(isPresented: $isStopping) { model.message = outcome; outcome = nil } content: {
            ReasonForm(title: "Arrêt d’urgence", explanation: "Les agents reçoivent l’ordre d’arrêter leurs tâches. Les règles restent en pause jusqu’à ce que vous les relanciez.",
                       button: "Tout arrêter", role: .destructive) { client, api, reason in
                let s = try await client.call(api.emergencyStop(reason: reason))
                outcome = "\(plural(s.cancelled + s.cancelling, "opération arrêtée", "opérations arrêtées")), \(plural(s.paused, "règle")) en pause."
            }
        }
    }
}

struct Dot: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8) { configuration.icon.foregroundStyle(color).imageScale(.small); configuration.title } }
}

/// Whether what is on screen follows the server.
struct LinkState: View {
    @Environment(LabModel.self) private var model

    var body: some View {
        switch model.link {
        case .live: Label("En direct", systemImage: "bolt.fill").foregroundStyle(.green)
        case .connecting: Label("Connexion", systemImage: "bolt.badge.clock").foregroundStyle(.secondary)
        case .lost: Label("Hors ligne", systemImage: "wifi.slash").foregroundStyle(.orange)
        }
    }
}

private struct NewFindings: View {
    let days: [Summary.NewFinding]

    private struct Bar: Identifiable {
        var day: String, severity: Severity, count: Int
        var id: String { day + severity.rawValue }
    }
    /// « 26/12 » for 2026-12-26.
    private static func label(_ day: String) -> String { day.split(separator: "-").dropFirst().reversed().joined(separator: "/") }
    /// Today and a few days before: one label for each day would not fit.
    private var marks: [String] { stride(from: days.count - 1, through: 0, by: -max(1, days.count / 4)).map { Self.label(days[$0].day) } }
    private var bars: [Bar] {
        days.flatMap { d in
            [(Severity.critical, d.critical), (.high, d.high), (.medium, d.medium), (.low, d.low), (.info, d.info)].map { Bar(day: Self.label(d.day), severity: $0.0, count: $0.1) }
        }
    }

    var body: some View {
        if days.isEmpty || bars.allSatisfy({ $0.count == 0 }) {
            Text("Aucun ces derniers jours.").foregroundStyle(.secondary)
        } else {
            Chart(bars) { b in
                BarMark(x: .value("Jour", b.day), y: .value("Constats", b.count)).foregroundStyle(by: .value("Gravité", b.severity.word))
            }
            .chartForegroundStyleScale(domain: Severity.shown.map(\.word), range: Severity.shown.map(\.color))
            .chartXAxis { AxisMarks(values: marks) }
        }
    }
}
#endif
