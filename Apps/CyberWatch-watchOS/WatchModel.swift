import BluetoothAnalyzer
import CyberCore
import Foundation
import LabCore
import LabLink
import WatchBridge
import WatchKit
import WidgetKit

@Observable
final class WatchModel {
    static let shared = WatchModel()
    let link: WatchLink
    /// Le labo : ce que l'iPhone sait de son serveur, et les ordres que le poignet peut donner.
    let lab: FieldModel
    /// Un écran du labo est ouvert : son état est redemandé tant que l'app est à l'écran.
    @ObservationIgnored private var isInLab = false
    /// L'écran Plan 3D est ouvert : son état est redemandé jusqu'à ce qu'on le quitte.
    @ObservationIgnored private var follower: Task<Void, Never>?
    private(set) var snapshot = ComplicationStore.load() ?? DashboardSnapshot()
    private(set) var pending = PendingCommands()
    var message: String?
    /// Plan 3D ouvert sur l'iPhone : son dernier état, tant qu'il est joignable.
    private(set) var survey: SurveyStatus?
    private(set) var isAsking = false
    @ObservationIgnored private var isDemonstrating = false
    @ObservationIgnored private var ticker: Task<Void, Never>?

    var hasData: Bool { snapshot.date != .distantPast }
    var latest: PendingCommands.Entry? { pending.entries.first }
    func entry(_ id: UUID?) -> PendingCommands.Entry? { pending.entries.first { $0.id == id } }

    private init() {
        let link = WatchLink()
        self.link = link
        lab = FieldModel(carrier: WatchCarrier(link: link), last: ComplicationStore.loadLab()) {
            ComplicationStore.save(lab: $0)
            WidgetCenter.shared.reloadTimelines(ofKind: "lab")
        }
        lab.onNews = { news in WKInterfaceDevice.current().play(news.contains(where: \.isUrgent) ? .notification : .directionUp) }
    }

    func enterLab() { isInLab = true; lab.follow() }
    func leaveLab() { isInLab = false; lab.rest() }
    /// Au retour à l'écran : le labo n'est suivi en continu que si on le regarde.
    func resumeLab() {
        if isInLab { lab.follow() } else if lab.snapshot != nil { Task { await lab.refresh() } }
    }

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
        guard !isDemonstrating, !isAsking, link.isReachable, let r = try? await link.send(.command(.survey(.status))), !isAsking else { return }
        receive(r)
    }
    /// Au retour à l'écran, l'état du Plan 3D a pu changer sur l'iPhone.
    func resumeSurvey() { if follower != nil { ask(.status) } }

    func start() {
        guard ticker == nil else { return }
        link.onMessage = { [weak self] in self?.receive($0); return nil }
        link.onStateChange = { [weak self] in self?.connectionChanged(); OutingModel.shared.deliver() }
        link.activate()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.pending.expire()
            }
        }
    }

    private func connectionChanged() {
        if !link.isReachable, !isDemonstrating { survey = nil }
        guard link.isReachable else { return }
        // Même identifiant : l'iPhone reconnaît un renvoi et ne l'exécute pas deux fois.
        for m in pending.resendable() { Task { await transmit(m) } }
        refresh()
        resumeLab()
        // La liaison arrive souvent après l'écran, par exemple au poignet levé.
        resumeSurvey()
    }

    func refresh() {
        guard link.isReachable else { return }
        Task {
            do { if let r = try await link.send(.command(.refresh)) { receive(r) } }
            catch { message = error.localizedDescription }
        }
    }

    /// Reste « en attente » jusqu'à confirmation de l'iPhone. Renvoie l'identifiant de suivi.
    @discardableResult
    func perform(_ action: WatchAction) -> UUID {
        let m = WatchMessage.command(action)
        pending.add(m)
        WKInterfaceDevice.current().play(.click)
        Task { await transmit(m) }
        return m.id
    }

    /// Geste pour le Plan 3D. Envoyé une seule fois : en retard, il n'aurait plus de sens.
    func ask(_ c: SurveyCommand) {
        guard !isDemonstrating, !isAsking else { return }
        guard link.isReachable else { survey = nil; return }
        if c != .status { WKInterfaceDevice.current().play(.click) }
        isAsking = true
        Task {
            defer { isAsking = false }
            do { if let r = try await link.send(.command(.survey(c))) { receive(r) } }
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

    private func transmit(_ m: WatchMessage) async {
        // Échec d'envoi : la commande est conservée et renvoyée à la reconnexion pendant deux minutes.
        if let r = try? await link.send(m) { receive(r) }
    }

    private func receive(_ m: WatchMessage) {
        switch m.payload {
        case .operation(let o):
            let before = entry(o.id)?.operation.status
            pending.apply(o)
            if let now = entry(o.id)?.operation.status, now != before, now.isFinal {
                WKInterfaceDevice.current().play(now == .completed ? .success : .failure)
                refresh()
            }
        case .snapshot(let s):
            // L'applicationContext peut arriver après une réponse plus récente.
            guard s.date >= snapshot.date else { return }
            snapshot = s
            ComplicationStore.save(s)
            WidgetCenter.shared.reloadAllTimelines()
        case .alert(let a):
            guard snapshot.receive(a) else { return }
            ComplicationStore.save(snapshot)
            if a.severity >= .high { WKInterfaceDevice.current().play(.notification) }
        case .survey(let s): show(s)
        case .lab: if let news = try? m.lab() { lab.receive(news) }
        case .failure(let reason): message = reason
        case .action: break
        }
    }

    func acknowledge(_ a: WatchAlert) { perform(.acknowledgeAlert(id: a.id)) }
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
