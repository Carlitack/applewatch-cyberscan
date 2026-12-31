import CyberDesign
import PhotosUI
import Survey
import SwiftUI
import UIKit

/// En-tête des documents : nom ou entreprise, coordonnées et logo. Rien ne quitte l'iPhone avant un partage.
struct Letterhead: Codable, Equatable {
    var name = "", contact = ""
    static let key = "letterhead"
    static var logoFile: URL { URL.applicationSupportDirectory.appending(path: "logo.png") }
    static var current: Letterhead { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Letterhead.self, from: $0) } ?? Letterhead() }
    static var logo: UIImage? { UIImage(contentsOfFile: logoFile.path) }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) } }
    /// Réduit à 800 points ; la transparence reste.
    static func keep(logo d: Data) throws {
        guard let i = UIImage(data: d), i.size.width > 0, i.size.height > 0 else { throw Unreadable() }
        let k = min(1, 800 / max(i.size.width, i.size.height)), size = CGSize(width: i.size.width * k, height: i.size.height * k), f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = false
        let png = UIGraphicsImageRenderer(size: size, format: f).pngData { _ in i.draw(in: CGRect(origin: .zero, size: size)) }
        try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try png.write(to: logoFile, options: .atomic)
    }
    struct Unreadable: LocalizedError { var errorDescription: String? { "Cette image est illisible." } }
}

struct LetterheadView: View {
    @Environment(AppModel.self) private var app
    @State private var head = Letterhead.current
    @State private var logo = Letterhead.logo
    @State private var chosen: PhotosPickerItem?
    var body: some View {
        Form {
            Section {
                TextField("Nom ou entreprise", text: $head.name)
                TextField("Adresse, téléphone, e-mail", text: $head.contact, axis: .vertical).lineLimit(2...5)
            } footer: { Text("En haut du dossier et de l'estimation. Ces informations restent sur cet iPhone jusqu'à ce que vous partagiez un document.") }
            Section("Logo") {
                if let logo { Image(uiImage: logo).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 90).accessibilityLabel("Votre logo") }
                PhotosPicker(selection: $chosen, matching: .images) { Label(logo == nil ? "Choisir un logo" : "Changer de logo", systemImage: "photo") }
                if logo != nil { Button("Enlever le logo", systemImage: "trash", role: .destructive) { try? FileManager.default.removeItem(at: Letterhead.logoFile); logo = nil } }
            }
        }
        .navigationTitle("Vos documents").navigationBarTitleDisplayMode(.inline)
        .onChange(of: head) { head.save() }
        .onChange(of: chosen) { _, item in
            guard let item else { return }
            Task {
                do { if let d = try await item.loadTransferable(type: Data.self) { try Letterhead.keep(logo: d); logo = Letterhead.logo } } catch { app.survey.report(error.localizedDescription) }
                chosen = nil
            }
        }
    }
}

/// Ce que contient un dossier, en plus des plans et des mesures.
struct Report {
    var cover: UIImage?
    var hasCover = false, hasItems = false, hasFronts = true, hasNotes = true, hasQuote = false
    var head = Letterhead(), logo: UIImage?
    static let plan = Report()
}

