import CyberDesign
import Cymatics
import SwiftUI

/// Figures de vibration et roses des cathédrales. Couronne : notes ou fréquence. Doigt : photo à gauche, figure à droite.
struct CymaScreen: View {
    @State private var model = CymaModel()
    @State private var split = 0.5
    @State private var showsMenu = false
    @FocusState private var hasCrown: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader { g in
            // Le disque laisse les coins libres : les boutons s'y logent.
            let d = max(60, min(g.size.width - 4, g.size.height - 34))
            ZStack(alignment: .top) {
                disc(d).frame(maxWidth: .infinity)
                HStack(alignment: .bottom) {
                    corner("list.bullet", "Choisir une figure") { showsMenu = true }
                    Spacer(minLength: 2)
                    caption
                    Spacer(minLength: 2)
                    corner(model.isPlaying ? "speaker.wave.2.fill" : "speaker.slash.fill", model.isPlaying ? "Couper le son" : "Écouter le son", on: model.isPlaying) { model.toggleSound() }
                }
                .padding(.horizontal, 8).padding(.bottom, 6)
                .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .background(.black)
        .navigationTitle(model.bench == .rose ? model.rose?.name ?? "Cymatique" : model.bench.title)
        .task { await model.start(); hasCrown = true }
        .onDisappear { model.stop() }
        .onChange(of: phase) { _, p in if p == .background { model.stop() } }
        .sheet(isPresented: $showsMenu, onDismiss: { hasCrown = true }) { NavigationStack { CymaMenu(model: model, close: { showsMenu = false }) } }
        .alert("Cymatique", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.dismissProblem() } })) { Button("OK") {} } message: { Text(model.problem ?? "") }
    }

    private func disc(_ d: CGFloat) -> some View {
        ZStack {
            if let image = model.image { Image(decorative: image, scale: 1).resizable().interpolation(.high) } else { ProgressView() }
            if model.bench == .rose, let rose = model.rose, split > 0.01 {
                Image("rose-\(rose.id)").resizable().clipShape(Circle())
                    .mask(alignment: .leading) { Rectangle().frame(width: d * split) }
                if split < 0.99 { Rectangle().fill(CW.orange).frame(width: 1.5).offset(x: d * (split - 0.5)) }
            }
        }
        .frame(width: d, height: d).clipShape(Circle()).contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 4).onChanged { v in if model.bench == .rose { split = min(1, max(0, v.location.x / d)) } })
        .focusable().focused($hasCrown)
        .digitalCrownRotation($model.crown, from: model.crownRange.lowerBound, through: model.crownRange.upperBound, by: model.countsNotes ? 1 : nil,
                              sensitivity: model.countsNotes ? .low : .high, isContinuous: false, isHapticFeedbackEnabled: model.countsNotes)
        // Les bornes changent avec la figure : la couronne repart sur une vue neuve.
        .id("\(model.bench.id) \(model.mode.id) \(model.rose?.symmetry ?? 0)")
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage)
        .accessibilityLabel(model.image == nil ? "Calcul en cours" : "Figure calculée").accessibilityValue("\(value), \(detail)")
    }

    private var caption: some View {
        VStack(spacing: 0) {
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(detail).font(.system(size: 11)).foregroundStyle(CW.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7).accessibilityHidden(true)
    }
    private var value: String {
        guard model.countsNotes else { return CymaText.hertz(model.frequency) }
        let n = Int(model.crown.rounded())
        return "\(n) \(model.mode == .chord ? "note" : "fréquence")\(n > 1 ? "s" : "")"
    }
    private var detail: String {
        if let s = model.figure?.score, model.bench == .rose { return "ressemblance \(s.formatted(.number.precision(.fractionLength(2))))" }
        if let m = model.figure?.mode, model.bench != .rose { return "mode (\(m.m),\(m.n)) à \(CymaText.hertz(m.frequency))" }
        if let w = model.figure?.wavelength { return "onde de \((w * 1000).formatted(.number.precision(.fractionLength(1)))) mm" }
        return " "
    }
    private func corner(_ symbol: String, _ label: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38)
                .background(on ? AnyShapeStyle(CW.green) : AnyShapeStyle(.ultraThinMaterial), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(on ? .black : CW.green).accessibilityLabel(label)
    }
}

enum CymaText {
    static func hertz(_ f: Double) -> String { "\(f.formatted(.number.precision(.fractionLength(f < 1000 ? 1 : 0)))) Hz" }
}

