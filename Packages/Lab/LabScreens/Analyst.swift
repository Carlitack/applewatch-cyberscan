#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct AnalystView: View {
    @Environment(LabModel.self) private var model
    @State private var analyses = Loader<Page<AiAnalysis>>()
    @State private var providers = Loader<AiProviders>()

    var body: some View {
        Loaded(loader: analyses, endpoint: model.api?.analyses()) { page in
            Section {
                ForEach(providers.value?.items ?? [], id: \.name) { p in
                    LabeledContent(French.word(.aiLocation, p.location)) {
                        Text(p.location == .device ? PhoneModel().obstacle ?? "Prête" : p.available ? p.model : "Non configurée").foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Qui peut répondre") } footer: { Text("Une IA lit et propose. Elle ne peut rien lancer, rien approuver et rien modifier. Posez-lui une question depuis un constat, une machine ou une preuve.") }
            Section("Réponses") {
                ForEach(page.items, id: \.id) { AnalysisRow(analysis: $0) }
                if page.items.isEmpty { Text("Aucune question pour l’instant.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Analyste IA")
        .task { await providers.load(model.api?.providers, from: model) }
    }
}

private struct AnalysisRow: View {
    let analysis: AiAnalysis

    var body: some View {
        NavigationLink(value: Place.analysis(analysis.id)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(French.word(.aiTask, analysis.task)).fontWeight(.medium)
                Text("\(French.word(.aiState, analysis.state)) · \(French.word(.aiLocation, analysis.location)) · \(analysis.requestedAt.ago)").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// Asks an AI about what is on screen.
struct AskSection: View {
    @Environment(LabModel.self) private var model
    @State private var analyses = Loader<Page<AiAnalysis>>()
    @State private var providers = Loader<AiProviders>()
    @State private var action = Action()
    @State private var asked: String?
    let task: AiTask
    let subject: String

    var body: some View {
        Section {
            ForEach((analyses.value?.items ?? []).prefix(3), id: \.id) { AnalysisRow(analysis: $0) }
            Menu {
                ForEach((providers.value?.items ?? []).filter(\.available), id: \.name) { p in
                    Button(French.word(.aiLocation, p.location)) {
                        Task { await action.run(model) { client, api, key in asked = try await client.call(api.ask(task, about: subject, provider: p.name), key: key).id } }
                    }
                }
            } label: { Label(French.word(.aiTask, task), systemImage: "sparkles") }
                .disabled(action.isRunning)
            if let problem = action.problem { ProblemRow(problem) }
        } header: { Text("Analyste IA") }
        .navigationDestination(item: $asked) { AnalysisView(id: $0) }
        .task(id: model.revision) {
            await analyses.load(model.api?.analyses(about: subject), from: model)
            await providers.load(model.api?.providers, from: model)
        }
    }
}

struct AnalysisView: View {
    @Environment(LabModel.self) private var model
    @State private var analysis = Loader<AiAnalysis>()
    @State private var prompt = Loader<AiPrompt>()
    @State private var isReading = false
    let id: String

    private var aliases: [String: String] { prompt.value?.aliases ?? [:] }

    var body: some View {
        Loaded(loader: analysis, endpoint: model.api?.analysis(id)) { a in
            Section {
                Fact("État", French.word(.aiState, a.state))
                Fact("Répond", "\(French.word(.aiLocation, a.location))\(a.answeredBy.isEmpty ? "" : " · \(a.answeredBy)")")
                if a.removedSecrets > 0 { Fact("Secrets retirés du texte", a.removedSecrets.formatted()) }
                if a.omittedItems > 0 { Fact("Éléments trop longs, laissés de côté", a.omittedItems.formatted()) }
                if prompt.value != nil { Button("Lire le texte exact que l’IA reçoit") { isReading = true } }
            }
            switch a.state {
            case .awaitingConsent: Consent(analysis: a, prompt: prompt.value) { analysis.set($0) }
            case .awaitingDevice: OnDevice(analysis: a) { analysis.set($0) }
            case .queued, .running: Section { HStack { ProgressView(); Text("L’IA lit les données…") } }
            case .failed: Section("Échec") { Text(a.error.map { French.word(.problem, $0.code) ?? $0.detail } ?? "Sans raison connue.").foregroundStyle(.red) }
            case .done, .cancelled, .unknown: EmptyView()
            }
            if let r = a.result { Result(analysis: a, result: r, aliases: aliases) }
            if [.awaitingConsent, .awaitingDevice, .queued, .running].contains(a.state), model.may(.analyse) {
                Section { ActionButton(title: "Annuler la question", symbol: "xmark") { client, api, _ in analysis.set(try await client.call(api.cancel(analysis: id))) } }
            }
        }
        .navigationTitle(analysis.value.map { French.word(.aiTask, $0.task) } ?? "Analyse")
        .navigationBarTitleDisplayMode(.inline)
        .task { await prompt.load(model.api?.prompt(of: id), from: model) }
        .sheet(isPresented: $isReading) {
            NavigationStack {
                ScrollView {
                    if let p = prompt.value { Text(p.system + "\n\n———\n\n" + p.user).font(.footnote.monospaced()).textSelection(.enabled).padding() }
                }
                .navigationTitle("Texte envoyé")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Fermer") { isReading = false } }
            }
        }
    }
}

/// Nothing goes to a remote AI before the person read what goes, and said yes.
private struct Consent: View {
    let analysis: AiAnalysis
    let prompt: AiPrompt?
    let done: (AiAnalysis) -> Void
    @State private var hasRead = false

    var body: some View {
        Section {
            Label("Ce texte sortira de chez vous, vers une IA distante : \(analysis.model).", systemImage: "paperplane").foregroundStyle(.orange)
            if let prompt {
                DisclosureGroup("Le texte, mot pour mot (\(prompt.user.count.formatted()) caractères)") { Text(prompt.user).font(.caption.monospaced()).textSelection(.enabled) }
                if !prompt.aliases.isEmpty { Text("\(plural(prompt.aliases.count, "nom ou adresse remplacé", "noms ou adresses remplacés")) par des alias.").font(.footnote).foregroundStyle(.secondary) }
                Toggle("J’ai lu ce texte et j’accepte de l’envoyer", isOn: $hasRead)
                if hasRead {
                    ActionButton(title: "Envoyer", symbol: "paperplane") { client, api, _ in done(try await client.call(api.consent(to: prompt, of: analysis.id))) }
                }
            }
        } header: { Text("Votre accord") } footer: { Text("L’accord vaut pour ce texte et pour cette question seulement.") }
    }
}

private struct OnDevice: View {
    let analysis: AiAnalysis
    let done: (AiAnalysis) -> Void
    private let apple = PhoneModel()

    var body: some View {
        Section {
            if let obstacle = apple.obstacle { Label(obstacle, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } else {
                ActionButton(title: "Répondre avec l’IA de cet iPhone", symbol: "apple.intelligence") { client, api, _ in done(try await client.answer(analysis, in: api, with: apple)) }
            }
        } footer: { Text("Le modèle d’Apple tourne sur l’iPhone. Il est petit : vérifiez ce qu’il dit.") }
    }
}

private struct Result: View {
    let analysis: AiAnalysis
    let result: AiResult
    let aliases: [String: String]

    var body: some View {
        if !analysis.warnings.isEmpty {
            Section("À vérifier avant de croire cette réponse") {
                ForEach(analysis.warnings, id: \.self) { w in Label("\(French.word(.aiWarning, w.kind)) : \(w.value)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
        }
        Section("Résumé") { Text(reveal(result.summary, aliases)).textSelection(.enabled) }
        Section("Affirmations") {
            ForEach(Array(result.claims.enumerated()), id: \.offset) { _, c in
                VStack(alignment: .leading, spacing: 5) {
                    Text(reveal(c.statement, aliases))
                    HStack { Badge(text: French.word(.claimKind, c.kind), color: c.kind == .fact ? .green : .gray); Text("confiance \(French.word(.confidence, c.confidence).lowercased())").font(.caption).foregroundStyle(.secondary) }
                    Sources(names: c.evidence, analysis: analysis)
                }
            }
        }
        if !result.nextSteps.isEmpty {
            Section("Suites proposées") {
                ForEach(Array(result.nextSteps.enumerated()), id: \.offset) { _, s in
                    VStack(alignment: .leading, spacing: 5) { Text(reveal(s.action, aliases)).fontWeight(.medium); Text(reveal(s.reason, aliases)).font(.footnote).foregroundStyle(.secondary); Sources(names: s.evidence, analysis: analysis) }
                }
            }
        }
        if !result.limitations.isEmpty { Section("Ce que l’IA ne sait pas") { ForEach(result.limitations, id: \.self) { Text(reveal($0, aliases)).font(.footnote) } } }
    }
}

/// Leads from a claim to what it relies on.
private struct Sources: View {
    let names: [String]
    let analysis: AiAnalysis

    var body: some View {
        ForEach(analysis.sources.filter { names.contains($0.item) }, id: \.item) { s in
            if let place = Self.place(s) { NavigationLink(value: place) { Text("Source \(s.item)").font(.footnote) } } else { Text("Source \(s.item)").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private static func place(_ s: AiAnalysis.Source) -> Place? {
        switch s.type {
        case "finding": .finding(s.id)
        case "asset", "risk": .asset(s.id)
        case "observation": .observation(s.id)
        case "evidence", "signal": .evidence(s.id)
        default: s.type.hasPrefix("capture") ? .evidence(s.id) : nil
        }
    }
}
#endif
