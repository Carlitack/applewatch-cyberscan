import CoreMotion
import CyberDesign
import SensorKit
import Survey
import SwiftUI

@Observable
final class PressureModel {
    struct Stop: Identifiable { let id = UUID(); let number: Int; let height: Double }
    private(set) var pressure: Double?
    private(set) var altitude = 0.0
    private(set) var zero = 0.0
    private(set) var stops: [Stop] = []
    private(set) var problem: String?
    private(set) var samples: [Barometer.Sample] = UserDefaults.standard.data(forKey: "baro.samples").flatMap { try? JSONDecoder().decode([Barometer.Sample].self, from: $0) } ?? []
    @ObservationIgnored private var altimeter: CMAltimeter?
    var height: Double { altitude - zero }
    var trend: Barometer.Trend? { Barometer.trend(samples, at: Date()) }

    /// `@Sendable` : le système peut rappeler depuis n'importe quel fil.
    private func handler() -> @Sendable (CMAltitudeData?, (any Error)?) -> Void {
        { @Sendable [weak self] d, e in
            let hPa = d.map { $0.pressure.doubleValue * 10 }, up = d?.relativeAltitude.doubleValue ?? 0, text = e?.localizedDescription
            Task { @MainActor in self?.receive(hPa, up, text) }
        }
    }
    func start() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { problem = "Baromètre indisponible"; return }
        switch CMAltimeter.authorizationStatus() {
        case .denied, .restricted: problem = "Mouvement refusé. Autorisez-le dans Réglages › CYBER WATCH."; return
        default: problem = nil
        }
        // Le capteur repart de zéro : les repères d'avant ne valent plus rien.
        zero = 0; altitude = 0; stops = []
        let a = CMAltimeter()
        altimeter = a; a.startRelativeAltitudeUpdates(to: .main, withHandler: handler())
    }
    private func receive(_ hPa: Double?, _ up: Double, _ text: String?) {
        if let text { problem = text }
        guard let hPa, altimeter != nil else { return }
        problem = nil; pressure = hPa; altitude = up
        let s = Barometer.record(.init(date: Date(), hPa: hPa), in: samples)
        guard s != samples else { return }
        samples = s; UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: "baro.samples")
    }
    func stop() { altimeter?.stopRelativeAltitudeUpdates(); altimeter = nil }
    func begin() { zero = altitude; stops = [] }
    func note() { stops.append(Stop(number: stops.count + 1, height: height)) }
}

struct PressureView: View {
    @State private var model = PressureModel()
    private func signed(_ v: Double) -> String { (v >= 0 ? "+" : "−") + Units.number(abs(v), 1) + " m" }
    var body: some View {
        InstrumentPage(title: "Baromètre") {
            if let p = model.problem { ContentUnavailableView(p, systemImage: "barometer") }
            else {
                Reading(value: model.pressure == nil ? "…" : signed(model.height), detail: "depuis le point de départ")
                HStack {
                    Button("Partir d'ici", systemImage: "flag") { model.begin() }.frame(maxWidth: .infinity)
                    Button("Noter ce point", systemImage: "plus") { model.note() }.frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).controlSize(.large).disabled(model.pressure == nil)
                if !model.stops.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(model.stops) { s in
                            let before = s.number > 1 ? model.stops[s.number - 2].height : 0
                            LabeledContent("Point \(s.number)") { VStack(alignment: .trailing) { Text(signed(s.height)).foregroundStyle(CW.ink); Text("\(signed(s.height - before)) depuis le précédent").font(.caption) } }
                        }
                    }.card()
                }
                VStack(alignment: .leading, spacing: 10) {
                    LabeledContent("Pression", value: model.pressure.map { Units.number($0, 1) + " hPa" } ?? "…")
                    LabeledContent("Météo", value: model.trend?.rawValue ?? "Il faut 30 minutes de relevés")
                    if model.samples.count > 1 { Trace(values: model.samples.map(\.hPa), low: model.samples.map(\.hPa).min() ?? 0, label: "Pression des trois dernières heures") }
                }.card()
                KeepBar(isReady: model.pressure != nil) {
                    InstrumentRecord(tool: "Baromètre", value: signed(model.stops.last?.height ?? model.height), details: ["Pression \(Units.number(model.pressure ?? 0, 1)) hPa"], columns: model.stops.isEmpty ? [] : ["Point", "Hauteur (m)"], rows: model.stops.map { [Double($0.number), $0.height] })
                }
            }
            Note("Touchez « Partir d'ici », changez d'étage, puis « Noter ce point ». Précis à quelques dizaines de centimètres si vous allez vite : la météo fait aussi bouger la pression. Gardez cet écran ouvert.")
        }
        .onAppear { model.start() }.onDisappear { model.stop() }
    }
}
