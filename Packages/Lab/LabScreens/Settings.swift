#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct HistoryView: View {
    @Environment(LabModel.self) private var model
    @State private var history = Loader<Page<AuditEvent>>()
    @State private var check: HistoryCheck?

    var body: some View {
        Loaded(loader: history, endpoint: model.api?.history) { page in
            Section {
                ActionButton(title: "Vérifier la chaîne", symbol: "link") { client, api, _ in check = try await client.checkHistory(of: api) }
                if let check {
                    Label(check.valid ? "Intact : \(plural(check.events, "événement"))" : "La chaîne est rompue : \(check.detail)", systemImage: check.valid ? "checkmark.seal" : "xmark.seal").foregroundStyle(check.valid ? .green : .red)
                }
            } footer: { Text("Chaque événement porte l’empreinte du précédent : une ligne changée se voit. Ce téléphone retient aussi où l’historique en était : si les dernières lignes disparaissent, il le dit.") }
            Section("Les 100 derniers") {
                ForEach(page.items, id: \.sequence) { e in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(French.word(.action, e.action) ?? e.action); Spacer(); if e.outcome != .succeeded { Badge(text: French.word(.auditOutcome, e.outcome), color: .orange) } }
                        Text("\(e.actor.kind == .human ? model.name(of: e.actor.id) : French.word(.principal, e.actor.kind)) · \(e.at.ago)").font(.footnote).foregroundStyle(.secondary)
                        if let reason = e.details["reason"], !reason.isEmpty { Text(reason).font(.footnote) }
                    }
                }
            }
        }
        .navigationTitle("Historique")
    }
}

struct SettingsView: View {
    @Environment(LabModel.self) private var model
    @State private var sessions = Loader<Page<OpenSession>>()
    @State private var rules = Loader<Page<Automation>>()
    @State private var isLeaving = false

    var body: some View {
        Loaded(loader: sessions, endpoint: API.sessions) { page in
            Section {
                Fact("Adresse", model.server?.url.absoluteString ?? "—")
                if let mark = model.server?.readableAuthority { Fact("Autorité", mark) }
                Fact("Connecté comme", model.user?.username ?? "—")
                if let role = model.role { Fact("Rôle", French.word(.role, role)) }
            } header: { Text("Serveur") } footer: { Text("La montre passe par l’iPhone. Elle peut regarder le labo et l’arrêter, jamais lancer ni approuver.") }
            WaitingFiles()
            if let r = rules.value?.items.filter({ $0.archivedAt == nil }), !r.isEmpty {
                Section("Règles automatiques") { ForEach(r, id: \.id) { RuleRow(rule: $0) } }
            }
            Section("Sessions ouvertes") {
                ForEach(page.items, id: \.id) { s in LabeledContent(s.device.isEmpty ? "Appareil inconnu" : s.device) { Text(s.current ? "celle-ci" : s.createdAt.ago) } }
            }
            Section {
                Button("Se déconnecter", role: .destructive) { isLeaving = true }
            } footer: { Text("L’iPhone oublie la session, les données gardées et les fichiers en attente.") }
        }
        .navigationTitle("Réglages du labo")
        .task(id: model.revision) { await rules.load(model.api?.automations, from: model) }
        .confirmationDialog(model.waiting.isEmpty ? "Se déconnecter ?" : "\(plural(model.waiting.count, "fichier attend", "fichiers attendent")) encore le serveur. Les supprimer et se déconnecter ?", isPresented: $isLeaving, titleVisibility: .visible) {
            Button("Se déconnecter", role: .destructive) { Task { await model.signOut() } }
        }
    }
}

private struct RuleRow: View {
    @Environment(LabModel.self) private var model
    @State private var action = Action()
    let rule: Automation

    var body: some View {
        Toggle(isOn: Binding { rule.enabled } set: { on in Task { await action.run(model) { client, api, _ in _ = try await client.call(api.set(rule, enabled: on)) } } }) {
            Text(rule.name)
            Text(rule.pausedReason.map { French.word(.paused, $0) } ?? French.word(.cause, rule.trigger.on.rawValue) ?? "").font(.footnote).foregroundStyle(.secondary)
        }
        .disabled(action.isRunning || !model.may(.operate))
        if let problem = action.problem { ProblemRow(problem) }
    }
}
#endif
