import CyberDesign
import Survey
import SwiftUI

/// Réunion de deux scans : deux endroits montrés sur chacun, puis les surfaces communes s'ajustent.
@Observable
final class JoinModel {
    enum Step { case choose, first, second, working, result }
    let base: Capture
    private(set) var other: Capture?
    private(set) var step = Step.choose
    private(set) var problem: String?
    private(set) var match: Joiner.Match?
    private(set) var stage = "Ajustement des deux scans…"
    private(set) var isKeeping = false
    let left = SkinScene(), right = SkinScene()
    /// Le résultat, à regarder avant de le garder.
    private(set) var whole = SkinScene()
    @ObservationIgnored private var merged: Skin?
    init(_ c: Capture) { base = c }

    /// Vue à l'écran en ce moment.
    var scene: SkinScene? { switch step { case .first: left; case .second: right; case .result: whole; default: nil } }
    func choose(_ c: Capture, _ archive: SurveyArchive) async {
        other = c; problem = nil; stage = "Mise en place d'après les murs…"; step = .working
        await left.load(archive, base)
        await right.load(archive, c)
        // Les murs suffisent souvent. Sinon, la personne montre deux endroits.
        if let a = left.skin, let b = right.skin {
            let found = await Task.detached(priority: .userInitiated) { () -> (Joiner.Match, Skin)? in
                let j = Joiner(a, b)
                return j.guessed().map { ($0, j.merged($0)) }
            }.value
            if let (m, s) = found { show(m, s); return }
        }
        step = .first
    }
    private func show(_ m: Joiner.Match, _ s: Skin) {
        match = m; merged = s
        let w = SkinScene()
        w.show(s, voxel: max(base.voxel, other?.voxel ?? 0))
        whole = w
        step = .result
    }
    func back() {
        problem = nil
        switch step { case .first: step = .choose; case .second, .result: step = .first; default: break }
    }
    func next() async {
        problem = nil
        if step == .first { step = .second; return }
        guard step == .second, let a = left.skin, let b = right.skin else { return }
        let p = left.points, q = right.points
        stage = "Ajustement des deux scans…"; step = .working
        do {
            let (m, s) = try await Task.detached(priority: .userInitiated) {
                let start = try Joiner.start(p, q), j = Joiner(a, b), m = try j.refined(start)
                return (m, j.merged(m))
            }.value
            show(m, s)
        } catch { problem = error.localizedDescription; step = .first }
    }
    func keep(_ survey: SurveyModel) async -> Bool {
        guard let other, let match, let merged else { return false }
        isKeeping = true
        defer { isKeeping = false }
        return await survey.join(base, other, match, merged)
    }
}

struct JoinView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: JoinModel
    /// `other` : déjà reconnu comme la même pièce.
    private let other: Capture?
    init(_ c: Capture, with other: Capture? = nil) { _model = State(initialValue: JoinModel(c)); self.other = other }

    var body: some View {
        ZStack {
            CW.background.ignoresSafeArea()
            if model.step == .choose { choices }
            else if model.step == .working { ProgressView(model.stage) }
            else if let s = model.scene {
                if s.isReady { Hosted(view: s.view).id(ObjectIdentifier(s)).gesture(SpatialTapGesture().onEnded { if model.step != .result { s.touch($0.location) } }).ignoresSafeArea(edges: .horizontal) }
                else if let p = s.problem { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(p)) }
                else { ProgressView("Ouverture du scan…") }
            }
        }
        .safeAreaInset(edge: .bottom) { if model.scene != nil { panel } }
        .navigationTitle("Réunir deux scans").navigationBarTitleDisplayMode(.inline)
        .task { if let other, model.step == .choose { await model.choose(other, app.survey.archive) } }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() }.disabled(model.isKeeping) } }
    }
    private var choices: some View {
        let others = app.survey.captures.filter { $0.id != model.base.id }
        return List {
            Section {
                if others.isEmpty { Text("Il faut un second scan 3D du même endroit.").foregroundStyle(CW.secondary) }
                ForEach(others) { c in Button { Task { await model.choose(c, app.survey.archive) } } label: { CaptureRow(capture: c, thumbnail: app.survey.archive.thumbnail(c.id)) }.buttonStyle(.plain) }
            } header: { Text("Réunir « \(model.base.name) » avec") } footer: { Text("Les deux scans doivent montrer une partie commune : un mur, une porte, un coin de pièce. Les originaux ne sont pas modifiés.") }.cyberRow()
        }.cyberScreen()
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
            if model.step == .result, let m = model.match { result(m) } else if let s = model.scene { pointing(s) }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    @ViewBuilder private func pointing(_ s: SkinScene) -> some View {
        let isFirst = model.step == .first
        Text(isFirst ? "1. \(model.base.name)" : "2. \(model.other?.name ?? "")").font(.headline)
        Text(isFirst ? "Touchez deux endroits que l'on voit aussi dans l'autre scan, le plus loin possible l'un de l'autre." : "Touchez les deux mêmes endroits, dans le même ordre.").font(.callout).foregroundStyle(CW.secondary)
        HStack {
            Button("Retour") { model.back() }.buttonStyle(.bordered)
            Text("\(s.points.count) sur 2").font(.callout.monospacedDigit()).foregroundStyle(CW.secondary)
            Spacer()
            Button(isFirst ? "Suivant" : "Réunir") { Task { await model.next() } }.buttonStyle(.borderedProminent).disabled(s.points.count < 2)
        }
    }
    @ViewBuilder private func result(_ m: Joiner.Match) -> some View {
        HStack {
            Text("Écart habituel : \(Units.number(m.gap * 1000, 0)) mm").font(.headline).foregroundStyle(CW.ink)
            Spacer()
            Text("\(Units.squareMetres(m.common)) en commun").font(.caption).foregroundStyle(CW.secondary)
        }
        if m.isLoose { Label("La partie commune ne bloque pas tous les sens : elle peut avoir glissé. Vérifiez que les murs se prolongent bien.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(CW.orange) }
        Text("Regardez les murs de près avant de garder. L'écart ne vaut que pour la partie commune : loin d'elle, il grandit.").font(.caption).foregroundStyle(CW.secondary)
        HStack {
            Button("Placer moi-même") { model.back() }.buttonStyle(.bordered).disabled(model.isKeeping)
            Spacer()
            Button { Task { if await model.keep(app.survey) { dismiss() } } } label: { if model.isKeeping { HStack { ProgressView(); Text("Enregistrement…") } } else { Text("Garder") } }.buttonStyle(.borderedProminent).disabled(model.isKeeping)
        }
    }
}
