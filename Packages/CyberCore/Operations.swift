import Foundation
import Observation

public enum OperationStatus: String, Codable, Sendable, CaseIterable {
    case pending, running, completed, failed, cancelled
    public var isFinal: Bool { self == .completed || self == .failed || self == .cancelled }

    public func canTransition(to next: OperationStatus) -> Bool {
        switch self {
        case .pending: next == .running || next == .failed || next == .cancelled
        case .running: next.isFinal
        case .completed, .failed, .cancelled: false
        }
    }
    public var title: String {
        switch self {
        case .pending: "En attente"
        case .running: "En cours"
        case .completed: "Terminée"
        case .failed: "Échec"
        case .cancelled: "Annulée"
        }
    }
}

public struct CyberOperation: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let createdAt: Date
    public let module: ModuleID
    public let action: String
    /// Périmètre lisible (cible, réseau, serveur) ; nil pour une action locale.
    public let scope: String?
    public private(set) var status: OperationStatus = .pending
    public private(set) var updatedAt: Date
    public var progress: Double?
    /// Résumé du résultat ou message d'erreur.
    public private(set) var result: String?
    /// Sortie détaillée transmise à la montre ; jamais inscrite au journal.
    public var output: String?

    public init(id: UUID = UUID(), createdAt: Date = Date(), module: ModuleID, action: String, scope: String? = nil) {
        self.id = id; self.createdAt = createdAt; self.updatedAt = createdAt
        self.module = module; self.action = action; self.scope = scope
    }

    public mutating func transition(to next: OperationStatus, result: String? = nil, at date: Date = Date()) throws {
        guard status.canTransition(to: next) else {
            throw CyberError.illegalTransition("\(status.rawValue) → \(next.rawValue)")
        }
        status = next
        updatedAt = date
        if let result { self.result = result }
        if next.isFinal { progress = nil }
    }
}

/// Registre unique des opérations : état observable, anti-doublon, arrêt d'urgence.
@MainActor @Observable
public final class OperationCenter {
    public typealias Progress = @MainActor @Sendable (Double) -> Void
    public private(set) var operations: [CyberOperation] = []
    @ObservationIgnored private var tasks: [UUID: Task<String, any Error>] = [:]
    /// Appelé à chaque changement d'état (journal, montre). Pas appelé pour la seule progression.
    @ObservationIgnored public var onChange: (@MainActor (CyberOperation) -> Void)?
    private let capacity: Int

    public init(capacity: Int = 200) { self.capacity = capacity }

    public var running: [CyberOperation] { operations.filter { !$0.status.isFinal } }
    public func operation(_ id: UUID) -> CyberOperation? { operations.first { $0.id == id } }
    public func isRunning(_ module: ModuleID) -> Bool { running.contains { $0.module == module } }

    /// Exécute `body`. Un identifiant déjà connu n'est jamais réexécuté : son état actuel est renvoyé.
    @discardableResult
    public func run(id: UUID = UUID(), module: ModuleID, action: String, scope: String? = nil,
                    body: @escaping @MainActor (@escaping Progress) async throws -> String) async -> CyberOperation {
        if let existing = operation(id) { return existing }
        operations.insert(CyberOperation(id: id, module: module, action: action, scope: scope), at: 0)
        trim()
        apply(id, .pending, nil)

        let task = Task { @MainActor [weak self] in
            try Task.checkCancellation()
            self?.apply(id, .running, nil)
            return try await body { value in self?.setProgress(id, value) }
        }
        tasks[id] = task
        defer { tasks[id] = nil }
        let outcome = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
        switch outcome {
        case .success(let summary):
            // Un corps qui se termine malgré l'annulation reste « annulé » du point de vue de l'utilisateur.
            apply(id, task.isCancelled ? .cancelled : .completed, summary)
        case .failure(let error):
            if error is CancellationError || task.isCancelled { apply(id, .cancelled, "Annulée") }
            else { apply(id, .failed, error.localizedDescription) }
        }
        return operation(id) ?? CyberOperation(id: id, module: module, action: action, scope: scope)
    }

    public func cancel(_ id: UUID) { tasks[id]?.cancel() }

    /// Arrêt d'urgence : annule tout et renvoie le nombre d'opérations interrompues.
    @discardableResult
    public func stopAll() -> Int {
        let n = tasks.count
        tasks.values.forEach { $0.cancel() }
        return n
    }

    private func setProgress(_ id: UUID, _ value: Double) {
        guard let i = operations.firstIndex(where: { $0.id == id }), operations[i].status == .running else { return }
        operations[i].progress = min(max(value, 0), 1)
    }

    private func apply(_ id: UUID, _ status: OperationStatus, _ result: String?) {
        guard let i = operations.firstIndex(where: { $0.id == id }) else { return }
        if operations[i].status != status {
            guard (try? operations[i].transition(to: status, result: result)) != nil else { return }
        }
        onChange?(operations[i])
    }

    private func trim() {
        while operations.count > capacity, let i = operations.lastIndex(where: { $0.status.isFinal }) {
            operations.remove(at: i)
        }
    }
}
