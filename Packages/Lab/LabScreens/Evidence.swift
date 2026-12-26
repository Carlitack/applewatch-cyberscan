#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct EvidenceListView: View {
    @Environment(LabModel.self) private var model
    @State private var evidence = Loader<Page<Evidence>>()
    @State private var isChoosing = false
    @State private var file: ChosenFile?
    @State private var outcome: String?

    var body: some View {
        Loaded(loader: evidence, endpoint: model.api?.evidence()) { page in
            WaitingFiles()
            ForEach(page.items, id: \.id) { e in
                NavigationLink(value: Place.evidence(e.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(e.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text("\(French.word(.format, e.format)) · \(Int64(e.size).formatted(.byteCount(style: .file))) · \(e.addedAt.ago)").font(.footnote).foregroundStyle(.secondary)
                        if e.destruction != nil { Text("Contenu détruit").font(.footnote).foregroundStyle(.orange) }
                        if e.verification?.intact == false { Text("Le contenu a changé").font(.footnote).foregroundStyle(.red) }
                    }
                }
            }
            if page.items.isEmpty { Text("Le coffre est vide.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Preuves")
        .toolbar { if model.may(.analyse) { Button("Ajouter", systemImage: "plus") { isChoosing = true } } }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.item]) { result in
            do { file = try ChosenFile(result.get()) } catch { model.message = error.localizedDescription }
        }
        .sheet(item: $file) { model.message = outcome; outcome = nil } content: { AddEvidenceForm(file: $0, outcome: $outcome) }
    }
}

/// Files that the server does not have yet.
struct WaitingFiles: View {
    @Environment(LabModel.self) private var model

    var body: some View {
        if !model.waiting.isEmpty {
            Section("Sur l’iPhone, en attente du serveur") {
                ForEach(model.waiting) { u in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(u.name).lineLimit(1).truncationMode(.middle)
                        Text(u.refusal ?? "Partira au retour du serveur").font(.footnote).foregroundStyle(u.refusal == nil ? Color.secondary : .red)
                    }
                    .swipeActions { Button("Supprimer", role: .destructive) { Task { await model.discard(u) } } }
                }
            }
        }
    }
}

/// A file that the person picked. The phone reads it whole, so it is small; the
/// dashboard takes the big ones.
private nonisolated struct ChosenFile: Identifiable {
    static let limit = 64 << 20
    let id = UUID()
    let name: String
    let data: Data
    let date: Date

    struct TooBig: LocalizedError {
        var errorDescription: String? { "Le fichier dépasse \(Int64(ChosenFile.limit).formatted(.byteCount(style: .file))). Ajoutez-le depuis le dashboard." }
    }

    init(_ url: URL) throws {
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        let about = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        if (about.fileSize ?? 0) > Self.limit { throw TooBig() }
        name = url.lastPathComponent
        data = try Data(contentsOf: url)
        date = about.contentModificationDate ?? Date()
    }
}

private struct AddEvidenceForm: View {
    @Environment(LabModel.self) private var model
    @State private var note = ""
    let file: ChosenFile
    @Binding var outcome: String?

    var body: some View {
        ActionForm(title: "Ajouter une preuve", button: "Mettre au coffre") { _, _, _ in
            if try await !model.keep(file.data, named: file.name, note: note, collectedAt: file.date) {
                outcome = "Le serveur ne répond pas. Le fichier attend sur l’iPhone et partira tout seul."
            }
        } content: {
            Section {
                Fact("Fichier", file.name)
                Fact("Taille", Int64(file.data.count).formatted(.byteCount(style: .file)))
                Fact("Date du fichier", file.date)
                TextField("Note : d’où vient-il ?", text: $note, axis: .vertical)
            } footer: { Text("Le serveur le chiffre, calcule son empreinte et note chaque accès. N’ajoutez que ce que vous avez le droit de garder.") }
        }
    }
}

struct EvidenceView: View {
    @Environment(LabModel.self) private var model
    @State private var evidence = Loader<Evidence>()
    @State private var analysis = Loader<EvidenceAnalysis>()
    @State private var custody = Loader<Page<AuditEvent>>()
    @State private var action = Action()
    @State private var text: String?
    let id: String

