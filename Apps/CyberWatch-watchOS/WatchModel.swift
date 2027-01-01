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
    /// Un endroit est retenu sur l'iPhone : la note se dicte.
    var isNoting = false
    /// Dernière fois que chaque consigne a été sentie.
    @ObservationIgnored private var felt: [SurveyCue: Date] = [:]
    /// Phrase dite à Siri, en attente de l'état de l'iPhone.
    @ObservationIgnored private var spoken: (voice: SurveyVoice, date: Date)?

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
            defer { isAsking = false; obey() }
            do {
                if let r = try await link.send(WatchMessage(.action(.survey(c)))) { receive(r) }
                if c == .mark {
                    if survey?.isMarked == true { isNoting = true } else if message == nil { message = "Rien de lisible au centre de l'iPhone. Visez une surface mate, puis recommencez." }
                }
            } catch {
                survey = nil
                // La liaison a pu revenir pendant cette attente : l'écran ne doit pas rester sur « injoignable ».
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if survey == nil { resumeSurvey() }
                }
            }
        }
    }
    /// Pose la note à l'endroit retenu. Une note perdue se dit : elle ne se redicte que si on le sait.
    func note(_ t: String) {
        isNoting = false
        guard let n = SurveyNote(t) else { return }
        guard !isDemonstrating else { return }
        Task {
            do { if let r = try await link.send(WatchMessage(.action(.note(n)))) { receive(r) } }
            catch { message = "Note non gardée : iPhone injoignable. « \(n.text) »" }
        }
    }
    /// « Dis Siri, commence le scan » : l'app s'ouvre, puis demande à l'iPhone ce qu'il peut faire.
    func say(_ v: SurveyVoice) {
        spoken = (v, Date())
        if link.isReachable { ask(.status) }
    }
    private func obey() {
        guard let (voice, date) = spoken, let s = survey, !isAsking else { return }
        spoken = nil
        // La liaison a mis trop longtemps : l'ordre ne correspond plus à ce que la personne attend.
        guard date.timeIntervalSinceNow > -SurveyStatus.timeToLive else { return }
        if let c = s.command(for: voice) { ask(c) } else { message = s.stage == .closed ? "Aucun scan n'est ouvert sur l'iPhone." : "Pas possible maintenant : \(s.title)." }
    }
    private func show(_ s: SurveyStatus) {
        let feel = s.feel(after: survey)
        survey = s
        guard let feel, Wrist.isOn else { return }
        switch feel {
        case .warning: Wrist.play([.strong])
        case .done: Wrist.play([.success])
        case .cue(let c):
            guard felt[c].map({ $0.timeIntervalSinceNow < -c.rest }) ?? true else { return }
            felt[c] = Date()
            Wrist.play(c.beats)
        }
    }
    #if DEBUG
    /// États inventés, pour les captures d'écran.
    func demonstrateSurvey(_ kind: String) {
        isDemonstrating = true
        switch kind {
        case "mesure": show(SurveyStatus(stage: .measuring, title: "2,43 m", detail: "± 3 cm", commands: [.reset, .undo]))
        case "manque": show(SurveyStatus(stage: .scanning, title: "Scan 3D", detail: "31,4 m² relevés", advice: "Il manque un mur à droite, à 2 m", commands: [.pause, .mark, .finish], cue: .gap, heading: 75, notes: 2))
        case "note": show(SurveyStatus(stage: .scanning, title: "Scan 3D", detail: "31,4 m² relevés", commands: [.pause, .mark, .finish], isMarked: true)); isNoting = true
        case "portes": show(.doors)
        case "direct":
            let floor = (0..<16).flatMap { y in (0..<14).flatMap { x in [x * 25 + 12, y * 25 + 12] } }
            show(SurveyStatus(stage: .scanning, title: "Scan 3D", detail: "31,4 m² relevés", advice: "Il manque un mur à droite, à 2 m", commands: [.pause, .mark, .finish], cue: .gap, heading: 75,
                              chart: SurveyChart(walls: [.init(0, 0, 350, 0), .init(0, 0, 0, 400), .init(0, 400, 350, 400), .init(350, 0, 350, 400)], openings: [.init(120, 400, 210, 400)], missing: [.init(350, 150, 350, 300)],
                                                 items: [[10, 20, 190, 20, 190, 110, 10, 110], [230, 300, 320, 300, 320, 380, 230, 380]], floor: floor, gaps: [287, 62, 312, 62, 287, 87, 312, 87], x: 170, y: 250, aim: 30, share: 72)))
        default: show(SurveyStatus(stage: .scanning, title: "Pièce 2", detail: "4 murs, 1 porte, 2 fenêtres", advice: "Ralentissez", isUrgent: true, commands: [.finishRoom, .mark], cue: .slow))
        }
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
