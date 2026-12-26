#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct OperationsView: View {
    @Environment(LabModel.self) private var model
    @State private var operations = Loader<Page<SecurityOperation>>()
    @State private var isAsking = false

    var body: some View {
        Loaded(loader: operations, endpoint: model.api?.operations()) { page in
            let waiting = page.items.filter { $0.state == .awaitingApproval }
            if !waiting.isEmpty { Section("À approuver") { ForEach(waiting, id: \.id) { OperationRow(operation: $0) } } }
            Section("Les plus récentes") {
                ForEach(page.items.filter { $0.state != .awaitingApproval }, id: \.id) { OperationRow(operation: $0) }
                if page.items.isEmpty { Text("Aucune opération.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Opérations")
        .toolbar { if model.may(.operate) { Button("Demander", systemImage: "plus") { isAsking = true } } }
        .sheet(isPresented: $isAsking) { NewOperationForm() }
    }
}

private struct OperationRow: View {
    let operation: SecurityOperation

    var body: some View {
        NavigationLink(value: Place.operation(operation.id)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) { Text(operation.purpose).fontWeight(.medium).lineLimit(2); Spacer(); Badge(text: French.word(.operationState, operation.state), color: operation.state.color) }
                Text("\(operation.tasks.first.map { French.word(.capability, $0.capability) } ?? "")\(operation.tasks.count > 1 ? " et \(operation.tasks.count - 1) de plus" : "") · \(operation.createdAt.ago)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct OperationView: View {
    @Environment(LabModel.self) private var model
    @State private var operation = Loader<SecurityOperation>()
    @State private var runs = Loader<Page<TaskRun>>()
    @State private var decision: Choice?
    @State private var isCancelling = false
    let id: String

    private enum Choice: String, Identifiable { case approve, refuse; var id: String { rawValue } }

    var body: some View {
        Loaded(loader: operation, endpoint: model.api?.operation(id)) { o in
            Section {
                HStack { Badge(text: French.word(.operationState, o.state), color: o.state.color); Spacer(); if [.running, .cancelling].contains(o.state) { ProgressView() } }
                Text(o.purpose)
            }
            Section("Ce qui sera fait") {
                ForEach(o.tasks, id: \.id) { t in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(French.word(.capability, t.capability)).fontWeight(.medium)
                        Text("sur \(t.host ?? t.assetId.map(model.name(of:)) ?? "—"), par \(model.name(of: t.agentId))").font(.footnote).foregroundStyle(.secondary)
                        ForEach(JSONValue.object(t.parameters).lines(), id: \.name) { line in Text("\(line.name) : \(line.value)").font(.caption.monospaced()).foregroundStyle(.secondary) }
                    }
                }
                Fact("Limite de durée", Duration.seconds(o.limits.maxRuntimeSeconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))
                Fact("Limite de débit", "\(o.limits.maxRequestsPerMinute) requêtes par minute")
            }
            Section("Autorisation") {
                NavigationLink(value: Place.scope(o.scopeId)) { LabeledContent("Périmètre") { Text("version \(o.scopeVersion)") } }
                Fact("Demandée par", o.requestedBy.kind == .human ? model.name(of: o.requestedBy.id) : French.word(.principal, o.requestedBy.kind))
                Fact("Demandée", o.createdAt)
                Fact("Expire", o.expiresAt)
                Fact("Empreinte", String(o.digest.prefix(16)))
            }
            if let r = runs.value, !r.items.isEmpty {
                Section("Résultats") {
                    ForEach(r.items, id: \.self) { run in
                        VStack(alignment: .leading, spacing: 3) {
                            LabeledContent(o.tasks.first { $0.id == run.taskId }.map { French.word(.capability, $0.capability) } ?? "Tâche") {
                                Text(run.status.map { French.word(.runStatus, $0) } ?? "En cours")
                            }
                            if let why = run.errorDetail, !why.isEmpty { Text(why).font(.footnote).foregroundStyle(.red) }
                        }
                    }
                }
            }
            if o.state == .awaitingApproval, model.may(.operate) {
                Section {
                    Button("Approuver…", systemImage: "checkmark.shield") { decision = .approve }
                    Button("Refuser…", systemImage: "xmark.shield", role: .destructive) { decision = .refuse }
                } footer: { Text("Votre accord vaut pour ce qui est écrit ici, et pour rien d’autre.") }
            }
            if !o.state.isOver, o.state != .cancelling, model.may(.operate) {
                Section { Button("Annuler l’opération…", systemImage: "stop.circle", role: .destructive) { isCancelling = true } }
            }
        }
        .navigationTitle("Opération")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) { await runs.load(model.api?.runs(of: id), from: model) }
        .sheet(item: $decision) { choice in
            if let o = operation.value { // The one that the person read.
                ReasonForm(title: choice == .approve ? "Approuver" : "Refuser", explanation: choice == .approve ? "Les agents commencent dès votre accord. L’iPhone vérifie d’abord que c’est vous." : "L’opération ne sera jamais exécutée.",
                           button: choice == .approve ? "Approuver" : "Refuser", role: choice == .approve ? nil : .destructive) { client, api, reason in
                    if choice == .approve { try await Owner.confirm("Approuver une opération de sécurité") }
                    _ = try await client.call(api.decide(o, choice == .approve ? .granted : .refused, reason: reason))
                }
            }
        }
        .sheet(isPresented: $isCancelling) {
            ReasonForm(title: "Annuler l’opération", explanation: "Une tâche déjà commencée s’arrête dès que son agent reçoit l’ordre.", button: "Annuler l’opération", role: .destructive) { client, api, reason in
                operation.set(try await client.call(api.cancel(operation: id, reason: reason)))
            }
        }
    }
}

/// Asks for what an agent can do on machines, within a scope.
private struct NewOperationForm: View {
    @Environment(LabModel.self) private var model
    @State private var scopes = Loader<Page<Scope>>()
    @State private var agents = Loader<Page<Agent>>()
    @State private var catalogue = Loader<Catalogue>()
    @State private var scope = ""
    @State private var agent = ""
    @State private var chosen: Set<Capability> = []
    @State private var purpose = ""
    @State private var host = ""
    @State private var ports = "22, 80, 443"

    private var valid: [Scope] { (scopes.value?.items ?? []).filter { !$0.revoked && $0.notBefore <= Date() && $0.expiresAt > Date() } }
    private var machines: [Agent] { (agents.value?.items ?? []).filter { $0.state != .revoked } }
    /// The ones that a phone can describe. The others have more choices, and are
    /// asked from the dashboard.
    private static let simple: Set<Capability> = [.hostInventory, .hostHealth, .hostPackages, .hostServices, .networkInterfaceInventory, .securityConfigurationAudit, .networkServiceObservation]
    private var possible: [Catalogue.Item] {
        guard let s = valid.first(where: { $0.id == scope }), let a = machines.first(where: { $0.id == agent }) else { return [] }
        return (catalogue.value?.items ?? []).filter { Self.simple.contains($0.id) && s.capabilities.contains($0.id) && a.capabilities.contains($0.id) }
    }
    private var needsHost: Bool { chosen.contains(.networkServiceObservation) }

    var body: some View {
        ActionForm(title: "Nouvelle opération", button: "Demander", isReady: !chosen.isEmpty && !purpose.isEmpty && (!needsHost || (!host.isEmpty && Ports.read(ports) != nil))) { client, api, key in
            guard let s = valid.first(where: { $0.id == scope }), let a = machines.first(where: { $0.id == agent }) else { return }
            let tasks = possible.filter { chosen.contains($0.id) }.map { c in
                c.id == .networkServiceObservation ? OperationTaskInput(capability: c.id, agentId: a.id, parameters: ["ports": .array((Ports.read(ports) ?? []).map { .number(Double($0)) })], host: host.trimmingCharacters(in: .whitespaces))
                    : OperationTaskInput(capability: c.id, assetId: a.assetId)
            }
            let o = try await client.call(api.create(OperationInput(scopeId: s.id, purpose: purpose, tasks: tasks, limits: s.limits, expiresAt: Date().addingTimeInterval(3600))), key: key)
            if o.state == .awaitingApproval { model.message = "L’opération attend une approbation." }
        } content: {
            Section {
                Picker("Périmètre", selection: $scope) { Text("Choisir").tag(""); ForEach(valid, id: \.id) { Text($0.name).tag($0.id) } }
                Picker("Agent", selection: $agent) { Text("Choisir").tag(""); ForEach(machines, id: \.id) { Text($0.name + ($0.state == .online ? "" : " (hors ligne)")).tag($0.id) } }
                TextField("But", text: $purpose, axis: .vertical)
            }
            if !scope.isEmpty, !agent.isEmpty {
                Section {
                    ForEach(possible, id: \.id) { c in
                        Toggle(isOn: Binding { chosen.contains(c.id) } set: { if $0 { chosen.insert(c.id) } else { chosen.remove(c.id) } }) {
                            Text(French.word(.capability, c.id))
                            Text(French.word(.risk, c.risk.rawValue) ?? c.risk.rawValue).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if possible.isEmpty { Text("Ce périmètre n’accorde rien que cet agent sache faire.").foregroundStyle(.secondary) }
                } header: { Text("Capacités") } footer: { Text("Les vérifications web, Trivy, les journaux et les exercices se demandent depuis le dashboard.") }
            }
            if needsHost {
                Section("Ports à regarder") {
                    TextField("Adresse ou nom de la cible", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Ports", text: $ports).keyboardType(.numbersAndPunctuation)
                }
            }
        }
        .task {
            guard let api = model.api else { return }
            await scopes.load(api.scopes, from: model)
            await agents.load(api.agents, from: model)
            await catalogue.load(API.capabilities, from: model)
        }
        .onChange(of: scope) { chosen = [] }
        .onChange(of: agent) { chosen = [] }
    }
}
#endif
