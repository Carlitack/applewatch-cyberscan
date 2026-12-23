import CyberCore
import CyberDesign
import Database
import NetworkScanner
import PentestManager
import SwiftData
import SwiftUI

struct NetworkRiskView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \PentestProjectRecord.updatedAt, order: .reverse) private var projects: [PentestProjectRecord]

    var body: some View {
        let findings = app.network.riskFindings()
        List {
            if findings.isEmpty {
                Text("Aucun service à risque parmi ceux détectés lors de la dernière analyse.").foregroundStyle(CW.secondary).cyberRow()
            } else {
                Section("Synthèse") { AssistantText(title: "Rédiger la synthèse", prompt: Self.prompt(findings)).cyberRow() }
                Section("Constats (\(findings.count))") {
                    ForEach(findings) { f in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(f.detail).font(.caption)
                                Text(f.recommendation).font(.caption).foregroundStyle(CW.secondary)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) { Text(f.title).font(.subheadline.bold()); Text(f.host).font(.caption2.monospaced()).foregroundStyle(CW.secondary) }
                                Spacer(); SeverityBadge(f.severity)
                            }
                        }.cyberRow()
                    }
                }
            }
        }
        .navigationTitle("Audit de risques").cyberScreen()
        .toolbar {
            if !findings.isEmpty {
                Menu("Exporter", systemImage: "square.and.arrow.up") {
                    ForEach(projects.filter { !$0.isArchived }) { p in
                        Button("Ajouter à « \(p.name) »", systemImage: "checklist") {
                            if let n = app.services.attempt({ try app.network.addRisks(to: p) }) { app.services.message = "\(n) constat(s) ajouté(s)." }
                        }
                    }
                }
            }
        }
    }
    static func prompt(_ f: [NetworkFinding]) -> String {
        let lines = f.prefix(14).map { "- [\($0.severity.title)] \($0.title) sur \($0.host). \($0.recommendation)" }.joined(separator: "\n")
        return "Rédige en français une courte synthèse (2 paragraphes) pour un rapport de pentest réseau : principaux risques exposés et priorités de remédiation.\n\(lines)"
    }
}
