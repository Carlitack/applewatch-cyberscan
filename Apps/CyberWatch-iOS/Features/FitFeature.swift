import CyberDesign
import Survey
import SwiftUI
import UIKit

/// « Ce meuble passe-t-il ? » : place dans la pièce, chemin par les portes et les virages.
struct FitView: View {
    let plan: FloorPlan, storey: Int
    @State private var load = Load(width: 2, depth: 0.9, height: 0.85)
    @State private var origin: FloorPlan.Origin?
    @State private var room: UUID?
    @State private var result: Fit?
    @State private var isChecking = false
    @FocusState private var field: String?

    /// Dimensions courantes, à corriger avec les vraies.
    private struct Usual: Identifiable {
        let id: String, load: Load
        init(_ id: String, _ width: Double, _ depth: Double, _ height: Double, upright: Bool = false) { self.id = id; load = Load(width: width, depth: depth, height: height, staysUpright: upright) }
    }
    private static let usual = [
        Usual("Canapé", 2, 0.9, 0.85), Usual("Grand canapé", 2.4, 1, 0.9), Usual("Matelas 160", 1.6, 2, 0.25), Usual("Armoire", 1.5, 0.6, 2.2),
        Usual("Réfrigérateur", 0.6, 0.65, 1.85, upright: true), Usual("Lave-linge", 0.6, 0.6, 0.85, upright: true), Usual("Table", 1.8, 0.9, 0.75), Usual("Piano droit", 1.5, 0.6, 1.2, upright: true),
    ]
    private var rooms: [FloorPlan.Room] { plan.rooms.filter { $0.storey == storey } }
    private var entrances: [FloorPlan.Opening] { plan.entrances(storey: storey) }
    private func name(_ id: UUID) -> String { rooms.first { $0.id == id }?.name ?? "" }

    var body: some View {
        List {
            Section {
                Menu { ForEach(Self.usual) { u in Button(u.id) { load = u.load } } } label: { Label("Choisir un meuble courant", systemImage: "sofa") }
                LengthRow(title: "Largeur", value: load.width, field: $field) { load.width = $0 }
                LengthRow(title: "Profondeur", value: load.depth, field: $field) { load.depth = $0 }
                LengthRow(title: "Hauteur", value: load.height, field: $field) { load.height = $0 }
                Toggle("Doit rester debout", isOn: $load.staysUpright).tint(CW.green)
            } header: { Text("Le meuble") } footer: { Text("Mesurez-le emballé s'il arrive dans son carton.") }.cyberRow()
            Section {
                Picker("Depuis", selection: $origin) {
                    ForEach(entrances) { Text("Dehors, porte de \(Units.metres($0.width)) (\(name($0.room)))").tag(FloorPlan.Origin?.some(.door($0.id))) }
                    ForEach(rooms) { Text($0.name).tag(FloorPlan.Origin?.some(.room($0.id))) }
                }
                Picker("Jusqu'à", selection: $room) { ForEach(rooms) { Text($0.name).tag(UUID?.some($0.id)) } }
                Button { check() } label: { if isChecking { ProgressView().frame(maxWidth: .infinity) } else { Text("Vérifier").frame(maxWidth: .infinity) } }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(isChecking || !load.isValid || origin == nil || room == nil)
            } header: { Text("Le trajet") }.cyberRow()
            if let r = result { answer(r) }
        }
        .navigationTitle("Ce meuble passe-t-il ?").navigationBarTitleDisplayMode(.inline).cyberScreen()
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("OK") { field = nil } } }
        .onAppear {
            guard origin == nil else { return }
            let largest = rooms.max { $0.area < $1.area }?.id
            room = largest
            if let door = entrances.first { origin = .door(door.id) } else if let other = rooms.first(where: { $0.id != largest }) { origin = .room(other.id) } else if let largest { origin = .room(largest) }
        }
        .onChange(of: load) { result = nil }.onChange(of: origin) { result = nil }.onChange(of: room) { result = nil }
    }
    private func answer(_ r: Fit) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label(r.title, systemImage: symbol(r.verdict)).font(.title3.bold()).foregroundStyle(colour(r.verdict))
                Text(r.advice(in: plan)).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
            FitCanvas(plan: plan, storey: storey, fit: r, load: load).frame(height: 340).listRowSeparator(.hidden)
        } header: { Text("Réponse") } footer: {
            Text("En vert, une place possible contre un mur. En orange, le trajet. Le meuble est porté à plat : en l'inclinant, un canapé passe parfois là où l'app dit non. L'app retire 4 cm pour une porte ouverte, ignore les chaises et suppose qu'il y a la place de tourner devant l'entrée. Elle ne vérifie pas l'escalier.")
        }.cyberRow()
    }
    private func colour(_ v: Fit.Verdict) -> Color { switch v { case .passes: CW.green; case .tight: CW.orange; case .blocked: CW.red } }
    private func symbol(_ v: Fit.Verdict) -> String { switch v { case .passes: "checkmark.circle.fill"; case .tight: "ruler"; case .blocked: "xmark.circle.fill" } }
    private func check() {
        field = nil
        guard let origin, let room else { return }
        isChecking = true
        let p = plan, l = load
        Task {
            let r = await Task.detached(priority: .userInitiated) { p.fit(l, from: origin, to: room) }.value
            isChecking = false
            // Une question changée entre-temps n'a pas encore de réponse.
            if l == load, self.origin == origin, self.room == room { result = r }
        }
    }
}

/// Le plan, le trajet et la place du meuble.
private struct FitCanvas: View {
    let plan: FloorPlan, storey: Int, fit: Fit, load: Load
    var body: some View {
        Canvas { g, size in
            g.withCGContext { c in
                UIGraphicsPushContext(c)
                defer { UIGraphicsPopContext() }
                let b = plan.bounds(storey: storey), middle = (b.min + b.max) / 2, area = CGRect(origin: .zero, size: size).insetBy(dx: 14, dy: 14), k = PlanDrawing.fit(plan, storey, in: area.size)
                PlanDrawing.draw(plan, storey: storey, in: area, perMetre: k, style: .screen)
                func shape(_ s: Fit.Step, _ size: V2) -> UIBezierPath {
                    let p = UIBezierPath()
                    for (i, q) in Fit.corners(s, size).enumerated() {
                        let at = CGPoint(x: area.midX + (q.x - middle.x) * k, y: area.midY + (q.y - middle.y) * k)
                        i == 0 ? p.move(to: at) : p.addLine(to: at)
                    }
                    p.close()
                    return p
                }
                // Une étape tous les 40 cm environ : le trajet reste lisible.
                for (i, s) in fit.path.enumerated() where i % 4 == 0 || i == fit.path.count - 1 {
                    UIColor(CW.orange).withAlphaComponent(0.55).setStroke()
                    let p = shape(s, fit.footprint)
                    p.lineWidth = 1; p.stroke()
                }
                if let s = fit.spot {
                    let p = shape(s, V2(load.width, load.depth))
                    UIColor(CW.green).withAlphaComponent(0.35).setFill(); p.fill()
                    UIColor(CW.green).setStroke(); p.lineWidth = 2; p.stroke()
                }
            }
        }
        .accessibilityElement().accessibilityLabel("Trajet et place du meuble sur le plan")
    }
}
