import CyberDesign
import SwiftUI
import WatchBridge

/// Télécommande du scan : l'iPhone tient la caméra et décide ; la montre montre son état, vibre et transmet les gestes.
struct SurveyScreen: View {
    @Environment(WatchModel.self) private var model
    @State private var isLarge = false
    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(spacing: 8) {
                if let s = model.survey { state(s) } else { absent }
                NavigationLink { WristGuide() } label: { Label("Ce que disent les vibrations", systemImage: "applewatch.radiowaves.left.and.right").font(.footnote) }.buttonStyle(.plain).foregroundStyle(CW.secondary).padding(.top, 6)
            }.frame(maxWidth: .infinity)
        }
        .navigationTitle("Plan 3D")
        .onAppear { model.enterSurvey() }
        .onDisappear { model.leaveSurvey() }
        .sheet(isPresented: $model.isNoting) { NoteSheet() }
        .sheet(isPresented: $isLarge) { if let c = model.survey?.chart { ChartView(chart: c).frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea(edges: .bottom) } }
    }
    @ViewBuilder private func state(_ s: SurveyStatus) -> some View {
        if let c = s.chart { live(s, c) } else { words(s) }
        if s.stage == .working { ProgressView() }
        ForEach(s.commands, id: \.self) { button($0, isMain: $0 == s.commands.first) }
        if s.stage == .closed, s.commands.isEmpty { button(.status, isMain: false) }
        if s.chart != nil { Text(s.detail).font(.footnote).foregroundStyle(CW.secondary).multilineTextAlignment(.center) }
        if s.notes > 0 { Label("\(s.notes) note\(s.notes > 1 ? "s" : "")", systemImage: "mappin.and.ellipse").font(.footnote).foregroundStyle(CW.secondary) }
    }
    /// Le plan d'abord, la consigne par-dessus, et le bouton principal encore à l'écran.
    private func live(_ s: SurveyStatus, _ c: SurveyChart) -> some View {
        Button { isLarge = true } label: { ChartView(chart: c).frame(maxWidth: .infinity) }
            .buttonStyle(.plain)
            .containerRelativeFrame(.vertical) { h, _ in max(80, h * 0.62) }
            .overlay(alignment: .topLeading) { if let p = c.share { Text("\(p) %").font(.footnote.bold().monospacedDigit()).foregroundStyle(CW.tint).accessibilityHidden(true) } }
            .overlay(alignment: .bottom) {
                if let a = s.advice {
                    HStack(spacing: 6) {
                        if let h = s.heading { Image(systemName: "arrow.up").fontWeight(.heavy).rotationEffect(.degrees(h)).animation(.snappy, value: h).accessibilityHidden(true) }
                        Text(a).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .font(.footnote.bold()).foregroundStyle(s.isUrgent ? .black : .white).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(s.isUrgent ? CW.orange : Color.black.opacity(0.75), in: .rect(cornerRadius: 10)).allowsHitTesting(false)
                }
            }
    }
    @ViewBuilder private func words(_ s: SurveyStatus) -> some View {
        // La flèche prend la place du symbole : le bouton principal reste entier à l'écran.
        if let h = s.heading {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up").font(.system(size: 30, weight: .heavy)).foregroundStyle(CW.orange).rotationEffect(.degrees(h)).animation(.snappy, value: h).frame(width: 36, height: 36).accessibilityHidden(true)
                if let a = s.advice { Text(a).font(.footnote.bold()).fixedSize(horizontal: false, vertical: true) }
            }
        } else if let a = s.advice {
            Label(a, systemImage: s.isUrgent ? "exclamationmark.triangle.fill" : "info.circle").font(.footnote.bold())
                .foregroundStyle(s.isUrgent ? .black : CW.secondary).padding(.horizontal, 10).padding(.vertical, 5)
                .background(s.isUrgent ? CW.orange : .clear, in: .rect(cornerRadius: 12))
        }
        Text(s.title).font(.system(.title2, design: .rounded).bold().monospacedDigit()).foregroundStyle(s.stage == .closed ? .white : CW.tint).multilineTextAlignment(.center).minimumScaleFactor(0.6)
        Text(s.detail).font(.footnote).foregroundStyle(CW.secondary).multilineTextAlignment(.center)
    }
    @ViewBuilder private var absent: some View {
        Image(systemName: "iphone.slash").font(.title).foregroundStyle(CW.orange)
        Text("iPhone injoignable").font(.headline)
        Text("Ouvrez CYBER WATCH sur l'iPhone, à portée de la montre.").font(.footnote).foregroundStyle(CW.secondary).multilineTextAlignment(.center)
        button(.status, isMain: false)
    }
    @ViewBuilder private func button(_ c: SurveyCommand, isMain: Bool) -> some View {
        let b = Button { model.ask(c) } label: { Label(c.title, systemImage: c.symbol).frame(maxWidth: .infinity) }.disabled(model.isAsking)
        // Double toucher des doigts : l'autre main tient l'iPhone.
        if isMain { b.buttonStyle(.borderedProminent).handGestureShortcut(.primaryAction, isEnabled: c.isReversible) } else { b.buttonStyle(.bordered) }
    }
}

/// L'endroit visé est déjà retenu par l'iPhone : on peut baisser le bras pour dicter.
private struct NoteSheet: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Label("Endroit retenu", systemImage: "mappin.and.ellipse").font(.footnote).foregroundStyle(CW.tint)
                TextFieldLink(prompt: Text("Votre note")) { Label("Dicter", systemImage: "mic.fill").frame(maxWidth: .infinity) } onSubmit: { model.note($0) }
                    .buttonStyle(.borderedProminent)
                ForEach(SurveyNote.usual, id: \.self) { t in Button { model.note(t) } label: { Text(t).frame(maxWidth: .infinity) }.buttonStyle(.bordered) }
            }
        }
    }
}

/// Chaque rythme, à essayer avant d'en avoir besoin.
struct WristGuide: View {
    @AppStorage(Wrist.key) private var isOn = true
    var body: some View {
        List {
            Section { Toggle("Vibrations du scan", isOn: $isOn) }
            Section {
                ForEach(SurveyCue.allCases, id: \.self) { c in Button(c.title) { Wrist.play(c.beats) } }
            } header: { Text("Touchez pour sentir") } footer: { Text("Le rythme dit quoi faire sans quitter l'iPhone des yeux.") }
        }.navigationTitle("Vibrations")
    }
}
