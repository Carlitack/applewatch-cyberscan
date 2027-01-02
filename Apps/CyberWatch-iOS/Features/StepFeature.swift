import Charts
import CoreMotion
import CyberDesign
import SensorKit
import Survey
import SwiftUI

@Observable
final class StepModel {
    struct Walk: Sendable, Equatable { var steps = 0, metres = 0.0, cadence = 0.0, up = 0, down = 0 }
    struct Day: Identifiable { let id: Date, steps: Int, metres: Double }
    private(set) var today = Walk()
    private(set) var week: [Day] = []
    /// Trajet en cours ou terminé, compté à part.
    private(set) var walk: Walk?
    private(set) var began: Date?
    private(set) var ended: Date?
    private(set) var problem: String?
    @ObservationIgnored private let whole = CMPedometer()
    @ObservationIgnored private let part = CMPedometer()
    var isWalking: Bool { began != nil && ended == nil }

    /// `@Sendable` : le système rappelle depuis son propre fil.
    private func handler(_ take: @escaping @MainActor @Sendable (Walk?, String?) -> Void) -> @Sendable (CMPedometerData?, (any Error)?) -> Void {
        { @Sendable d, e in
            let w = d.map { Walk(steps: $0.numberOfSteps.intValue, metres: $0.distance?.doubleValue ?? 0, cadence: ($0.currentCadence?.doubleValue ?? 0) * 60, up: $0.floorsAscended?.intValue ?? 0, down: $0.floorsDescended?.intValue ?? 0) }
            let text = e?.localizedDescription
            Task { @MainActor in take(w, text) }
        }
    }
    func start() async {
        guard CMPedometer.isStepCountingAvailable() else { problem = "Podomètre indisponible"; return }
        switch CMPedometer.authorizationStatus() {
        case .denied, .restricted: problem = "Mouvement refusé. Autorisez-le dans Réglages › CYBER WATCH."; return
        default: problem = nil
        }
        let c = Calendar.current, now = Date(), morning = c.startOfDay(for: now)
        whole.startUpdates(from: morning, withHandler: handler { [weak self] w, _ in if let w { self?.today = w } })
        // L'iPhone garde une semaine de pas.
        var days: [Day] = []
        for back in (1...6).reversed() {
            guard let a = c.date(byAdding: .day, value: -back, to: morning), let b = c.date(byAdding: .day, value: 1, to: a) else { continue }
            let w = await count(a, b)
            days.append(Day(id: a, steps: w.steps, metres: w.metres))
        }
        week = days
    }
    private func count(_ a: Date, _ b: Date) async -> Walk {
        await withCheckedContinuation { c in whole.queryPedometerData(from: a, to: b, withHandler: handler { w, _ in c.resume(returning: w ?? Walk()) }) }
    }
    func stop() { whole.stopUpdates(); part.stopUpdates() }
    func begin() {
        let now = Date()
        began = now; ended = nil; walk = Walk()
        part.startUpdates(from: now, withHandler: handler { [weak self] w, _ in if let w, self?.isWalking == true { self?.walk = w } })
    }
    func end() { ended = Date(); part.stopUpdates() }
}

struct StepView: View {
    @State private var model = StepModel()
    @AppStorage("steps.goal") private var goal = 8000
    private func length(_ m: Double) -> String { m < 1000 ? "\(Units.number(m, 0)) m" : "\(Units.number(m / 1000, 2)) km" }
    private var days: [StepModel.Day] { model.week + [.init(id: Calendar.current.startOfDay(for: Date()), steps: model.today.steps, metres: model.today.metres)] }
    var body: some View {
        InstrumentPage(title: "Podomètre") {
            if let p = model.problem { ContentUnavailableView(p, systemImage: "figure.walk") }
            else {
                ZStack {
                    Circle().stroke(CW.stroke, lineWidth: 16)
                    Circle().trim(from: 0, to: min(1, Double(model.today.steps) / Double(max(1, goal)))).stroke(CW.tint, style: StrokeStyle(lineWidth: 16, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.smooth, value: model.today.steps)
                    Reading(value: "\(model.today.steps)", detail: model.today.steps >= goal ? "Objectif atteint, bravo !" : "pas aujourd'hui, sur \(goal)").padding(30)
                }.frame(height: 240).padding(.vertical, 8)
                Stepper("Objectif : \(goal) pas", value: $goal, in: 1000...30_000, step: 500).card()
                VStack(spacing: 10) {
                    LabeledContent("Distance", value: length(model.today.metres))
                    LabeledContent("Cadence", value: "\(Units.number(model.today.cadence, 0)) pas/min")
                    LabeledContent("Étages montés", value: "\(model.today.up)")
                    LabeledContent("Étages descendus", value: "\(model.today.down)")
                }.card()
                VStack(alignment: .leading) {
                    Text("Sept derniers jours").font(.headline)
                    Chart(days) { d in
                        BarMark(x: .value("Jour", d.id, unit: .day), y: .value("Pas", d.steps)).foregroundStyle(d.steps >= goal ? CW.tint : CW.tint.opacity(0.45)).cornerRadius(4)
                        RuleMark(y: .value("Objectif", goal)).foregroundStyle(CW.orange).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true) } }
                    .frame(height: 160)
                }.card()
                trip
                KeepBar(isReady: model.today.steps > 0) {
                    InstrumentRecord(tool: "Podomètre", value: "\(model.today.steps) pas", details: [length(model.today.metres), "\(model.today.up) étages montés, \(model.today.down) descendus"], columns: ["Il y a (jours)", "Pas", "Distance (m)"],
                                     rows: days.enumerated().map { [Double(days.count - 1 - $0.offset), Double($0.element.steps), $0.element.metres] })
                }
            }
            Note("Compté par l'iPhone, même app fermée, s'il est sur vous. La distance est une estimation, à 10 % près environ.")
        }
        .task { await model.start() }.onDisappear { model.stop() }
    }
    /// Un trajet à part : distance à pied entre deux endroits, longueur du pas.
    private var trip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mesurer un trajet").font(.headline)
            if let w = model.walk, let began = model.began {
                TimelineView(.periodic(from: began, by: 1)) { t in
                    LabeledContent("Durée", value: Duration.seconds(max(0, (model.ended ?? t.date).timeIntervalSince(began))).formatted(.time(pattern: .minuteSecond)))
                }
                LabeledContent("Pas", value: "\(w.steps)"); LabeledContent("Distance", value: length(w.metres))
                if w.steps > 10, w.metres > 0 { LabeledContent("Longueur d'un pas", value: "\(Units.number(w.metres / Double(w.steps) * 100, 0)) cm") }
            }
            Button(model.isWalking ? "Terminer" : model.walk == nil ? "Commencer" : "Nouveau trajet", systemImage: model.isWalking ? "stop.fill" : "play.fill") { if model.isWalking { model.end() } else { model.begin() } }
                .buttonStyle(.bordered)
        }.card()
    }
}