    var body: some View {
        Loaded(loader: evidence, endpoint: model.api?.evidence(id: id)) { e in
            Section("Fichier") {
                Fact("Nature", French.word(.format, e.format))
                Fact("Taille", Int64(e.size).formatted(.byteCount(style: .file)))
                Fact("SHA-256", e.sha256)
                if !e.note.isEmpty { Text(e.note) }
                Fact("Recueilli", e.collectedAt)
                Fact("Ajouté", "\(e.addedAt.formatted(date: .abbreviated, time: .shortened)), par \(model.name(of: e.addedBy))")
                if let a = e.assetId { NavigationLink("Machine", value: Place.asset(a)) }
                if let o = e.operationId { NavigationLink("Opération", value: Place.operation(o)) }
            }
            if let d = e.destruction {
                Section("Contenu détruit") { Text(d.reason); Fact("Quand", d.at) }
            } else {
                Section("Intégrité") {
                    if let v = e.verification {
                        Label(v.intact ? "Intact, vérifié \(v.at.ago)" : "Le contenu ne correspond plus à son empreinte", systemImage: v.intact ? "checkmark.seal" : "xmark.seal").foregroundStyle(v.intact ? .green : .red)
                    }
                    ActionButton(title: "Vérifier maintenant", symbol: "checkmark.seal") { client, api, _ in evidence.set(try await client.call(api.verify(evidence: id))) }
                }
                if model.may(.analyse), e.format != .other {
                    Section { ActionButton(title: e.analysedAt == nil ? "Analyser" : "Analyser de nouveau", symbol: "waveform.path.ecg") { client, api, _ in analysis.set(try await client.call(api.analyse(evidence: id))) } }
                }
            }
            if let a = analysis.value { AnalysisSections(analysis: a) }
            if e.destruction == nil, e.format == .text || e.format == .flipper {
                Section("Contenu") {
                    if let text { Text(text).font(.caption.monospaced()).textSelection(.enabled) } else {
                        Button("Lire le contenu") {
                            Task { await action.run(model) { client, api, _ in text = String(decoding: try await client.call(api.content(of: id, limit: 256 << 10)), as: UTF8.self) } }
                        }.disabled(action.isRunning)
                        if let problem = action.problem { ProblemRow(problem) }
                    }
                }
            }
            if model.may(.analyse), e.analysedAt != nil || analysis.value != nil { AskSection(task: .explainEvidence, subject: id) }
            if let c = custody.value {
                Section("Qui y a touché") {
                    ForEach(c.items, id: \.sequence) { event in
                        LabeledContent(French.word(.action, event.action) ?? event.action) { Text("\(event.actor.kind == .human ? model.name(of: event.actor.id) : French.word(.principal, event.actor.kind)) · \(event.at.ago)") }.font(.footnote)
                    }
                }
            }
        }
        .navigationTitle(evidence.value?.name ?? "Preuve")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) { await custody.load(model.api?.custody(of: id), from: model) }
        .task(id: evidence.value?.analysedAt) { if evidence.value?.analysedAt != nil { await analysis.load(model.api?.analysis(of: id), from: model) } }
    }
}

private struct AnalysisSections: View {
    let analysis: EvidenceAnalysis

    var body: some View {
        if let c = analysis.capture {
            Section("Capture") {
                Fact("Paquets", c.packets.formatted())
                Fact("Du", c.startedAt)
                Fact("au", c.endedAt)
                if !c.complete { Label("La capture n’a pas été lue en entier.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            if !c.exposures.isEmpty {
                Section { ForEach(c.exposures, id: \.self) { x in Fact(x.protocol, "\(x.client) → \(x.server):\(x.port)") } } header: { Text("Passé en clair") } footer: { Text("L’analyse ne garde aucun mot de passe.") }
            }
            Section("Protocoles") { ForEach(c.protocols.prefix(12), id: \.name) { p in Fact(p.name, plural(p.packets, "paquet")) } }
            Section("Conversations") {
                ForEach(c.conversations.prefix(20), id: \.self) { x in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(x.client) → \(x.server) \(x.transport.rawValue)/\(x.port)").font(.footnote.monospaced())
                        Text("\(Int64(x.bytes).formatted(.byteCount(style: .file)))\(x.names.isEmpty ? "" : " · \(x.names.joined(separator: ", "))")").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !c.names.isEmpty { Section("Noms demandés") { ForEach(c.names.prefix(30), id: \.name) { n in Fact(n.name, "\(n.count) fois") } } }
        }
        if let s = analysis.signal {
            Section {
                Fact("Technologie", s.technology.isEmpty ? French.word(.signalKind, s.kind) : s.technology)
                ForEach(s.details, id: \.self) { d in Fact(d.name, d.value) }
                if let o = s.opinion { Label(French.text(o.reason), systemImage: o.level == .weak ? "lock.open" : "lock.trianglebadge.exclamationmark").foregroundStyle(o.level == .weak ? .red : .orange) }
                if !s.buttons.isEmpty { Fact("Boutons", s.buttons.joined(separator: ", ")) }
                if !s.hidden.isEmpty { Text("Présents dans le fichier, non affichés : \(s.hidden.joined(separator: ", "))").font(.footnote).foregroundStyle(.secondary) }
            } header: { Text(French.word(.signalKind, s.kind)) } footer: { Text("Lecture seule : l’app n’émet et ne copie rien.") }
        }
        if !analysis.assets.isEmpty { Section("Machines reconnues") { ForEach(analysis.assets, id: \.self) { a in NavigationLink(a.address, value: Place.asset(a.assetId)) } } }
        if !analysis.watched.isEmpty { Section("Indicateurs surveillés") { ForEach(analysis.watched, id: \.self) { w in Fact(w.value, w.source) }.foregroundStyle(.red) } }
        if !analysis.limitations.isEmpty { Section("Limites") { ForEach(analysis.limitations, id: \.self) { Text(French.text($0)).font(.footnote) } } }
    }
}
#endif