/// Choisir ce que contient le dossier, puis le créer.
struct ReportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let building: Building
    @AppStorage("reportCover") private var hasCover = true
    @AppStorage("reportItems") private var hasItems = true
    @AppStorage("reportFronts") private var hasFronts = true
    @AppStorage("reportNotes") private var hasNotes = true
    @AppStorage("reportQuote") private var hasQuote = true
    @State private var isWorking = false
    @State private var file: ExportFile?

    private var isPriced: Bool { building.quote.map { !$0.rows(building.plan).isEmpty } ?? false }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Plans cotés et mesures") { Image(systemName: "checkmark").foregroundStyle(CW.secondary) }
                    Toggle("Couverture avec la maquette", isOn: $hasCover)
                    if !building.plan.items.isEmpty { Toggle("Meubles et leurs dimensions", isOn: $hasItems) }
                    Toggle("Murs vus de face", isOn: $hasFronts)
                    if notes > 0 { Toggle("Notes et photos", isOn: $hasNotes) }
                    if isPriced { Toggle("Estimation des travaux", isOn: $hasQuote) }
                } header: { Text("Contenu") }
                Section { NavigationLink { LetterheadView() } label: { LabeledContent("Nom et logo", value: Letterhead.current.name.isEmpty ? "Aucun" : Letterhead.current.name) } }
                Section { Button { make() } label: { HStack { Spacer(); if isWorking { ProgressView() } else { Label("Créer le dossier", systemImage: "doc.richtext") }; Spacer() } }.disabled(isWorking) }
            }
            .navigationTitle("Dossier complet").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .sheet(item: $file) { ShareSheet(file: $0) }
        }
    }
    private var notes: Int { app.survey.archive.pins(on: .plan(building.id)).count }
    private func make() {
        isWorking = true
        Task {
            var r = Report(hasCover: hasCover, hasItems: hasItems, hasFronts: hasFronts, hasNotes: hasNotes, hasQuote: hasQuote && isPriced, head: .current, logo: Letterhead.logo)
            if hasCover { r.cover = await Dollhouse.picture(building.plan, size: CGSize(width: 1569, height: 960)) }
            let board = PinBoard(app.survey.archive, .plan(building.id))
            file = app.survey.export("\(building.name) - dossier.pdf", PlanDrawing.pdf(building, pins: board.pins, picture: board.picture, report: r))
            isWorking = false
        }
    }
}

