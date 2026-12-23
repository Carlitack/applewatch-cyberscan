import CyberDesign
import OSINT
import SwiftUI
import VulnerabilityMonitor

extension SiteReport.Verdict {
    var color: Color { switch self { case .good: CW.green; case .warning: CW.orange; case .bad: CW.red } }
    var symbol: String { switch self { case .good: "checkmark.circle.fill"; case .warning: "exclamationmark.triangle.fill"; case .bad: "xmark.octagon.fill" } }
}

struct SitesScreen: View {
    @Environment(WatchTools.self) private var tools
    @State private var input = ""
    var body: some View {
        List {
            TextField("Ajouter : exemple.fr", text: $input).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { if tools.add(input) != nil { input = "" } }
            if !tools.sites.isEmpty {
                Button { Task { await tools.checkAll() } } label: { Label(tools.checking.isEmpty ? "Tout vérifier" : "Vérification…", systemImage: "arrow.clockwise").foregroundStyle(CW.green) }
                    .disabled(!tools.checking.isEmpty)
            }
            ForEach(tools.sites) { s in
                NavigationLink { SiteScreen(host: s.host) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(s.host).font(.caption.bold()).lineLimit(1)
                            Text(s.report?.summary ?? "Jamais vérifié").font(.caption2).foregroundStyle(CW.secondary).lineLimit(2)
                        }
                        Spacer()
                        if tools.checking.contains(s.host) { ProgressView().frame(width: 20) }
                        else if let v = s.report?.verdict { Image(systemName: v.symbol).foregroundStyle(v.color) }
                    }
                }
            }.onDelete(perform: tools.remove)
            if tools.sites.isEmpty { Text("Suivez vos sites : état, certificat, rapidité. Sans l'iPhone.").font(.caption2).foregroundStyle(CW.secondary) }
        }.navigationTitle("Sites")
    }
}

struct SiteScreen: View {
    @Environment(WatchTools.self) private var tools
    let host: String
    var body: some View {
        List {
            if let r = tools.site(host)?.report {
                Label(r.summary, systemImage: r.verdict.symbol).foregroundStyle(r.verdict.color).font(.caption.bold())
                if let s = r.status { row("Réponse", "\(s)") }
                if let l = r.latencyMS { row("Délai", String(format: "%.0f ms", l)) }
                if let d = r.daysRemaining { row("Certificat", d < 0 ? "Expiré" : "\(d) jours") }
                if let v = r.tls?.protocolVersion { row("Chiffrement", v) }
                if let i = r.tls?.chain.first?.issuer { row("Émetteur", i) }
                if r.status != nil { row("Protections absentes", r.missingHeaders.isEmpty ? "Aucune" : r.missingHeaders.joined(separator: ", ")) }
                Text("Vérifié \(r.date.formatted(.relative(presentation: .named)))").font(.caption2).foregroundStyle(CW.secondary)
            }
            Button("Vérifier", systemImage: "arrow.clockwise") { Task { await tools.check([host]) } }.disabled(tools.checking.contains(host))
            Section("Infos publiques") {
                if let d = tools.domains[host] {
                    ForEach(d.sections(), id: \.title) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.caption2.bold()).foregroundStyle(CW.green)
                            ForEach(s.lines.prefix(8), id: \.self) { Text($0).font(.system(size: 11)) }
                        }
                    }
                } else { Button(tools.isSearching ? "Recherche…" : "DNS et propriétaire", systemImage: "globe") { Task { await tools.investigate(host) } }.disabled(tools.isSearching) }
            }
        }.navigationTitle(host)
    }
    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading) { Text(title).font(.caption2).foregroundStyle(CW.secondary); Text(value).font(.caption) }
    }
}

