#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

struct AgentsView: View {
    @Environment(LabModel.self) private var model
    @State private var agents = Loader<Page<Agent>>()
    @State private var isInviting = false

    var body: some View {
        Loaded(loader: agents, endpoint: model.api?.agents) { page in
            ForEach(page.items, id: \.id) { a in
                NavigationLink(value: Place.agent(a.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(a.name).fontWeight(.medium); Spacer(); Badge(text: French.word(.agentState, a.state), color: a.state.color) }
                        Text("\(a.os) \(a.arch) · version \(a.version) · vu \(a.lastSeenAt.ago)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if page.items.isEmpty { Text("Aucun agent. Invitez une machine Linux ou un Raspberry Pi.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Agents")
        .toolbar { if model.may(.own) { Button("Inviter", systemImage: "plus") { isInviting = true } } }
        .sheet(isPresented: $isInviting) { InviteForm() }
    }
}

extension Agent.State {
    var color: Color {
        switch self {
        case .online: .green
        case .offline: .orange
        case .revoked, .unknown: .gray
        }
    }
}

struct AgentView: View {
    @Environment(LabModel.self) private var model
    @State private var agent = Loader<Agent>()
    @State private var isRevoking = false
    let id: String

    var body: some View {
        Loaded(loader: agent, endpoint: model.api?.agent(id)) { a in
            Section {
                HStack { Badge(text: French.word(.agentState, a.state), color: a.state.color); Spacer(); Text("vu \(a.lastSeenAt.ago)").foregroundStyle(.secondary) }
                NavigationLink("Sa machine", value: Place.asset(a.assetId))
                Fact("Système", "\(a.os) \(a.arch)")
                Fact("Version", a.version)
                Fact("Enrôlé", a.enrolledAt)
                Fact("Certificat valable jusqu’au", a.certificateExpiresAt)
            }
            Section {
                Fact("En attente d’envoi", a.queuedResults.formatted())
                Fact("Perdus", a.droppedResults.formatted())
            } header: { Text("Résultats") } footer: { Text("Hors ligne, un agent garde ses résultats et les envoie au retour du serveur.") }
            Section("Ce qu’il accepte de faire") {
                ForEach(a.capabilities, id: \.self) { Text(French.word(.capability, $0)) }
                if a.capabilities.isEmpty { Text("Rien : sa politique locale n’accorde aucune capacité.").foregroundStyle(.secondary) }
            }
            if model.may(.own), a.state != .revoked {
                Section { Button("Révoquer…", systemImage: "xmark.octagon", role: .destructive) { isRevoking = true } }
            }
        }
        .navigationTitle(agent.value?.name ?? "Agent")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isRevoking) {
            ReasonForm(title: "Révoquer l’agent", explanation: "Le serveur refusera son certificat. C’est définitif : la machine devra être invitée de nouveau.", button: "Révoquer", role: .destructive) { client, api, reason in
                try await Owner.confirm("Révoquer un agent")
                agent.set(try await client.call(api.revoke(agent: id, reason: reason)))
            }
        }
    }
}

private struct InviteForm: View {
    @Environment(LabModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var action = Action()
    @State private var name = ""
    @State private var invitation: Invitation?

    var body: some View {
        NavigationStack {
            Form {
                if let i = invitation {
                    let command = "sudo -u cyberwatch-agent cyberwatch-agent enroll -server \(i.url) -authority \(i.authorityFingerprint)"
                    Section("Sur la machine") {
                        Text(command).font(.footnote.monospaced()).textSelection(.enabled)
                        ShareLink("Partager la commande", item: command)
                    }
                    Section {
                        Text(i.token).font(.footnote.monospaced()).textSelection(.enabled).privacySensitive()
                    } header: { Text("Jeton, quand la commande le demande") } footer: {
                        Text("Il sert une seule fois, jusqu’au \(i.expiresAt.formatted(date: .abbreviated, time: .shortened)). L’app ne le montrera plus.")
                    }
                } else {
                    Section { TextField("Nom de la machine", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    if let problem = action.problem { ProblemRow(problem) }
                    Button("Créer l’invitation") {
                        Task { await action.run(model) { client, api, _ in invitation = try await client.call(api.invite(agent: name)) } }
                    }.disabled(name.isEmpty || action.isRunning)
                }
            }
            .navigationTitle("Inviter un agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
    }
}
#endif
