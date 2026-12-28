#if os(iOS)
import CyberDesign
import LabEngine
import LabClient
import LabCore
import SwiftUI

/// « Tout régler » : en quelques gestes, le labo lit chaque machine et refait le
/// relevé chaque jour. Il n'écrit qu'un périmètre en lecture seule ; rien n'est
/// envoyé à une cible, rien n'est modifié sur la machine.
struct SetupView: View {
    @Environment(LabModel.self) private var model
    @State private var setup: AutoSetup?
    @State private var asking = false

    var body: some View {
        List {
            if let setup {
                Inside(setup: setup, asking: $asking)
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden).background(CW.background)
        .navigationTitle("Tout régler").navigationBarTitleDisplayMode(.inline)
        .task { let s = setup ?? AutoSetup(model); setup = s; await s.refresh() }
        .task(id: model.revision) { await setup?.refresh() }
        .refreshable { await setup?.refresh() }
        .sheet(isPresented: $asking) { if let setup { OwnershipForm(setup: setup) } }
    }

    private struct Inside: View {
        @Environment(LabModel.self) private var model
        let setup: AutoSetup
        @Binding var asking: Bool

        var body: some View {
            if let problem = setup.problem { ProblemRow(problem) }
            if !setup.isKnown {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            } else if setup.machines.isEmpty {
                Section {
                    Text("Aucune machine avec un agent. Invitez-en une dans Agents : le labo pourra alors la surveiller.").foregroundStyle(CW.secondary)
                    NavigationLink { AgentsView() } label: { Label("Inviter un agent", systemImage: "plus") }
                }
            } else {
                Section {
                    ForEach(setup.machines) { MachineRow(machine: $0) }
                } header: { Text("Machines du labo") } footer: {
                    Text("Le labo lit chaque machine et refait le relevé une fois par jour. Il n'envoie rien sur le réseau et ne change rien sur la machine.")
                }
                if model.may(.own) {
                    Section {
                        if setup.isRunning {
                            HStack { ProgressView(); Text("Réglage en cours…").foregroundStyle(CW.secondary) }
                        } else if !setup.missing.isEmpty {
                            Button { asking = true } label: {
                                Label("Régler \(plural(setup.missing.count, "machine"))", systemImage: "wand.and.stars").fontWeight(.semibold)
                            }
                        } else {
                            ActionButton(title: "Relire maintenant", symbol: "arrow.clockwise") { _, _, _ in await setup.readAgain() }
                        }
                    } footer: {
                        Text(setup.missing.isEmpty ? "Tout est en place. « Relire maintenant » lance un relevé immédiat des machines autorisées."
                             : "Vous confirmerez votre identité, puis vous direz à qui appartiennent les machines. Le relevé démarre aussitôt.")
                    }
                } else {
                    Section { Text("Seul le propriétaire de l’espace peut régler les machines.").foregroundStyle(CW.secondary) }
                }
                if !setup.results.isEmpty {
                    Section("Dernier réglage") { ForEach(setup.results) { ResultRow(result: $0) } }
                }
            }
        }
    }
}

/// L'état d'une machine : prête, autorisée, ou à déclarer.
private struct MachineRow: View {
    let machine: AutoSetup.Machine

    private var status: (text: String, color: Color, symbol: String) {
        if machine.isReady { return ("Suivie", CW.green, "checkmark.circle.fill") }
        if machine.isAllowed { return ("Relevé à programmer", CW.orange, "clock.badge.exclamationmark") }
        return ("À déclarer", CW.orange, "hand.raised.circle")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(machine.agent.name).fontWeight(.medium)
                if machine.agent.state != .online { Text("hors ligne").font(.caption).foregroundStyle(CW.secondary) }
                Spacer()
                Label(status.text, systemImage: status.symbol).font(.caption.weight(.semibold)).foregroundStyle(status.color).labelStyle(.titleAndIcon)
            }
            if let until = machine.allowedUntil {
                Text("Autorisée jusqu’au \(until.formatted(date: .abbreviated, time: .omitted)) · \(plural(machine.readings.count, "relevé"))")
                    .font(.caption).foregroundStyle(CW.secondary)
            } else {
                Text("\(plural(machine.readings.count, "relevé")) de lecture seule, sans effet sur la machine")
                    .font(.caption).foregroundStyle(CW.secondary)
            }
        }
    }
}

