#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct AssetsView: View {
    @Environment(LabModel.self) private var model
    @State private var ranking = Loader<Ranking>()
    @State private var search = ""
    @State private var isAdding = false

    var body: some View {
        Loaded(loader: ranking, endpoint: model.api?.risks) { r in
            let shown = r.items.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            ForEach(shown, id: \.assetId) { a in
                NavigationLink(value: Place.asset(a.assetId)) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(a.name).fontWeight(.medium); Spacer(); Badge(text: a.level.word, color: a.level.color) }
                        Text("\(French.word(.assetKind, a.kind)) · \(plural(a.openFindings, "constat")) · importance \(French.word(.criticality, a.criticality).lowercased())")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if shown.isEmpty { Text(search.isEmpty ? "Aucune machine. Installez un agent, ou ajoutez-en une à la main." : "Aucune machine de ce nom.").foregroundStyle(.secondary) }
            if r.omitted > 0 { Text("\(plural(r.omitted, "autre machine", "autres machines")) dans le dashboard.").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Machines")
        .searchable(text: $search, prompt: "Nom")
        .toolbar { if model.may(.operate) { Button("Ajouter", systemImage: "plus") { isAdding = true } } }
        .sheet(isPresented: $isAdding) { NewAssetForm() }
    }
}

private struct NewAssetForm: View {
    @State private var name = ""
    @State private var kind = AssetKind.host
    @State private var criticality = Criticality.medium
    @State private var address = ""

    var body: some View {
        ActionForm(title: "Nouvelle machine", button: "Ajouter", isReady: !name.isEmpty) { client, api, key in
            let identifier = Asset.Identifier(typed: address)
            _ = try await client.call(api.create(.init(name: name, kind: kind, criticality: criticality, identifiers: identifier.map { [$0] } ?? [])), key: key)
        } content: {
            Section {
                TextField("Nom", text: $name)
                Picker("Nature", selection: $kind) { ForEach(AssetKind.allCases, id: \.self) { Text(French.word(.assetKind, $0)) } }
                Picker("Importance", selection: $criticality) { CriticalityChoices() }
                TextField("Adresse IP, MAC ou nom réseau", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled()
            } footer: { Text("L’adresse permet de la reconnaître quand un agent la voit.") }
        }
    }
}

private struct CriticalityChoices: View {
    var body: some View { ForEach([Criticality.low, .medium, .high, .critical], id: \.self) { Text(French.word(.criticality, $0)) } }
}

struct AssetView: View {
    @Environment(LabModel.self) private var model
    @State private var asset = Loader<Asset>()
    @State private var risk = Loader<AssetRisk>()
    @State private var observations = Loader<Page<ObservationSummary>>()
    @State private var vulnerabilities = Loader<AssetVulnerabilities>()
    @State private var baseline = Loader<Comparisons>()
    let id: String

    var body: some View {
        Loaded(loader: asset, endpoint: model.api?.asset(id)) { a in
            Section("Identité") {
                Fact("Nature", French.word(.assetKind, a.kind))
                if model.may(.operate) {
                    CriticalityPicker(asset: a) { asset.set($0) }
                } else {
                    Fact("Importance", French.word(.criticality, a.criticality))
                }
                Fact("Connue par", French.word(.assetSource, a.source))
                ForEach(a.identifiers, id: \.self) { i in Fact(i.kind.rawValue.uppercased(), i.value) }
                Fact("Vue", a.lastSeenAt.ago)
                if let agent = a.agentId { NavigationLink("Son agent", value: Place.agent(agent)) }
            }
            if let r = risk.value {
                Section {
                    HStack { Badge(text: r.level.word, color: r.level.color); Spacer(); Text(r.score.map { "\($0) / 100" } ?? "—").font(.title3.monospacedDigit()) }
                    ForEach(r.factors.prefix(8), id: \.findingId) { f in
                        NavigationLink(value: Place.finding(f.findingId)) { LabeledContent(French.text(f.title)) { Text("+\(f.points)") }.font(.callout) }
                    }
                    ForEach(r.coverage, id: \.name) { c in
                        LabeledContent(French.word(.area, c.name)) {
                            Text(c.examinedAt.map { $0.ago } ?? "jamais examiné").foregroundStyle(c.examinedAt == nil || c.stale ? .orange : .secondary)
                        }.font(.footnote)
                    }
                } header: { Text("Risque") } footer: { Text(r.formula) }
            }
            if let b = baseline.value, !b.items.isEmpty {
                let changed = b.items.filter { !$0.changes.isEmpty }
                Section("Référence") {
                    if changed.isEmpty { Text("Rien n’a changé depuis la référence, ou aucune n’est acceptée.").foregroundStyle(.secondary) }
                    ForEach(changed, id: \.currentObservationId) { item in
                        DisclosureGroup("\(French.word(.fact, item.type) ?? item.type) : \(plural(item.changes.count, "changement"))") {
                            ForEach(item.changes, id: \.self) { c in
                                VStack(alignment: .leading) { Text(c.item).font(.callout); Text("\(c.before.isEmpty ? "—" : c.before) → \(c.after.isEmpty ? "—" : c.after)").font(.footnote.monospaced()).foregroundStyle(.secondary) }
                            }
                            if model.may(.analyse) {
                                ActionButton(title: "Accepter comme normal", symbol: "checkmark.seal") { client, api, _ in
                                    baseline.set(try await client.call(api.accept([item.currentObservationId], of: id)))
                                }
                            }
                        }
                    }
                }
            }
            if let v = vulnerabilities.value, !v.items.isEmpty {
                Section("Logiciels vulnérables") {
                    ForEach(v.items.prefix(30), id: \.self) { i in
                        NavigationLink(value: Place.vulnerability(i.id)) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(i.id).font(.callout.monospaced()); Spacer(); Badge(text: i.severity.word, color: i.severity.color) }
                                Text("\(i.package) \(i.installed)" + (i.fixed.isEmpty ? "" : " → \(i.fixed)")).font(.footnote).foregroundStyle(.secondary)
                                if i.exploited { Text("Utilisée par des attaquants").font(.footnote).foregroundStyle(.red) }
                            }
                        }
                    }
                    if v.items.count > 30 { Text("\(v.items.count - 30) de plus dans le dashboard.").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if let o = observations.value {
                Section("Ce qui a été observé") {
                    if o.items.isEmpty { Text("Rien encore. Lancez une opération sur cette machine.").foregroundStyle(.secondary) }
                    ForEach(o.items, id: \.id) { x in
                        NavigationLink(value: Place.observation(x.id)) {
                            LabeledContent(French.word(.fact, x.type) ?? x.type) { Text(x.observedAt.ago) }.font(.callout)
                        }
                    }
                }
            }
            if model.may(.analyse) { AskSection(task: .triageAsset, subject: id) }
        }
        .navigationTitle(asset.value?.name ?? model.name(of: id))
        .task(id: model.revision) {
            guard let api = model.api else { return }
            async let a: Void = risk.load(api.risk(of: id), from: model)
            async let b: Void = observations.load(api.observations(of: id), from: model)
            async let c: Void = vulnerabilities.load(api.vulnerabilities(of: id), from: model)
            async let d: Void = baseline.load(api.baseline(of: id), from: model)
            _ = await (a, b, c, d)
        }
    }
}

private struct CriticalityPicker: View {
    @Environment(LabModel.self) private var model
    @State private var action = Action()
    let asset: Asset
    let changed: (Asset) -> Void

    var body: some View {
        Picker("Importance", selection: Binding { asset.criticality } set: { new in
            var other = asset
            other.criticality = new
            Task { await action.run(model) { client, api, _ in changed(try await client.call(api.update(other))) } }
        }) { CriticalityChoices() }
            .disabled(action.isRunning)
        if let problem = action.problem { ProblemRow(problem) }
    }
}

/// Any observation, as the agent or the tool wrote it.
struct ObservationView: View {
    @Environment(LabModel.self) private var model
    @State private var observation = Loader<DetailedObservation>()
    let id: String

    var body: some View {
        Loaded(loader: observation, endpoint: model.api?.observation(id)) { o in
            Section("D’où cela vient") {
                Fact("Source", "\(French.word(.observationSource, o.source)) · \(o.producer) \(o.version)")
                Fact("Confiance", French.word(.trust, o.trust))
                Fact("Observé", o.observedAt)
                if let operation = o.operationId { NavigationLink("L’opération", value: Place.operation(operation)) }
            }
            let lines = JSONValue.object(o.data).lines()
            Section("Contenu") {
                ForEach(Array(lines.prefix(400).enumerated()), id: \.offset) { _, line in
                    VStack(alignment: .leading, spacing: 2) { Text(line.name).font(.caption).foregroundStyle(.secondary); Text(line.value).font(.callout.monospaced()).textSelection(.enabled) }
                }
                if lines.count > 400 { Text("\(lines.count - 400) lignes de plus dans le dashboard.").font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(observation.value.map { French.word(.fact, $0.type) ?? $0.type } ?? "Observation")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
