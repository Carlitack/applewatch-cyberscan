import BluetoothAnalyzer
import CyberDesign
import LabCore
import LabLink
import SwiftUI
import WatchKit

/// Le labo au poignet : regarder et arrêter. Approuver ou lancer se fait sur l'iPhone.
struct LabScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        let lab = model.lab
        List {
            if let s = lab.snapshot {
                // La date avance d'elle-même : des chiffres anciens doivent avoir l'air anciens.
                TimelineView(.periodic(from: .now, by: 15)) { now in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.workspace).font(.headline).lineLimit(1)
                        Label(French.word(.riskLevel, s.worst), systemImage: "circle.fill").foregroundStyle(s.worst.color)
                        if lab.isOld(at: now.date) {
                            Label("Données du \(s.at.formatted(date: .abbreviated, time: .shortened))", systemImage: "wifi.slash").foregroundStyle(CW.orange)
                        } else { Text("À jour").foregroundStyle(CW.secondary) }
                    }.font(.caption2)
                }.listRowBackground(Color.clear)
                if !lab.news.isEmpty {
                    Section("Nouveau") {
                        ForEach(lab.news, id: \.self) { n in Label(n.text, systemImage: n.isUrgent ? "exclamationmark.triangle.fill" : "bell").font(.caption).foregroundStyle(n.isUrgent ? CW.red : .primary) }
                        Button("Vu") { lab.readNews() }
                    }
                }
                Section {
                    row("Constats graves", s.grave, "exclamationmark.shield", warn: s.grave > 0) { LabFindingsScreen(state: s) }
                    row("Opérations", s.activeOperations + s.awaitingApproval, "play.square.stack", warn: s.awaitingApproval > 0) { LabOperationsScreen() }
                    row("Agents en ligne", s.agentsOnline, "cpu", warn: s.agentsOffline > 0) { LabAgentsScreen(state: s) }
                    row("Règles", s.rules.count, "clock.arrow.2.circlepath") { LabRulesScreen() }
                }
            } else {
                Text("Aucune donnée du labo. Sur l'iPhone, ouvrez Outils, puis Labo, et connectez-vous.").font(.caption).foregroundStyle(CW.secondary)
            }
            NavigationLink { LabStopScreen() } label: { Label("Arrêt d'urgence", systemImage: "octagon.fill").foregroundStyle(CW.red) }
        }
        .navigationTitle("Labo")
        .onAppear { model.enterLab() }
    }
    private func row(_ title: String, _ count: Int, _ symbol: String, warn: Bool = false, @ViewBuilder _ destination: @escaping () -> some View) -> some View {
        NavigationLink(destination: destination) {
            HStack { Label(title, systemImage: symbol); Spacer(); Text("\(count)").font(.body.monospaced().bold()).foregroundStyle(warn ? CW.orange : CW.green) }
        }
    }
}

extension RiskLevel {
    var color: Color {
        switch self {
        case .critical: CW.red
        case .high: CW.orange
        case .medium: .yellow
        case .low, .nothing: CW.green
        case .notAssessed, .unknown: CW.secondary
        }
    }
}

struct LabFindingsScreen: View {
    let state: WristSnapshot
    var body: some View {
        List {
            ForEach(state.alerts) { a in
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.title).font(.caption)
                    Text("\(a.machine) · \(French.word(.severity, a.severity))").font(.caption2).foregroundStyle(a.severity == .critical ? CW.red : CW.orange)
                }
            }
            if state.alerts.isEmpty { Text("Aucun constat grave ouvert.").foregroundStyle(CW.secondary) }
            if !state.machines.isEmpty {
                Section("Machines à traiter") {
                    ForEach(state.machines) { m in
                        VStack(alignment: .leading, spacing: 2) {
                            Label("\(m.name) · \(French.word(.riskLevel, m.level).lowercased())", systemImage: "circle.fill").font(.caption).foregroundStyle(m.level.color)
                            if let worst = m.worst { Text(worst).font(.caption2).foregroundStyle(CW.secondary) }
                        }
                    }
                }
            }
        }.navigationTitle("Constats")
    }
}

struct LabAgentsScreen: View {
    let state: WristSnapshot
    var body: some View {
        List {
            ForEach(state.agents) { a in
                VStack(alignment: .leading, spacing: 2) {
                    Label(a.name, systemImage: a.state == .online ? "checkmark.circle" : "xmark.circle").foregroundStyle(a.state == .online ? CW.green : CW.orange)
                    Text("\(French.word(.agentState, a.state)) · vu \(a.lastSeenAt.formatted(.relative(presentation: .named)))").font(.caption2).foregroundStyle(CW.secondary)
                }
            }
            if state.agents.isEmpty { Text("Aucun agent.").foregroundStyle(CW.secondary) }
        }.navigationTitle("Agents")
    }
}

