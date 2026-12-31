import CyberCore
import Database
import SwiftData
import SwiftUI
import UIKit

/// Racine de composition : crée les services, les modèles de chaque écran et le pont vers la montre.
@Observable
final class AppModel {
    enum Page: Hashable { case projects, scanner, map, tools }

    let container: ModelContainer
    let services: AppServices
    let map: MapModel
    let survey: SurveyModel
    let bluetooth: BluetoothModel
    let laser = LaserModel()
    let outbox: Outbox
    let watch: WatchCoordinator
    var page = Page.projects
    /// Écrans ouverts dans l'onglet Scanner.
    var scannerPath: [Door] = []
    private(set) var isLocked = false { didSet { showToWatch() } }
    @ObservationIgnored private var isActive = false { didSet { showToWatch() } }
    /// Affiché sur l'écran de verrouillage, contrairement aux autres messages.
    private(set) var unlockError: String?

    init(container: ModelContainer, testing: Bool) throws {
        self.container = container
        services = AppServices(repository: Repository(container: container), http: SecureHTTPClient())
        map = MapModel(services, testing: testing)
        survey = SurveyModel(services, testing: testing)
        bluetooth = BluetoothModel(services)
        outbox = Outbox(survey, http: SecureHTTPClient.patient(), testing: testing)
        watch = WatchCoordinator(map: map, survey: survey)
        isLocked = try services.repository.settings().appLock
    }

    func start() {
        watch.start()
        map.onPlacesChange = { [weak self] in self?.watch.republish() }
        survey.onBuildingsChange = { [weak self] in self?.watch.republish() }
        survey.onScan = { [weak self] in self?.outbox.add($0, $1, picture: $2) }
        outbox.flush()
        survey.onOpen = { [weak self] in self?.open($0) ?? false }
        services.attempt { try services.repository.purge() }
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        isActive = phase == .active
        if isActive { outbox.flush() }
        guard phase == .background else { return }
        if (try? services.repository.settings().appLock) == true { isLocked = true }
        bluetooth.stop()
        laser.stop()
    }
    private func showToWatch() { survey.isVisible = isActive && !isLocked }

    /// Écran demandé par la montre, Siri ou le bouton Action. Sous une feuille ouverte, il se lancerait sans être vu.
    func open(_ d: Door) -> Bool {
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        guard !isLocked, root?.presentedViewController == nil else { return false }
        page = .scanner
        scannerPath = [d]
        return true
    }

    func unlock() async {
        do {
            try await services.gate.authenticate(reason: "Déverrouiller CYBER WATCH")
            isLocked = false
            unlockError = nil
        } catch { unlockError = error.localizedDescription }
    }
}
