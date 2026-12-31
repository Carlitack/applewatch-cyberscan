import Foundation
import Survey
import WatchBridge

/// Répond à la montre et lui envoie les points de la carte, les plans et l'état du scan.
@Observable
final class WatchCoordinator {
    let link = WatchLink()
    private let map: MapModel, survey: SurveyModel

    init(map: MapModel, survey: SurveyModel) { self.map = map; self.survey = survey }

    func start() {
        link.onMessage = { [weak self] in self?.handle($0) }
        link.onFile = { [weak self] in self?.map.receive($0) }
        link.onStateChange = { [weak self] in self?.republish() }
        survey.onStatus = { [weak self] s in
            guard let link = self?.link else { return }
            // `send` vérifie lui-même la liaison. État instantané : inutile de le livrer plus tard, la montre le redemande.
            Task { _ = try? await link.send(WatchMessage(.survey(s))) }
        }
        link.activate()
    }

    func handle(_ message: WatchMessage) -> WatchMessage? {
        guard case .action(let action) = message.payload else { return nil }
        switch action {
        case .refresh: return WatchMessage(.snapshot(snapshot().trimmed()))
        // Simple lecture, redemandée toutes les deux secondes.
        case .survey(.status): return WatchMessage(.survey(survey.status))
        case .survey(let command):
            // Un geste n'a de sens que sur le moment.
            guard message.date.timeIntervalSinceNow > -SurveyStatus.timeToLive else { return WatchMessage(.failure("Geste arrivé trop tard. Recommencez.")) }
            guard let door = Door(command) else { return WatchMessage(.survey(survey.answer(command))) }
            return WatchMessage(survey.open(door) ? .survey(survey.status) : .failure("L'iPhone n'est pas prêt : ouvrez CYBER WATCH et fermez la fenêtre en cours."))
        case .note(let n):
            return WatchMessage(survey.note(n) ? .survey(survey.status) : .failure("Note non gardée : visez une surface pendant le scan, puis recommencez."))
        }
    }

    func republish() { link.publish(snapshot()) }

    private func snapshot() -> PhoneSnapshot {
        var s = PhoneSnapshot()
        s.date = Date()
        s.places = map.watchPlaces
        s.destination = map.watchDestination
        s.plans = survey.buildings.map { .init(id: $0.id, name: $0.name, detail: $0.plan.summary) }
        return s
    }
}