struct LabOperationsScreen: View {
    @Environment(WatchModel.self) private var model
    @State private var order: LabOrder?
    var body: some View {
        let operations = model.lab.snapshot?.operations ?? []
        List {
            ForEach(operations) { o in
                VStack(alignment: .leading, spacing: 4) {
                    Text(o.purpose).font(.caption)
                    Text(French.word(.operationState, o.state)).font(.caption2).foregroundStyle(o.state == .awaitingApproval ? CW.orange : CW.secondary)
                    ForEach(o.tasks, id: \.self) { Text($0).font(.caption2).foregroundStyle(CW.secondary) }
                    if o.state == .awaitingApproval {
                        Button("Refuser", role: .destructive) { order = LabOrder(action: .refuseOperation(id: o.id), question: "Refuser « \(o.purpose) » ?") }
                    } else if o.state != .cancelling {
                        Button("Annuler", role: .destructive) { order = LabOrder(action: .cancelOperation(id: o.id), question: "Annuler « \(o.purpose) » ?") }
                    }
                }
            }
            if operations.isEmpty { Text("Rien en cours.").foregroundStyle(CW.secondary) }
            Section { Text("Pour approuver ou lancer une opération, prenez l'iPhone.").font(.caption2).foregroundStyle(CW.secondary) }
        }
        .navigationTitle("Opérations")
        .sheet(item: $order) { LabOrderView(order: $0) }
    }
}

struct LabRulesScreen: View {
    @Environment(WatchModel.self) private var model
    @State private var order: LabOrder?
    var body: some View {
        let rules = model.lab.snapshot?.rules ?? []
        List {
            ForEach(rules) { r in
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.name).font(.caption)
                    if r.enabled { Button("Mettre en pause") { order = LabOrder(action: .pauseAutomation(id: r.id), question: "Mettre « \(r.name) » en pause ?") } }
                    else { Text("En pause").font(.caption2).foregroundStyle(CW.secondary) }
                }
            }
            if rules.isEmpty { Text("Aucune règle automatique.").foregroundStyle(CW.secondary) }
        }
        .navigationTitle("Règles")
        .sheet(item: $order) { LabOrderView(order: $0) }
    }
}

struct LabOrder: Identifiable {
    let id = UUID()
    let action: WristAction
    let question: String
}

struct LabStopScreen: View {
    var body: some View {
        LabOrderView(order: LabOrder(action: .emergencyStop, question: "Annuler toutes les opérations du labo et mettre toutes ses règles en pause ?")).navigationTitle("Arrêt")
    }
}

/// Demande une confirmation, exécute, puis dit ce qui s'est passé. Une vibration le dit sans regarder.
struct LabOrderView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let order: LabOrder
    @State private var isGoing = false
    var body: some View {
        let lab = model.lab
        ScrollView {
            VStack(spacing: 10) {
                if !isGoing {
                    Text(order.question).font(.caption).multilineTextAlignment(.center)
                    Button(order.action == .emergencyStop ? "Tout arrêter" : "Oui", role: .destructive) { isGoing = true }.buttonStyle(.borderedProminent).tint(CW.red)
                } else {
                    if lab.isAsking { ProgressView() }
                    if let r = lab.reply {
                        Label(r.text, systemImage: r.done ? "checkmark.circle" : "xmark.circle").font(.caption).foregroundStyle(r.done ? CW.green : CW.orange)
                        if lab.isAsking { Text("Nouvel essai…").font(.caption2).foregroundStyle(CW.secondary) }
                    }
                    if !lab.isAsking, lab.reply?.done == false { Button("Réessayer") { isGoing = false } }
                    if !lab.isAsking, lab.reply != nil { Button("Fermer") { dismiss() } }
                }
            }.padding(.horizontal, 4)
        }
        .task(id: isGoing) {
            guard isGoing else { return }
            await lab.perform(order.action)
            WKInterfaceDevice.current().play(lab.reply?.done == true ? .success : .failure)
        }
        .onDisappear { lab.dismiss() }
    }
}

/// Garde ce que le radar de la montre a entendu : l'iPhone l'envoie au coffre du labo.
struct LabKeepButton: View {
    @Environment(WatchModel.self) private var model
    let heard: [TrackedPeripheral]
    @State private var result: String?
    var body: some View {
        Button("Garder dans le labo", systemImage: "archivebox") {
            do {
                try model.lab.keep(BluetoothSweep(of: heard, recorder: "Apple Watch"))
                result = "Confié à l'iPhone, qui l'enverra au labo."
            } catch { result = error.localizedDescription }
        }
        if let result { Text(result).font(.caption2).foregroundStyle(CW.secondary) }
    }
}
