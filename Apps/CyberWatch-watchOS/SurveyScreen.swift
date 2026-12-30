import CyberDesign
import SwiftUI
import WatchBridge

/// Télécommande du Plan 3D : l'iPhone tient la caméra et décide ; la montre montre son état, vibre et transmet les gestes.
struct SurveyScreen: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        let s = model.survey
        ScrollView {
            VStack(spacing: 8) {
                if let s {
                    if let a = s.advice {
                        Label(a, systemImage: s.isUrgent ? "exclamationmark.triangle.fill" : "info.circle").font(.footnote.bold())
                            .foregroundStyle(s.isUrgent ? .black : CW.secondary).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(s.isUrgent ? CW.orange : .clear, in: .rect(cornerRadius: 12))
                    }
                    Text(s.title).font(.system(.title2, design: .rounded).bold().monospacedDigit()).foregroundStyle(s.stage == .closed ? .white : CW.green).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                    Text(s.detail).font(.footnote).foregroundStyle(CW.secondary).multilineTextAlignment(.center)
                    if s.stage == .working { ProgressView() }
                    ForEach(s.commands, id: \.self) { button($0, isMain: $0 == s.commands.first) }
                    if s.stage == .closed { button(.status, isMain: false) }
                } else {
                    Image(systemName: "iphone.slash").font(.title).foregroundStyle(CW.orange)
                    Text("iPhone injoignable").font(.headline)
                    Text("Ouvrez CYBER WATCH sur l'iPhone, à portée de la montre.").font(.footnote).foregroundStyle(CW.secondary).multilineTextAlignment(.center)
                    button(.status, isMain: false)
                }
            }.frame(maxWidth: .infinity)
        }
        .navigationTitle("Plan 3D")
        .onAppear { model.enterSurvey() }
        .onDisappear { model.leaveSurvey() }
    }
    @ViewBuilder private func button(_ c: SurveyCommand, isMain: Bool) -> some View {
        let b = Button { model.ask(c) } label: { Label(c.title, systemImage: c.symbol).frame(maxWidth: .infinity) }.disabled(model.isAsking)
        // Le double toucher des doigts ne sert qu'au mètre : une pièce ne doit pas se terminer par erreur.
        if isMain { b.buttonStyle(.borderedProminent).foregroundStyle(.black).handGestureShortcut(.primaryAction, isEnabled: c == .point || c == .reset) } else { b.buttonStyle(.bordered) }
    }
}
