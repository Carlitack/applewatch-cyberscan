import Foundation
import HealthKit
import SensorKit

/// Pouls en direct. Le capteur ne mesure en continu que pendant une séance : elle est ouverte ici, puis supprimée.
@Observable
final class HeartTool {
    private(set) var stats = HeartStats()
    private(set) var status = "Démarrage…"
    private(set) var isMeasuring = false
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var relay: HeartRelay?
    @ObservationIgnored private var wanted = false
    var isOn: Bool { wanted }
    @ObservationIgnored private var limit: Task<Void, Never>?
    private static let maximumMinutes = 30
    @ObservationIgnored private var isLimited = true

    /// Pendant une sortie, le capteur s'arrête avec elle et non au bout de trente minutes.
    func start(limited: Bool = true) {
        guard !wanted else { return }
        wanted = true
        isLimited = limited
        if !limited { stats = HeartStats() }
        guard HKHealthStore.isHealthDataAvailable() else { status = "Santé indisponible sur cette montre"; return }
        status = "Autorisation Santé…"
        ToolTrace.mark("Cœur : autorisation")
        store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [HKQuantityType(.heartRate)]) { @Sendable [weak self] _, error in
            let reason = error?.localizedDescription, code = (error as? HKError)?.code
            DispatchQueue.main.async { self?.authorized(reason: reason, code: code) }
        }
    }

    private func authorized(reason: String?, code: HKError.Code?) {
        guard wanted, session == nil else { return }
        if let reason {
            // Sans la capacité HealthKit dans la signature, le système refuse toute demande.
            status = code == .errorHealthDataUnavailable ? "Santé indisponible sur cette montre" : "Santé refusée : utilisez l'IPA « cœur ». (\(reason))"
            ToolTrace.clear()
            return
        }
        guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
            status = "Autorisez « Entraînements » : iPhone › Santé › Partage › Apps"
            ToolTrace.clear()
            return
        }
        ToolTrace.mark("Cœur : ouverture du capteur")
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .other
        configuration.locationType = .unknown
        do {
            let s = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let b = s.associatedWorkoutBuilder()
            b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            let r = HeartRelay(onBeat: { [weak self] bpm, date in self?.stats.add(bpm, at: date) },
                               onFailure: { [weak self] in self?.fail($0) })
            s.delegate = r
            b.delegate = r
            session = s; builder = b; relay = r
            let now = Date()
            s.startActivity(with: now)
            b.beginCollection(withStart: now) { @Sendable [weak self] ok, error in
                let reason = ok ? nil : error?.localizedDescription ?? "cause inconnue"
                DispatchQueue.main.async { if let reason { self?.fail(reason) } else { self?.started() } }
            }
        } catch { fail(error.localizedDescription) }
    }

    private func started() {
        guard wanted, session != nil else { return }
        isMeasuring = true
        status = "Actif"
        ToolTrace.mark("Cœur : mesure")
        limit?.cancel()
        guard isLimited else { return }
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.maximumMinutes * 60))
            guard !Task.isCancelled, let self else { return }
            self.stop()
            self.status = "Arrêt automatique après \(Self.maximumMinutes) min. Rouvrez l'écran pour reprendre."
        }
    }
    private func fail(_ reason: String) {
        guard wanted else { return }
        close()
        status = "Capteur : \(reason)"
    }
    /// Rien n'est ajouté à Santé : la séance est abandonnée, jamais enregistrée.
    private func close() {
        limit?.cancel(); limit = nil
        session?.end()
        builder?.discardWorkout()
        session = nil; builder = nil; relay = nil
        isMeasuring = false
        ToolTrace.clear()
    }
    func stop() { wanted = false; close() }
}

/// HealthKit appelle ses délégués hors du fil principal : cette classe n'a pas d'état et y renvoie les valeurs.
nonisolated private final class HeartRelay: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate, Sendable {
    private let onBeat: @MainActor @Sendable (Double, Date) -> Void
    private let onFailure: @MainActor @Sendable (String) -> Void
    init(onBeat: @escaping @MainActor @Sendable (Double, Date) -> Void, onFailure: @escaping @MainActor @Sendable (String) -> Void) {
        self.onBeat = onBeat; self.onFailure = onFailure
    }
    func workoutBuilder(_ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let heart = HKQuantityType(.heartRate)
        guard types.contains(heart), let s = builder.statistics(for: heart), let q = s.mostRecentQuantity() else { return }
        let bpm = q.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), date = s.mostRecentQuantityDateInterval()?.end ?? Date()
        let send = onBeat
        Task { @MainActor in send(bpm, date) }
    }
    func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}
    func workoutSession(_ session: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {}
    func workoutSession(_ session: HKWorkoutSession, didFailWithError error: any Error) {
        let reason = error.localizedDescription, send = onFailure
        Task { @MainActor in send(reason) }
    }
}
