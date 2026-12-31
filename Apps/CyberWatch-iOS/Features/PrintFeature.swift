import CyberDesign
import Survey
import SwiftUI

/// Prépare un scan pour une imprimante 3D : un volume fermé, à la taille voulue.
@Observable
final class PrintModel {
    let capture: Capture
    let source = SkinScene()
    private(set) var result = SkinScene()
    private(set) var solid: Solid?
    private(set) var isWorking = false
    private(set) var problem: String?
    var kind = Solid.Kind.shell
    /// Plus grand côté de la pièce imprimée, en centimètres, et épaisseur des parois d'une maquette, en millimètres.
    var length = 12.0
    var wall = 2.0
    init(_ c: Capture) { capture = c }

    /// Taille réelle de ce qui reste après la coupe.
    private var size: V3 { V3((0..<3).map { capture.realSize[$0] * max(0.02, source.high[$0] - source.low[$0]) }) }
    /// Rapport entre la pièce imprimée et le vrai objet.
    var ratio: Double { length / 100 / max(0.01, size.max()) }
    var scaleText: String { ratio >= 1 ? "Taille réelle × \(Units.number(ratio, 1))" : "Échelle 1/\(Units.number(1 / ratio, 0))" }

    func prepare() async {
        isWorking = true; problem = nil
        defer { isWorking = false }
        let s = await source.edited(), kind = kind, thick = wall / 1000 / ratio
        // Le bas de la coupe ferme le dessous de l'objet.
        guard let first = source.skin?.bounds, !s.isEmpty else { problem = Solid.Problem.empty.errorDescription; return }
        let base = Double(first.min.y) + Double(first.max.y - first.min.y) * source.low[1]
        do {
            let made = try await Task.detached(priority: .userInitiated) { try Solid(s, kind, thickness: thick, base: kind == .full ? base : nil) }.value
            let w = SkinScene()
            w.look = .relief
            w.show(made.skin, voxel: 0.01)
            result = w; solid = made
        } catch { problem = error.localizedDescription }
    }
    func back() { solid = nil }
}

struct PrintView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: PrintModel
    @State private var file: ExportFile?
    @State private var isWriting = false
    init(_ c: Capture) { _model = State(initialValue: PrintModel(c)) }

    var body: some View {
        let s = model.solid == nil ? model.source : model.result
        ZStack {
            CW.background.ignoresSafeArea()
            if s.isReady { Hosted(view: s.view).id(ObjectIdentifier(s)).ignoresSafeArea(edges: .horizontal) }
            else if let p = s.problem { ContentUnavailableView("Scan illisible", systemImage: "exclamationmark.triangle", description: Text(p)) }
            else { ProgressView("Ouverture du scan…") }
        }
        .safeAreaInset(edge: .bottom) { if s.isReady { panel } }
        .navigationTitle("Imprimer en 3D").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            if let m = model.solid { ToolbarItem(placement: .primaryAction) { share(m) } }
        }
        .task { await model.source.load(app.survey.archive, model.capture) }
        .sheet(item: $file) { ShareSheet(file: $0) }
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange) }
            if let m = model.solid { ready(m) } else { settings }
        }.padding().frame(maxWidth: .infinity, alignment: .leading).background(CW.surface, in: .rect(cornerRadius: 22)).padding([.horizontal, .bottom])
    }
    @ViewBuilder private var settings: some View {
        @Bindable var scene = model.source
        Picker("Type", selection: $model.kind) { ForEach(Solid.Kind.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
        Text(model.kind.detail).font(.caption).foregroundStyle(CW.secondary)
        HStack { Text("Couper le bas").font(.callout).frame(width: 118, alignment: .leading); Slider(value: $scene.low[1], in: 0...0.9).accessibilityLabel("Couper le bas") }
        HStack { Text("Couper le haut").font(.callout).frame(width: 118, alignment: .leading); Slider(value: $scene.high[1], in: 0.1...1).accessibilityLabel("Couper le haut") }
        HStack {
            Text("Plus grand côté").font(.callout)
            Slider(value: $model.length, in: 3...30, step: 1).accessibilityLabel("Plus grand côté")
            Text("\(Units.number(model.length, 0)) cm").font(.callout.monospacedDigit()).frame(width: 54, alignment: .trailing)
        }
        if model.kind == .shell { Picker("Épaisseur", selection: $model.wall) { ForEach([1.2, 2, 3, 4], id: \.self) { Text("\(Units.number($0, $0 == 1.2 ? 1 : 0)) mm").tag($0) } }.pickerStyle(.segmented).accessibilityLabel("Épaisseur des parois") }
        HStack {
            Text(model.scaleText).font(.callout).foregroundStyle(CW.secondary)
            Spacer()
            Button { Task { await model.prepare() } } label: { if model.isWorking { HStack { ProgressView(); Text("Préparation…") } } else { Text("Préparer") } }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(model.isWorking)
        }
    }
    @ViewBuilder private func ready(_ m: Solid) -> some View {
        let p = m.printed(model.ratio), grams = m.volume * pow(model.ratio * 100, 3)
        Text("\(Units.number(p.x / 10, 1)) × \(Units.number(p.y / 10, 1)) × \(Units.number(p.z / 10, 1)) cm").font(.headline.monospacedDigit()).foregroundStyle(CW.green)
        Label(m.isClosed ? "Volume fermé, sans aucun trou" : "Il reste un trou : le logiciel de l'imprimante devra le réparer", systemImage: m.isClosed ? "checkmark.seal" : "exclamationmark.triangle").font(.callout).foregroundStyle(m.isClosed ? CW.green : CW.orange)
        Text("\(Units.number(grams, 0)) cm³ si la pièce est pleine. \(model.scaleText)." + (m.bridged > 0 ? " Trous refermés jusqu'à \(Units.centimetres(m.bridged)) de large sur le vrai objet." : "")).font(.caption).foregroundStyle(CW.secondary)
        HStack {
            Button("Changer les réglages") { model.back() }.buttonStyle(.bordered)
            Spacer()
            if isWriting { ProgressView() } else { Button("Fichier 3MF") { write3MF(m) }.buttonStyle(.borderedProminent).foregroundStyle(.black) }
        }
    }
    private func share(_ m: Solid) -> some View {
        Menu {
            Button { write3MF(m) } label: { Text("Impression 3D (3MF)"); Text("Bambu, Prusa, Cura, Orca") }
            Button { writeSTL(m) } label: { Text("Impression 3D (STL)"); Text("Pour les logiciels plus anciens, en millimètres") }
        } label: { Label("Partager", systemImage: "square.and.arrow.up") }.disabled(isWriting)
    }
    private func write3MF(_ m: Solid) {
        let name = model.capture.name, ratio = model.ratio, safe = String(name.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "-" }), url = ExportFile.folder.appending(path: "\(safe).3mf")
        isWriting = true
        Task {
            do { try await Task.detached(priority: .userInitiated) { try m.write3MF(ratio, name: name, to: url) }.value; file = ExportFile(url: url) }
            catch { app.survey.report(error.localizedDescription) }
            isWriting = false
        }
    }
    private func writeSTL(_ m: Solid) {
        let ratio = model.ratio
        isWriting = true
        Task {
            let d = await Task.detached(priority: .userInitiated) { m.stl(ratio) }.value
            file = app.survey.export("\(model.capture.name).stl", d)
            isWriting = false
        }
    }
}