struct InternetScreen: View {
    @Environment(WatchTools.self) private var tools
    var body: some View {
        List {
            if let r = tools.internet {
                Label(r.summary, systemImage: r.isDirect == true ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.caption.bold()).foregroundStyle(r.isDirect == true ? CW.green : CW.orange)
                if let e = r.error { Text(e).font(.caption2) }
                if let l = r.latencyMS, let j = r.jitterMS { Text(String(format: "Délai %.0f ms · variation %.0f ms", l, j)).font(.caption) }
                Text(r.resolves ? "DNS chiffré : répond" : "DNS chiffré : ne répond pas").font(.caption)
                if let ip = r.publicIP { VStack(alignment: .leading) { Text("Adresse publique").font(.caption2).foregroundStyle(CW.secondary); Text(ip + (r.country.map { " (\($0))" } ?? "")).font(.caption.monospaced()) } }
            }
            Button { Task { await tools.testInternet() } } label: { Label(tools.isTestingInternet ? "Mesure…" : "Tester", systemImage: "bolt.horizontal.fill").foregroundStyle(CW.green) }
                .disabled(tools.isTestingInternet)
            Text("À lancer sur un Wi-Fi inconnu. Si l'iPhone est proche, la montre peut passer par sa connexion.").font(.caption2).foregroundStyle(CW.secondary)
        }.navigationTitle("Connexion").task { if tools.internet == nil { await tools.testInternet() } }
    }
}

struct CVEScreen: View {
    @Environment(WatchTools.self) private var tools
    @Environment(WatchModel.self) private var model
    @State private var text = ""
    @State private var command: UUID?
    var body: some View {
        List {
            TextField("Produit ou CVE", text: $text).autocorrectionDisabled().onSubmit { Task { await tools.findVulnerabilities(text) } }
            if tools.isSearching { ProgressView() }
            ForEach(tools.vulnerabilities) { v in
                NavigationLink { CVEDetail(id: v.id, score: v.cvss?.score, exploited: v.kevAdded != nil, text: v.summary) } label: {
                    HStack {
                        VStack(alignment: .leading) { Text(v.id).font(.caption.bold()); Text(v.summary).font(.caption2).foregroundStyle(CW.secondary).lineLimit(2) }
                        Spacer()
                        if let s = v.severity { Image(systemName: s.symbol).foregroundStyle(s.color).accessibilityLabel(s.title) }
                    }
                }
            }
            Section("Exploitées en ce moment") {
                if tools.exploited.isEmpty { Button("Charger la liste CISA", systemImage: "flame") { Task { await tools.loadExploited() } }.disabled(tools.isSearching) }
                ForEach(tools.exploited) { e in
                    NavigationLink { CVEDetail(id: e.cveID, score: nil, exploited: true, text: e.vulnerabilityName + "\n\n" + e.shortDescription + "\n\n" + e.requiredAction) } label: {
                        VStack(alignment: .leading) { Text("\(e.vendorProject) \(e.product)").font(.caption.bold()).lineLimit(1); Text("\(e.cveID) · \(e.dateAdded)").font(.caption2).foregroundStyle(CW.secondary) }
                    }
                }
            }
            Section("Mes logiciels (iPhone)") {
                ItemList(items: model.snapshot.vulnerabilities, empty: "Aucune CVE suivie")
                Button("Vérifier", systemImage: "arrow.clockwise") { command = model.perform(.refreshVulnerabilities) }.disabled(!model.link.isReachable)
                if let e = model.entry(command) { CommandRow(entry: e) }
            }
        }.navigationTitle("CVE")
    }
}

struct CVEDetail: View {
    let id: String, score: Double?, exploited: Bool, text: String
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let score { Text(String(format: "CVSS %.1f", score)).font(.headline.monospaced()).foregroundStyle(score >= 7 ? CW.red : CW.orange) }
                if exploited { Label("Exploitation constatée (CISA)", systemImage: "flame.fill").font(.caption2).foregroundStyle(CW.red) }
                Text(text).font(.caption2)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.navigationTitle(id)
    }
}
