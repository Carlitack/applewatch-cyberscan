import BluetoothAnalyzer
import Foundation
import WatchBridge
import WatchKit
import WidgetKit

@Observable
final class WatchModel {
    static let shared = WatchModel()
    let link = WatchLink()
    /// L'écran Plan 3D est ouvert : son état est redemandé jusqu'à ce qu'on le quitte.
    @ObservationIgnored private var follower: Task<Void, Never>?
    private(set) var snapshot = ComplicationStore.load() ?? PhoneSnapshot()
    var message: String?
    /// Plan 3D ouvert sur l'iPhone : son dernier état, tant qu'il est joignable.
    private(set) var survey: SurveyStatus?
    private(set) var isAsking = false
    @ObservationIgnored private var isDemonstrating = false

    var hasData: Bool { snapshot.date != .distantPast }

    private init() {}

    /// L'iPhone annonce ses changements une seule fois ; une annonce perdue laisserait l'écran sur un vieil état.
    func enterSurvey() {
        ask(.status)
        follower?.cancel()
        follower = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                await checkSurvey()
            }
        }
    }
    func leaveSurvey() { follower?.cancel(); follower = nil }
    /// Sans `isAsking`, pour ne jamais bloquer un bouton. La réponse à un geste, plus récente, prévaut.
    private func checkSurvey() async {
        guard !isDemonstrating, !isAsking, link.isReachable, let r = try? await link.send(WatchMessage(.action(.survey(.status)))), !isAsking else { return }
        receive(r)
    }
    /// Au retour à l'écran, l'état du Plan 3D a pu changer sur l'iPhone.
    func resumeSurvey() { if follower != nil { ask(.status) } }

    func start() {
        guard link.onMessage == nil else { return }
        link.onMessage = { [weak self] in self?.receive($0); return nil }
        link.onStateChange = { [weak self] in self?.connectionChanged(); OutingModel.shared.deliver() }
        link.activate()
    }

    private func connectionChanged() {
        if !link.isReachable, !isDemonstrating { survey = nil }
        guard link.isReachable else { return }
        refresh()
        // La liaison arrive souvent après l'écran, par exemple au poignet levé.
        resumeSurvey()
    }

    func refresh() {
        guard link.isReachable else { return }
        Task {
            do { if let r = try await link.send(WatchMessage(.action(.refresh))) { receive(r) } }
            catch { message = error.localizedDescription }
        }
    }

    /// Geste pour le Plan 3D. Envoyé une seule fois : en retard, il n'aurait plus de sens.
    func ask(_ c: SurveyCommand) {
        guard !isDemonstrating, !isAsking else { return }
        guard link.isReachable else { survey = nil; return }
        if c != .status { WKInterfaceDevice.current().play(.click) }
        isAsking = true
        Task {
            defer { isAsking = false }
            do { if let r = try await link.send(WatchMessage(.action(.survey(c)))) { receive(r) } }
            catch {
                survey = nil
                // La liaison a pu revenir pendant cette attente : l'écran ne doit pas rester sur « injoignable ».
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if survey == nil { resumeSurvey() }
                }
            }
        }
    }
    private func show(_ s: SurveyStatus) {
        let feel = s.feel(after: survey)
        survey = s
        switch feel {
        case .warning: WKInterfaceDevice.current().play(.notification)
        case .done: WKInterfaceDevice.current().play(.success)
        case nil: break
        }
    }
    #if DEBUG
    /// États inventés, pour les captures d'écran.
    func demonstrateSurvey(_ kind: String) {
        isDemonstrating = true
        show(kind == "mesure" ? SurveyStatus(stage: .measuring, title: "2,43 m", detail: "± 3 cm", commands: [.reset, .undo])
            : SurveyStatus(stage: .scanning, title: "Pièce 2", detail: "4 murs, 1 porte, 2 fenêtres", advice: "Ralentissez", isUrgent: true, commands: [.finishRoom]))
    }
    #endif

    private func receive(_ m: WatchMessage) {
        switch m.payload {
        case .snapshot(let s):
            // L'applicationContext peut arriver après une réponse plus récente.
            guard s.date >= snapshot.date else { return }
            snapshot = s
            ComplicationStore.save(s)
            WidgetCenter.shared.reloadAllTimelines()
        case .survey(let s): show(s)
        case .failure(let reason): message = reason
        case .action: break
        }
    }
}

/// Radar exécuté par la montre elle-même, sans l'iPhone, tant que l'app est à l'écran.
@Observable
final class RadarModel {
    private(set) var devices: [TrackedPeripheral] = []
    private(set) var isScanning = false
    private(set) var isListening = false
    /// Début de l'écoute réelle, une fois la radio prête et la permission accordée.
    private(set) var listeningSince: Date?
    /// Secondes d'écoute effective depuis `start`.
    func heard(since start: Date, at now: Date = Date()) -> TimeInterval { listeningSince.map { max(0, now.timeIntervalSince(max($0, start))) } ?? 0 }
    func device(_ id: UUID) -> TrackedPeripheral? { devices.first { $0.id == id } }
    private(set) var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard !isScanning else { return }
        isScanning = true
        problem = nil
        task = Task {
            var tracker = BLETracker(historyLimit: 20), last = ContinuousClock.now
            loop: for await e in BLEScanner().events() {
                switch e {
                case .ready: isListening = true; listeningSince = listeningSince ?? Date()
                case .unavailable(let r): problem = r; break loop
                case .advertisement(let ad):
                    let isNew = tracker.ingest(ad)
                    if isNew && devices.count < 5 || ContinuousClock.now - last > .seconds(1) { devices = tracker.filtered(); last = .now }
                }
            }
            devices = tracker.filtered()
            isListening = false
            listeningSince = nil
            isScanning = false
        }
    }
    func stop() { task?.cancel() }
    /// Reprend l'écoute, même si un arrêt vient d'être demandé et n'est pas encore terminé.
    func resume() {
        guard let previous = task, previous.isCancelled, isScanning else { return start() }
        Task { await previous.value; start() }
    }
}
