import CyberCore
import Database
import SwiftData
import SwiftUI

/// Racine de composition : crée les services, les modèles de chaque écran et le pont vers la montre.
@Observable
final class AppModel {
    enum Page: Hashable { case projects, scanner, map, tools }

    let container: ModelContainer
    let services: AppServices
    let map: MapModel
    let survey: SurveyModel
    let bluetooth: BluetoothModel
    let watch: WatchCoordinator
    var page = Page.projects
    private(set) var isLocked = false
    /// Affiché sur l'écran de verrouillage, contrairement aux autres messages.
    private(set) var unlockError: String?

    init(container: ModelContainer, testing: Bool) throws {
        self.container = container
        services = AppServices(repository: Repository(container: container), http: SecureHTTPClient())
        map = MapModel(services, testing: testing)
        survey = SurveyModel(services, testing: testing)
        bluetooth = BluetoothModel(services)
        watch = WatchCoordinator(map: map, survey: survey)
        isLocked = try services.repository.settings().appLock
    }

    func start() {
        watch.start()
        map.onPlacesChange = { [weak self] in self?.watch.republish() }
        survey.onBuildingsChange = { [weak self] in self?.watch.republish() }
        services.attempt { try services.repository.purge() }
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        guard phase == .background else { return }
        if (try? services.repository.settings().appLock) == true { isLocked = true }
        bluetooth.stop()
    }

    func unlock() async {
        do {
            try await services.gate.authenticate(reason: "Déverrouiller CYBER WATCH")
            isLocked = false
            unlockError = nil
        } catch { unlockError = error.localizedDescription }
    }
}
