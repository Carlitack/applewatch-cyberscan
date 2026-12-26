#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct FindingsView: View {
    @Environment(LabModel.self) private var model
    @State private var findings = Loader<Page<Finding>>()
    @State private var severity: Severity?
    @State private var state: FindingState?

    var body: some View {
        // Without a state, those that are still open.
        Loaded(loader: findings, endpoint: model.api?.findings(state: state, severity: severity, open: state == nil)) { page in
            ForEach(page.items, id: \.id) { FindingRow(finding: $0) }
            if page.items.isEmpty { Text("Aucun constat. Cela ne dit rien des machines que personne n’a examinées.").foregroundStyle(.secondary) }
            if page.nextCursor != nil { Text("Les 100 plus récents. Les autres sont dans le dashboard.").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Constats")
        .toolbar {
            Menu("Filtrer", systemImage: severity == nil && state == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                Picker("Gravité", selection: $severity) {
                    Text("Toutes les gravités").tag(Severity?.none)
                    ForEach(Severity.shown, id: \.self) { Text($0.word).tag(Severity?.some($0)) }
                }
                Picker("État", selection: $state) {
                    Text("Ouverts").tag(FindingState?.none)
                    ForEach([FindingState.suspected, .confirmed, .dismissed, .resolved], id: \.self) { Text(French.word(.findingState, $0)).tag(FindingState?.some($0)) }
                }
            }
        }
    }
}

private struct FindingRow: View {
    @Environment(LabModel.self) private var model
    let finding: Finding

    var body: some View {
        NavigationLink(value: Place.finding(finding.id)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) { Text(French.text(finding.title)).fontWeight(.medium); Spacer(); Badge(text: finding.severity.word, color: finding.severity.color) }
                Text("\(model.name(of: finding.assetId)) · \(French.word(.findingState, finding.state)) · \(finding.firstSeenAt.ago)").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct FindingView: View {
    @Environment(LabModel.self) private var model
    @State private var finding = Loader<DetailedFinding>()
    @State private var decision: FindingState?
    let id: String

    var body: some View {
        Loaded(loader: finding, endpoint: model.api?.finding(id)) { f in
            Section {
                HStack { Badge(text: f.severity.word, color: f.severity.color); Badge(text: French.word(.findingState, f.state), color: .gray) }
                Text(French.text(f.detail)).textSelection(.enabled)
            }
            if !f.remediation.isEmpty { Section("Que faire") { Text(French.text(f.remediation)).textSelection(.enabled) } }
            Section("Ce que l’on sait") {
                NavigationLink(value: Place.asset(f.assetId)) { LabeledContent("Machine") { Text(model.name(of: f.assetId)) } }
                Fact("Confiance", French.word(.confidence, f.confidence))
                Fact("Exploitation", French.word(.exploitability, f.exploitability))
                Fact("Première fois", f.firstSeenAt)
                Fact("Dernière fois", f.lastSeenAt)
                if let gone = f.clearedAt { Fact("Disparu", gone) }
                Fact("Règle", f.rule)
            }
            if !f.techniques.isEmpty {
                Section("Techniques ATT&CK") { ForEach(f.techniques, id: \.self) { t in NavigationLink(t, value: Place.technique(t)) } }
            }
            Section("Ce qui le prouve") {
                ForEach(f.observationIds, id: \.self) { o in NavigationLink("Observation …\(o.suffix(8))", value: Place.observation(o)) }
                ForEach(f.evidenceIds, id: \.self) { e in NavigationLink("Preuve …\(e.suffix(8))", value: Place.evidence(e)) }
            }
            if let d = f.decision { Section("Décision") { Text(d.reason); Text("\(model.name(of: d.by)) · \(d.at.ago)").font(.footnote).foregroundStyle(.secondary) } }
            if model.may(.analyse) {
                Section("Décider") {
                    ForEach([FindingState.confirmed, .dismissed, .resolved, .suspected].filter { $0 != f.state }, id: \.self) { s in
                        Button(Self.verbs[s] ?? "") { decision = s }
                    }
                }
                AskSection(task: .explainFinding, subject: id)
            }
        }
        .navigationTitle(finding.value.map { French.text($0.title) } ?? "Constat")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $decision) { new in
            ReasonForm(title: Self.verbs[new] ?? "", explanation: "La raison reste dans l’historique, avec votre nom.", button: "Enregistrer la décision") { client, api, reason in
                finding.set(try await client.call(api.decide(id, new, reason: reason)))
            }
        }
    }

    private static let verbs: [FindingState: String] = [.confirmed: "Confirmer", .dismissed: "Écarter", .resolved: "Marquer comme résolu", .suspected: "Remettre à examiner"]
}

extension FindingState: Identifiable { public var id: String { rawValue } }
#endif
