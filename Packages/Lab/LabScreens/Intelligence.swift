#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct IntelligenceView: View {
    @Environment(LabModel.self) private var model
    @State private var indicators = Loader<Page<Indicator>>()
    @State private var feeds = Loader<Feeds>()
    @State private var found = Loader<Page<Technique>>()
    @State private var search = ""
    @State private var isAdding = false

    /// A CVE number opens its page. Anything else searches the techniques.
    private var cve: String? {
        let text = search.trimmingCharacters(in: .whitespaces).uppercased()
        return text.wholeMatch(of: /CVE-\d{4}-\d{4,}/) == nil ? nil : text
    }

    var body: some View {
        Loaded(loader: indicators, endpoint: model.api?.indicators) { page in
            if let cve { Section { NavigationLink("Ouvrir \(cve)", value: Place.vulnerability(cve)) } }
            else if !search.isEmpty {
                Section("Techniques ATT&CK") {
                    if let problem = found.problem { ProblemRow(problem) }
                    ForEach(found.value?.items ?? [], id: \.id) { t in
                        NavigationLink(value: Place.technique(t.id)) { VStack(alignment: .leading) { Text(t.name); Text(t.id).font(.footnote.monospaced()).foregroundStyle(.secondary) } }
                    }
                    if found.value?.items.isEmpty == true { Text("Aucune.").foregroundStyle(.secondary) }
                }
            }
            Section {
                ForEach(page.items, id: \.id) { i in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(i.value).font(.callout.monospaced()).textSelection(.enabled)
                        Text("\(French.word(.indicatorKind, i.kind)) · \(i.source) · jusqu’au \(i.expiresAt.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(.secondary)
                        if !i.note.isEmpty { Text(i.note).font(.footnote) }
                    }
                    .swipeActions {
                        if model.may(.analyse) {
                            Button("Retirer", role: .destructive) {
                                Task { await Action().run(model) { client, api, _ in _ = try await client.call(api.forget(indicator: i.id)) } }
                            }
                        }
                    }
                }
                if page.items.isEmpty { Text("Aucun indicateur surveillé.").foregroundStyle(.secondary) }
            } header: { Text("Indicateurs surveillés") } footer: { Text("Le serveur les cherche dans les preuves. Rien n’est envoyé ailleurs.") }
            if let f = feeds.value {
                Section("Sources publiques") {
                    ForEach(f.items, id: \.name) { i in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(i.name)
                            Text(i.error.isEmpty ? "\(plural(i.entries, "entrée")) · vérifiée \(i.checkedAt.ago)" : i.error).font(.footnote).foregroundStyle(i.error.isEmpty && !i.stale ? Color.secondary : .orange)
                        }
                    }
                    if !f.enabled { Text("Le serveur ne télécharge aucune source.").foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Menaces")
        .searchable(text: $search, prompt: "CVE, ou technique ATT&CK")
        .toolbar { if model.may(.analyse) { Button("Surveiller", systemImage: "plus") { isAdding = true } } }
        .sheet(isPresented: $isAdding) { NewIndicatorForm() }
        .task { await feeds.load(API.feeds, from: model) }
        .task(id: search) {
            guard cve == nil, search.count >= 2, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            await found.load(API.techniques(search), from: model)
        }
    }
}

private struct NewIndicatorForm: View {
    @State private var kind = Indicator.Kind.ip
    @State private var value = ""
    @State private var source = ""
    @State private var note = ""
    @State private var expires = Date().addingTimeInterval(90 * 86400)

    var body: some View {
        ActionForm(title: "Surveiller un indicateur", button: "Surveiller", isReady: !value.isEmpty && !source.isEmpty) { client, api, key in
            _ = try await client.call(api.watch(.init(kind: kind, value: value.trimmingCharacters(in: .whitespaces), source: source, note: note, expiresAt: expires)), key: key)
        } content: {
            Section {
                Picker("Nature", selection: $kind) { ForEach([Indicator.Kind.ip, .domain, .sha256], id: \.self) { Text(French.word(.indicatorKind, $0)) } }
                TextField("Valeur", text: $value).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced())
                TextField("Source : qui le signale ?", text: $source)
                TextField("Note", text: $note, axis: .vertical)
                DatePicker("Oublier le", selection: $expires, in: Date()..., displayedComponents: .date)
            }
        }
    }
}

struct VulnerabilityView: View {
    @State private var vulnerability = Loader<KnownVulnerability>()
    let id: String

    var body: some View {
        Loaded(loader: vulnerability, endpoint: API.vulnerability(id)) { v in
            Section { Text(v.summary.isEmpty ? "Pas de description." : v.summary).textSelection(.enabled) }
            Section("À quel point c’est grave") {
                Fact("CVSS", v.cvssScore.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "inconnu")
                Fact("Probabilité d’exploitation (EPSS)", v.epss.map { $0.formatted(.percent.precision(.fractionLength(1))) } ?? "inconnue")
                Fact("Code d’exploitation public", v.publicExploit ? "oui" : "aucun connu")
                if v.exploited { Label("Des attaquants l’utilisent\(v.exploitedSince.map { " depuis le \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")", systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                if v.ransomware { Label("Utilisée par des rançongiciels", systemImage: "lock.doc").foregroundStyle(.red) }
            }
            if !v.requiredAction.isEmpty { Section("Ce que demande la CISA") { Text(v.requiredAction) } }
            if !v.cvssVector.isEmpty { Section("Vecteur") { Text(v.cvssVector).font(.footnote.monospaced()).textSelection(.enabled) } }
        }
        .navigationTitle(id)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TechniqueView: View {
    @State private var technique = Loader<PublishedTechnique>()
    let id: String

    var body: some View {
        Loaded(loader: technique, endpoint: API.technique(id)) { t in
            Section {
                Text(t.name).font(.headline)
                Fact("Tactiques", t.tactics.joined(separator: ", "))
                Fact("Systèmes", t.platforms.joined(separator: ", "))
                if let page = URL(string: t.url), page.scheme == "https" { Link("La page de MITRE", destination: page) }
            }
            Section("Détectée ici par") {
                ForEach(t.detections, id: \.self) { Text($0).font(.callout.monospaced()) }
                if t.detections.isEmpty { Text("Aucune règle de détection ne la voit.").foregroundStyle(.orange) }
            }
            Section {
                ForEach(t.published, id: \.id) { a in
                    VStack(alignment: .leading, spacing: 3) { Text(a.name); Text(a.platforms.joined(separator: ", ") + (a.elevated ? " · demande des droits" : "")).font(.footnote).foregroundStyle(.secondary) }
                }
                if t.published.isEmpty { Text("Aucun.").foregroundStyle(.secondary) }
            } header: { Text("Tests publiés (Atomic Red Team)") } footer: { Text("L’app en montre le titre. Elle ne les télécharge pas et ne les lance pas.") }
        }
        .navigationTitle(id)
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
