import CyberDesign
import Survey
import SwiftUI

/// Chiffrer des travaux d'après le métré. Les prix sont ceux de la personne, gardés d'un bâtiment à l'autre.
struct QuoteView: View {
    @Environment(AppModel.self) private var app
    let building: UUID
    @AppStorage("quoteList") private var stored = Data()
    @State private var opened: Quote.Line?
    @State private var file: ExportFile?

    private var quote: Quote { app.survey.building(building)?.quote ?? (try? JSONDecoder().decode(Quote.self, from: stored)) ?? Quote() }
    var body: some View {
        if let b = app.survey.building(building) { content(b, quote) }
    }
    private func content(_ b: Building, _ q: Quote) -> some View {
        let rows = q.rows(b.plan), t = q.totals(b.plan)
        return List {
            Section {
                ForEach(q.lines) { l in
                    Button { opened = l } label: { line(l, rows.first { $0.id == l.id }, b.plan) }.foregroundStyle(CW.ink)
                }
                .onDelete { i in change { $0.lines.remove(atOffsets: i) } }
                Button("Ajouter une ligne", systemImage: "plus") { let l = Quote.Line(title: "", unit: .fixed); change { $0.lines.append(l) }; opened = l }
            } header: { Text("Travaux") } footer: { Text(rows.isEmpty ? "Touchez une ligne et écrivez votre prix : la quantité est déjà mesurée." : "Les quantités suivent le plan si vous le corrigez.") }.cyberRow()
            Section {
                Picker("TVA", selection: Binding { q.tax } set: { v in change { $0.tax = v } }) { ForEach([0, 5.5, 10, 20], id: \.self) { Text($0 == 0 ? "Sans" : "\(Units.number($0, $0 == 5.5 ? 1 : 0)) %").tag($0) } }
                if q.tax > 0 { total("Hors taxes", t.net, false); total("TVA", t.tax, false) }
                total("Total", t.all, true)
            } footer: { Text("Choisissez le taux qui s'applique à vos travaux. Une estimation n'est pas un devis signé.") }.cyberRow()
            if !rows.isEmpty {
                Section {
                    Button("Partager l'estimation (PDF)", systemImage: "square.and.arrow.up") { file = app.survey.export("\(b.name) - estimation.pdf", PlanDrawing.quote(b, q, Report(head: .current, logo: Letterhead.logo))) }
                    NavigationLink { LetterheadView() } label: { Label("Nom et logo", systemImage: "person.text.rectangle") }
                }.cyberRow()
            }
        }
        .navigationTitle("Estimation").navigationBarTitleDisplayMode(.inline).cyberScreen()
        .sheet(item: $opened) { l in QuoteLineSheet(line: l, plan: b.plan, quote: q) { n in change { c in if let i = c.lines.firstIndex(where: { $0.id == n.id }) { c.lines[i] = n } } } }
        .sheet(item: $file) { ShareSheet(file: $0) }
    }
    private func line(_ l: Quote.Line, _ r: Quote.Row?, _ p: FloorPlan) -> some View {
        let detail: String = if let r { "\(r.amount) à \(Units.euros(r.price))" } else { "\(Units.number(quote.quantity(l, on: p), 1)) \(l.unit.title)" }
        let place: String = r?.place.map { ", \($0)" } ?? ""
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(l.title.isEmpty ? "Sans titre" : l.title)
                Text(detail + place).font(.caption).foregroundStyle(CW.secondary)
            }
            Spacer()
            Text(r.map { Units.euros($0.total) } ?? "Prix à écrire").font(.body.monospacedDigit()).foregroundStyle(r == nil ? CW.secondary : CW.ink)
        }.accessibilityElement(children: .combine)
    }
    private func total(_ t: String, _ v: Double, _ isStrong: Bool) -> some View {
        LabeledContent(t) { Text(Units.euros(v)).font(.body.monospacedDigit().weight(isStrong ? .bold : .regular)).foregroundStyle(CW.ink) }
    }
    private func change(_ body: (inout Quote) -> Void) {
        var q = quote
        body(&q)
        app.survey.change(building) { $0.quote = q }
        stored = (try? JSONEncoder().encode(q.asList)) ?? stored
    }
}

private struct QuoteLineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var line: Quote.Line
    let plan: FloorPlan, quote: Quote, save: (Quote.Line) -> Void
    /// Un texte, et pas un nombre : un zéro déjà écrit changerait 25 en 250.
    @State private var price = ""
    @FocusState private var isTyping: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Travaux", text: $line.title).focused($isTyping)
                    Picker("Compter", selection: $line.unit) { ForEach(Quote.Unit.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("Où", selection: $line.room) { Text("Partout").tag(UUID?.none); ForEach(plan.rooms) { Text($0.name).tag(UUID?.some($0.id)) } }
                }.cyberRow()
                Section {
                    LabeledContent("Prix hors taxes") {
                        HStack { TextField("0", text: $price).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($isTyping).accessibilityLabel("En euros"); Text("€").foregroundStyle(CW.secondary).accessibilityHidden(true) }
                    }
                    LabeledContent("Quantité") { Text("\(Units.number(quote.quantity(line, on: plan), 1)) \(line.unit.title)").monospacedDigit() }
                }.cyberRow()
            }
            .navigationTitle("Ligne").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("OK") { finish() }.disabled(Units.amount(price) == nil) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Terminé") { isTyping = false } }
            }
        }.presentationDetents([.medium, .large]).cyberSheet()
        .onAppear { if line.price > 0 { price = Units.number(line.price, line.price == line.price.rounded() ? 0 : 2) } }
    }
    private func finish() {
        guard let v = Units.amount(price) else { return }
        line.price = v; line.title = String(line.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        save(line); dismiss()
    }
}