private struct ResultRow: View {
    let result: AutoSetup.Result

    private var line: (text: String, color: Color, symbol: String) {
        switch result.outcome {
        case .running: ("Relevé en cours…", CW.secondary, "hourglass")
        case .away: ("Hors ligne : relevé à son retour", CW.orange, "zzz")
        case .done(let n): ("Fait · \(plural(n, "constat"))", CW.green, "checkmark.circle.fill")
        case .ended(let state): ("Non terminé : \(French.word(.operationState, state))", CW.red, "exclamationmark.triangle")
        }
    }

    var body: some View {
        HStack {
            Text(result.name)
            Spacer()
            Label(line.text, systemImage: line.symbol).font(.footnote).foregroundStyle(line.color).labelStyle(.titleAndIcon)
        }
    }
}

/// À qui appartiennent les machines : à moi, ou autorisation écrite jusqu'à une date.
private struct OwnershipForm: View {
    @Environment(LabModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let setup: AutoSetup
    @State private var action = Action()
    @State private var written = false
    @State private var reference = ""
    @State private var until = Date().addingTimeInterval(30 * 86400)

    private var ready: Bool { !written || reference.trimmingCharacters(in: .whitespacesAndNewlines).count >= 5 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Ces machines sont", selection: $written) {
                        Text("à moi").tag(false)
                        Text("sous autorisation écrite").tag(true)
                    }.pickerStyle(.segmented)
                } footer: {
                    Text(written ? "N’indiquez que ce que le propriétaire vous a permis par écrit de examiner."
                         : "Déclarez seulement le matériel qui vous appartient.")
                }
                if written {
                    Section("Autorisation") {
                        TextField("Base (propriétaire, contrat n°…)", text: $reference, axis: .vertical).lineLimit(1...3)
                        DatePicker("Valable jusqu’au", selection: $until, in: Date()..., displayedComponents: .date)
                    }
                }
                Section {
                    ForEach(setup.missing) { Text($0.agent.name) }
                } header: { Text("À régler") }
                if let problem = action.problem { ProblemRow(problem) }
                Section {
                    Button {
                        let ownership: Ownership = written ? .written(reference: reference, until: endOfDay(until)) : .mine
                        let ids = Set(setup.missing.map(\.id))
                        Task {
                            await action.run(model) { _, _, _ in
                                await setup.run(on: ids, as: ownership) { try await Owner.confirm("Régler des machines du labo") }
                                if let problem = setup.problem { throw Problem(problem) }
                            }
                            if setup.problem == nil { dismiss() }
                        }
                    } label: {
                        HStack { Text("Régler \(plural(setup.missing.count, "machine"))").fontWeight(.semibold); if action.isRunning { Spacer(); ProgressView() } }
                    }.disabled(!ready || action.isRunning)
                }
            }
            .navigationTitle("Tout régler").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() }.disabled(action.isRunning) } }
            .interactiveDismissDisabled(action.isRunning)
        }
    }

    private func endOfDay(_ date: Date) -> Date { Calendar.current.startOfDay(for: date).addingTimeInterval(86_399) }
    private struct Problem: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }
}

/// Dans la vue d'ensemble : une ligne qui mène au réglage quand il reste à faire.
struct SetupBanner: View {
    @Environment(LabModel.self) private var model
    @State private var setup: AutoSetup?

    var body: some View {
        Group {
            if let setup, setup.isKnown, !setup.machines.isEmpty, model.may(.own) {
                let left = setup.missing.count
                NavigationLink { SetupView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: left == 0 ? "checkmark.seal.fill" : "wand.and.stars").foregroundStyle(left == 0 ? CW.green : CW.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(left == 0 ? "Machines réglées" : "\(plural(left, "machine")) à régler").fontWeight(.medium)
                            Text(left == 0 ? "Relevé quotidien en place" : "Le labo peut les surveiller en quelques gestes").font(.caption).foregroundStyle(CW.secondary)
                        }
                    }
                }
            }
        }
        .task { let s = setup ?? AutoSetup(model); setup = s; await s.refresh() }
        .task(id: model.revision) { await setup?.refresh() }
    }
}
#endif