extension PlanDrawing {
    /// Première page : qui, quoi, la maquette et les chiffres utiles. Le contexte PDF doit être ouvert.
    static func cover(_ b: Building, _ r: Report, date: String) {
        UIGraphicsBeginPDFPageWithInfo(CGRect(x: 0, y: 0, width: 595, height: 842), nil)
        let grey = UIColor(white: 0.45, alpha: 1), plan = b.plan
        func put(_ s: String, _ f: UIFont, _ p: CGPoint, _ c: UIColor = .black) { s.draw(at: p, withAttributes: [.font: f, .foregroundColor: c]) }
        letterhead(r, top: 36)
        let frame = CGRect(x: 36, y: 118, width: 523, height: 320)
        if let i = r.cover, let g = UIGraphicsGetCurrentContext() {
            g.saveGState()
            UIBezierPath(roundedRect: frame, cornerRadius: 12).addClip()
            i.draw(in: frame)
            g.restoreGState()
            UIColor(white: 0.85, alpha: 1).setStroke()
            let edge = UIBezierPath(roundedRect: frame, cornerRadius: 12)
            edge.lineWidth = 0.5; edge.stroke()
        }
        (b.name as NSString).draw(with: CGRect(x: 36, y: 460, width: 523, height: 40), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: UIFont.systemFont(ofSize: 28, weight: .bold), .foregroundColor: UIColor.black], context: nil)
        put("Relevé du \(date)", .systemFont(ofSize: 11), CGPoint(x: 36, y: 498), grey)
        let facts: [(String, String)] = [("Surface", Units.squareMetres(plan.area)), ("Pièces", "\(plan.rooms.count)"), ("Volume", Units.cubicMetres(plan.rooms.reduce(0) { $0 + plan.volume(of: $1) })), ("Hauteur", Units.metres(plan.rooms.map(\.height).max() ?? 0))]
        for (i, f) in facts.enumerated() {
            let x = 36 + CGFloat(i) * 131
            put(f.1, .monospacedDigitSystemFont(ofSize: 20, weight: .semibold), CGPoint(x: x, y: 530)); put(f.0, .systemFont(ofSize: 10), CGPoint(x: x, y: 555), grey)
        }
        let body = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        var y: CGFloat = 592
        for room in plan.rooms.prefix(10) {
            let l = UIBezierPath()
            l.move(to: CGPoint(x: 36, y: y - 4)); l.addLine(to: CGPoint(x: 559, y: y - 4)); l.lineWidth = 0.4
            UIColor(white: 0.82, alpha: 1).setStroke(); l.stroke()
            put(room.name, body, CGPoint(x: 36, y: y)); put(Units.squareMetres(room.area), body, CGPoint(x: 330, y: y)); put("h. " + Units.metres(room.height), body, CGPoint(x: 450, y: y), grey)
            y += 20
        }
        if plan.rooms.count > 10 { put("et \(plan.rooms.count - 10) autres pièces, détaillées plus loin", body, CGPoint(x: 36, y: y), grey) }
    }
    /// Logo à gauche, nom et coordonnées à droite.
    static func letterhead(_ r: Report, top: CGFloat) {
        if let i = r.logo, i.size.height > 0 {
            let k = min(150 / i.size.width, 56 / i.size.height)
            i.draw(in: CGRect(x: 36, y: top, width: i.size.width * k, height: i.size.height * k))
        }
        let right = NSMutableParagraphStyle()
        right.alignment = .right; right.lineBreakMode = .byTruncatingTail
        let name = r.head.name.trimmingCharacters(in: .whitespacesAndNewlines), contact = r.head.contact.trimmingCharacters(in: .whitespacesAndNewlines)
        (name as NSString).draw(with: CGRect(x: 259, y: top, width: 300, height: 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: UIFont.systemFont(ofSize: 13, weight: .semibold), .paragraphStyle: right], context: nil)
        (contact as NSString).draw(with: CGRect(x: 259, y: top + 18, width: 300, height: 50), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray, .paragraphStyle: right], context: nil)
    }
    /// Estimation seule, sur une page ou plus. Elle dit elle-même ce qu'elle n'est pas.
    static func quote(_ b: Building, _ q: Quote, _ r: Report) -> Data {
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        quotePages(b, q, r)
        UIGraphicsEndPDFContext()
        return data as Data
    }
    static func quotePages(_ b: Building, _ q: Quote, _ r: Report) {
        let body = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), strong = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold), grey = UIColor(white: 0.45, alpha: 1)
        let rows = q.rows(b.plan), t = q.totals(b.plan), date = Date().formatted(.dateTime.locale(Locale(identifier: "fr_FR")).day().month(.wide).year())
        var y = CGFloat.infinity
        func put(_ s: String, _ f: UIFont, _ x: CGFloat, _ c: UIColor = .black) { s.draw(at: CGPoint(x: x, y: y), withAttributes: [.font: f, .foregroundColor: c]) }
        func far(_ s: String, _ f: UIFont, _ x: CGFloat) { let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: UIColor.black]; s.draw(at: CGPoint(x: x - s.size(withAttributes: a).width, y: y), withAttributes: a) }
        func page() {
            UIGraphicsBeginPDFPageWithInfo(CGRect(x: 0, y: 0, width: 595, height: 842), nil)
            letterhead(r, top: 36)
            "Estimation de travaux".draw(at: CGPoint(x: 36, y: 112), withAttributes: [.font: UIFont.systemFont(ofSize: 20, weight: .bold)])
            "\(b.name) · \(date)".draw(at: CGPoint(x: 36, y: 138), withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: grey])
            "Calculée d'après les surfaces relevées et les prix saisis. Ce n'est ni un devis signé, ni une facture.".draw(at: CGPoint(x: 36, y: 812), withAttributes: [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: grey])
            y = 172
            put("Travaux", strong, 36); far("Quantité", strong, 370); far("Prix", strong, 460); far("Total", strong, 559)
            y += 20
        }
        for w in rows {
            if y > 730 { page() }
            let l = UIBezierPath()
            l.move(to: CGPoint(x: 36, y: y - 4)); l.addLine(to: CGPoint(x: 559, y: y - 4)); l.lineWidth = 0.4
            UIColor(white: 0.82, alpha: 1).setStroke(); l.stroke()
            ((w.title + (w.place.map { ", \($0)" } ?? "")) as NSString).draw(with: CGRect(x: 36, y: y, width: 250, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: body], context: nil)
            far(w.amount, body, 370); far(Units.euros(w.price), body, 460); far(Units.euros(w.total), body, 559)
            y += 20
        }
        if y > 730 { page() }
        y += 8
        if q.tax > 0 {
            put("Total hors taxes", body, 330); far(Units.euros(t.net), body, 559); y += 18
            put("TVA \(Units.number(q.tax, q.tax == q.tax.rounded() ? 0 : 1)) %", body, 330); far(Units.euros(t.tax), body, 559); y += 18
            put("Total toutes taxes", strong, 330); far(Units.euros(t.all), strong, 559)
        } else { put("Total", strong, 330); far(Units.euros(t.all), strong, 559) }
    }
}
