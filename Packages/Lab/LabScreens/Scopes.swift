#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct ScopesView: View {
    @Environment(LabModel.self) private var model
    @State private var scopes = Loader<Page<Scope>>()
    @State private var isAdding = false

    var body: some View {
        Loaded(loader: scopes, endpoint: model.api?.scopes) { page in
            ForEach(page.items, id: \.id) { s in
                NavigationLink(value: Place.scope(s.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(s.name).fontWeight(.medium); Spacer(); Badge(text: s.status.text, color: s.status.color) }
                        Text("\(plural(s.targets.count, "cible")) · \(French.word(.scopeMode, s.mode))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if page.items.isEmpty { Text("Sans périmètre, aucune opération n’est possible.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Périmètres")
        .toolbar { if model.may(.own) { Button("Ajouter", systemImage: "plus") { isAdding = true } } }
        .sheet(isPresented: $isAdding) { ScopeForm(old: nil) }
    }
}

private extension Scope {
    var status: (text: String, color: Color) {
        if revoked { return ("Révoqué", .gray) }
        if expiresAt <= Date() { return ("Expiré", .gray) }
        if notBefore > Date() { return ("À venir", .blue) }
        return ("Valable", .green)
    }
}

struct ScopeView: View {
    @Environment(LabModel.self) private var model
    @State private var scope = Loader<Scope>()
    @State private var isRevoking = false
    @State private var isChanging = false
    @State private var target = ""
    @State private var capability = Capability.networkServiceObservation
    @State private var verdict: Decision?
    @State private var problem: String?
    let id: String

    var body: some View {
        Loaded(loader: scope, endpoint: model.api?.scope(id)) { s in
            Section {
                HStack { Badge(text: s.status.text, color: s.status.color); Badge(text: French.word(.scopeMode, s.mode), color: .gray); Spacer(); Text("version \(s.version)").foregroundStyle(.secondary) }
                Fact("Autorisation", s.authorizationReference)
                Fact("Valable du", s.notBefore)
                Fact("au", s.expiresAt)
            }
            Section("Cibles autorisées") { ForEach(s.targets, id: \.self) { TargetRow(target: $0) } }
            if !s.exclusions.isEmpty { Section("Exclusions") { ForEach(s.exclusions, id: \.self) { TargetRow(target: $0) } } }
            Section("Capacités accordées") { ForEach(s.capabilities, id: \.self) { Text(French.word(.capability, $0)) } }
            Section("Limites") {
                Fact("Durée d’une opération", Duration.seconds(s.limits.maxRuntimeSeconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))
                Fact("Cibles par opération", s.limits.maxTargets.formatted())
                Fact("Requêtes par minute", s.limits.maxRequestsPerMinute.formatted())
            }
            Section {
                TextField("Adresse ou nom", text: $target).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("Capacité", selection: $capability) { ForEach(s.capabilities, id: \.self) { Text(French.word(.capability, $0)) } }
                Button("Vérifier") {
                    Task {
                        problem = nil
                        guard let client = model.client, let api = model.api else { return }
                        do { verdict = try await client.call(api.evaluate(TaskInput(capability: capability, host: target.trimmingCharacters(in: .whitespaces)), in: id)) } catch { problem = error.localizedDescription }
                    }
                }.disabled(target.isEmpty)
                if let verdict {
                    Label(French.word(.scopeReason, verdict.reason), systemImage: verdict.outcome == .denied ? "xmark.shield" : "checkmark.shield").foregroundStyle(verdict.outcome == .denied ? .red : .green)
                }
                if let problem { ProblemRow(problem) }
            } header: { Text("Une cible est-elle permise ?") } footer: { Text("Rien n’est envoyé à la cible : le serveur lit seulement le périmètre.") }
            if model.may(.own), !s.revoked {
                Section {
                    Button("Modifier…", systemImage: "pencil") { isChanging = true }
                    Button("Révoquer…", systemImage: "xmark.octagon", role: .destructive) { isRevoking = true }
                } footer: { Text("Une modification crée une nouvelle version. Les opérations demandées avec l’ancienne s’arrêtent.") }
            }
        }
        .navigationTitle(scope.value?.name ?? "Périmètre")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isChanging) { ScopeForm(old: scope.value) }
        .sheet(isPresented: $isRevoking) {
            ReasonForm(title: "Révoquer le périmètre", explanation: "Ses opérations en cours s’arrêtent. C’est définitif.", button: "Révoquer", role: .destructive) { client, api, reason in
                try await Owner.confirm("Révoquer un périmètre")
                scope.set(try await client.call(api.revoke(scope: id, reason: reason)))
            }
        }
    }
}

private struct TargetRow: View {
    @Environment(LabModel.self) private var model
    let target: Target

    var body: some View {
        let kind = [Target.Kind.asset: "Machine", .network: "Réseau", .hostname: "Nom", .domain: "Domaine"][target.kind] ?? "Cible"
        Fact(kind, target.kind == .asset ? model.name(of: target.value) : target.value)
    }
}

private struct ScopeForm: View {
    @Environment(LabModel.self) private var model
    @State private var agents = Loader<Page<Agent>>()
    @State private var catalogue = Loader<Catalogue>()
    @State private var name: String
    @State private var reference: String
    @State private var isActive: Bool
    @State private var targets: String
    @State private var exclusions: String
    @State private var machines: Set<String>
    @State private var capabilities: Set<Capability>
    @State private var expires: Date
    let old: Scope?

    init(old: Scope?) {
        self.old = old
        _name = State(initialValue: old?.name ?? "")
        _reference = State(initialValue: old?.authorizationReference ?? "")
        _isActive = State(initialValue: old?.mode == .approvalRequired)
        _targets = State(initialValue: Target.text(old?.targets ?? []))
        _exclusions = State(initialValue: Target.text(old?.exclusions ?? []))
        _machines = State(initialValue: Set((old?.targets ?? []).filter { $0.kind == .asset }.map(\.value)))
        _capabilities = State(initialValue: Set(old?.capabilities ?? []))
        _expires = State(initialValue: old?.expiresAt ?? Date().addingTimeInterval(30 * 86400))
    }

    var body: some View {
        ActionForm(title: old == nil ? "Nouveau périmètre" : "Modifier le périmètre", button: "Enregistrer",
                   isReady: !name.isEmpty && !reference.isEmpty && !capabilities.isEmpty && !(machines.isEmpty && targets.isEmpty)) { client, api, key in
            let input = ScopeInput(
                name: name, authorizationReference: reference, mode: isActive ? .approvalRequired : .readOnly,
                targets: machines.sorted().map { Target(kind: .asset, value: $0) } + Target.read(targets), exclusions: Target.read(exclusions),
                capabilities: capabilities.sorted { $0.rawValue < $1.rawValue }, limits: old?.limits ?? Limits(maxRuntimeSeconds: 900, maxTargets: 16, maxRequestsPerMinute: 60),
                notBefore: old?.notBefore ?? Date(), expiresAt: expires)
            try await Owner.confirm("Écrire un périmètre autorisé")
            if let old { _ = try await client.call(api.change(old.id, to: input)) } else { _ = try await client.call(api.create(input), key: key) }
        } content: {
            Section {
                TextField("Nom", text: $name)
                TextField("Autorisation (contrat, accord, « mon matériel »)", text: $reference, axis: .vertical)
                Toggle("Actif, avec approbation", isOn: $isActive)
                DatePicker("Expire", selection: $expires, in: Date()...)
            } footer: { Text("N’ajoutez que ce qui vous appartient, ou ce que son propriétaire vous a permis par écrit de tester.") }
            Section("Machines avec un agent") {
                ForEach((agents.value?.items ?? []).filter { $0.state != .revoked }, id: \.id) { a in
                    Toggle(a.name, isOn: Binding { machines.contains(a.assetId) } set: { if $0 { machines.insert(a.assetId) } else { machines.remove(a.assetId) } })
                }
            }
            Section("Adresses et noms, un par ligne") { TextField("192.168.1.0/24\n*.lab.example", text: $targets, axis: .vertical).lineLimit(2...8).textInputAutocapitalization(.never).autocorrectionDisabled().font(.callout.monospaced()) }
            Section("Exclusions, une par ligne") { TextField("192.168.1.1", text: $exclusions, axis: .vertical).lineLimit(1...6).textInputAutocapitalization(.never).autocorrectionDisabled().font(.callout.monospaced()) }
            Section("Capacités") {
                ForEach(catalogue.value?.items ?? [], id: \.id) { c in
                    Toggle(isOn: Binding { capabilities.contains(c.id) } set: { if $0 { capabilities.insert(c.id) } else { capabilities.remove(c.id) } }) {
                        Text(French.word(.capability, c.id))
                        Text(French.word(.risk, c.risk.rawValue) ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task {
            await agents.load(model.api?.agents, from: model)
            await catalogue.load(API.capabilities, from: model)
        }
    }
}
#endif