private struct CymaMenu: View {
    let model: CymaModel
    let close: () -> Void
    var body: some View {
        List {
            Section("Cathédrales") {
                ForEach(model.roses) { r in
                    row(r.name, "symétrie \(r.symmetry) · ressemblance \(r.scores[11].formatted(.number.precision(.fractionLength(2))))", model.bench == .rose && model.rose?.id == r.id) { model.choose(r) }
                }
            }
            if model.bench == .rose {
                Section("Affichage") { ForEach(CymaModel.Mode.allCases) { m in row(m.title, nil, model.mode == m) { model.choose(m) } } }
                if let r = model.rose { Section { NavigationLink { CymaChord(rose: r) } label: { Label("Les 12 notes", systemImage: "music.note.list") } } }
            }
            Section("Autres vibrations") {
                ForEach(CymaModel.Bench.allCases.filter { $0 != .rose }) { b in
                    Button { model.choose(b); close() } label: { HStack { Label(b.title, systemImage: b.symbol); Spacer(); check(model.bench == b) } }
                }
            }
            Section { NavigationLink { CymaNotes(roses: model.roses) } label: { Label("À savoir, photos", systemImage: "info.circle") } }
        }
        .navigationTitle("Figures")
    }
    private func row(_ title: String, _ detail: String?, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { action(); close() } label: {
            HStack {
                VStack(alignment: .leading) { Text(title); if let detail { Text(detail).font(.caption2).foregroundStyle(CW.secondary) } }
                Spacer()
                check(on)
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func check(_ on: Bool) -> some View { if on { Image(systemName: "checkmark").foregroundStyle(CW.green) } }
}

private struct CymaChord: View {
    let rose: Rose
    var body: some View {
        List {
            Section {
                ForEach(rose.chord(12)) { n in
                    let p = Pitch.name(n.frequency)
                    HStack {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(CymaText.hertz(n.frequency)).monospacedDigit()
                            Text("\(p.note) \(p.cents < 0 ? "−" : "+")\(abs(p.cents))").font(.caption2).foregroundStyle(CW.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(n.share.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                            if let c = n.confidence { Text("sûre \(c)/\(rose.trials)").font(.caption2).foregroundStyle(c >= 10 ? CW.green : c >= 6 ? CW.secondary : CW.orange) }
                        }
                    }
                }
            } footer: { Text("Plaque d'aluminium de 80 cm, 1 mm d'épaisseur. « Sûre » : essais, photo un peu décalée, qui gardent cette note. La4 = 440 Hz, écart en centièmes de demi-ton.") }
            if rose.size > 0 {
                Section { Text("À la taille de la vraie rose, \(rose.size.formatted()) m, tout serait \(Int((rose.size * rose.size / 0.64).rounded())) fois plus grave.").font(.caption) }
            }
        }
        .navigationTitle(rose.name)
    }
}

private struct CymaNotes: View {
    let roses: [Rose]
    var body: some View {
        List {
            Section("À savoir") {
                Text("Accord jouable : la figure reste visible tant que le son dure. Clair : ça vibre le plus.")
                Text("Image instantanée : plus fidèle, mais elle n'existe qu'à l'instant où toutes les notes tombent en phase.")
                Text("Eau, plaque et membrane : lignes blanches, rien ne bouge ; orange, en haut ; bleu, en bas.")
                Text("De fausses roses, aux anneaux mélangés, trouvent souvent un accord aussi bon : l'accord décrit la rose, il ne prouve pas un son caché.")
                Text("Les notes graves s'entendent mieux avec des écouteurs.")
            }.font(.caption)
            Section("Fausses roses aussi bonnes") {
                ForEach(roses) { r in HStack { Text(r.name); Spacer(); Text("\(r.matchingFakes.count) sur \(r.matchingFakes.total)").foregroundStyle(CW.secondary) }.font(.caption) }
            }
            Section("Photos, redressées et recadrées") {
                ForEach(roses) { r in
                    VStack(alignment: .leading) {
                        Text("\(r.name). \(r.who).").font(.caption)
                        Text(r.credit).font(.caption2).foregroundStyle(CW.secondary)
                        if !r.license.isEmpty { Text(r.license.replacingOccurrences(of: "https://", with: "")).font(.system(size: 9)).foregroundStyle(CW.secondary) }
                    }
                }
                Text("Source : Wikimedia Commons.").font(.caption2)
            }
        }
        .navigationTitle("À savoir")
    }
}
