import BluetoothAnalyzer
import CyberDesign
import Survey
import SwiftUI

/// Télémètre laser Bluetooth : chaque mesure prise dessus arrive dans l'app.
@Observable
final class LaserModel {
    enum State: Equatable { case off, searching, connecting(String), ready(String), unavailable(String) }
    struct Reading: Equatable { let number: Int, metres: Double }
    private(set) var state = State.off
    private(set) var reading: Reading?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isOn: Bool { state != .off }
    func toggle() { if isOn { stop() } else { start() } }
    func start() {
        guard task == nil else { return }
        state = .searching
        task = Task { [weak self] in
            for await e in LaserMeter.events() {
                guard let self, !Task.isCancelled else { return }
                switch e {
                case .searching: state = .searching
                case .connecting(let n): state = .connecting(n)
                case .ready(let n): state = .ready(n)
                case .unavailable(let t): state = .unavailable(t)
                case .reading(let v): take(v)
                }
            }
        }
    }
    func stop() { task?.cancel(); task = nil; state = .off }
    func take(_ v: Double) { reading = Reading(number: (reading?.number ?? 0) + 1, metres: v) }
    /// Comme on l'écrirait à la main.
    static func text(_ v: Double) -> String { Units.number(v, 3) }
}

/// Bouton d'allumage, et où en est la liaison.
struct LaserRow: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let laser = app.laser
        VStack(alignment: .leading, spacing: 4) {
            Button(laser.isOn ? "Arrêter le télémètre laser" : "Télémètre laser Bluetooth", systemImage: laser.isOn ? "xmark.circle" : "antenna.radiowaves.left.and.right") { laser.toggle() }
            if let t = note { Text(t).font(.caption).foregroundStyle(CW.secondary) }
        }
    }
    private var note: String? {
        switch app.laser.state {
        case .off: nil
        case .searching: "Recherche d'un Leica DISTO. Allumez-le, et activez son Bluetooth."
        case .connecting(let n): "Connexion à \(n)…"
        case .ready(let n): "\(n) prêt. Mesurez : la longueur s'affichera ici."
        case .unavailable(let t): t
        }
    }
}
