import LabClient
import LabCore
import Foundation
import Observation

/// One thing that a screen shows: the last known answer at once, then the one of
/// the server.
@MainActor @Observable
public final class Loader<Value: Sendable> {
    public private(set) var value: Value?
    /// When the server gave it.
    public private(set) var at: Date?
    public private(set) var isOld = false
    public private(set) var isLoading = false
    public private(set) var problem: String?
    @ObservationIgnored private var asked: String?

    public init() {}

    public func load(_ endpoint: Endpoint<Value>?, from model: LabModel) async {
        guard let endpoint, let client = model.client else { return }
        let key = endpoint.key
        if asked != key { // Another question: the old answer is not one.
            asked = key
            value = nil
            at = nil
            problem = nil
            if let kept = await client.kept(endpoint), asked == key, value == nil { show(kept) }
        }
        isLoading = true
        defer { if asked == key { isLoading = false } }
        do {
            let new = try await client.read(endpoint)
            guard asked == key, !Task.isCancelled else { return }
            show(new)
            problem = nil
        } catch is CancellationError {} catch {
            guard asked == key else { return }
            problem = error.localizedDescription
            model.lookAt(error)
        }
    }

    /// After an action whose answer is the new state.
    public func set(_ new: Value) {
        value = new
        at = Date()
        isOld = false
        problem = nil
    }

    private func show(_ r: Reading<Value>) {
        value = r.value
        at = r.at
        isOld = r.isOld
    }
}

/// An action that a person started: one at a time, and its result.
@MainActor @Observable
public final class Action {
    public private(set) var isRunning = false
    public private(set) var problem: String?
    /// The same for each attempt, so that the server does it once.
    @ObservationIgnored private var key = UUID()

    public init() {}

    /// Returns true when it worked.
    @discardableResult
    public func run(_ model: LabModel, _ work: @MainActor (Client, WorkspaceAPI, UUID) async throws -> Void) async -> Bool {
        guard !isRunning else { return false }
        guard let client = model.client, let api = model.api else {
            problem = "Choisissez d’abord un espace."
            return false
        }
        isRunning = true
        problem = nil
        defer { isRunning = false }
        do {
            try await work(client, api, key)
            key = UUID()
            model.changed()
            return true
        } catch is CancellationError { return false } catch {
            // After a refusal, a corrected request is another one. After a cut,
            // the server may have done it already.
            if error is Refusal { key = UUID() }
            problem = error.localizedDescription
            model.lookAt(error)
            return false
        }
    }
}
