import Synchronization

/// Secrets that end with the app, for tests.
public final class MemorySecrets: SecretStore {
    private let kept = Mutex<[String: String]>([:])
    public init() {}
    public func read(_ name: String) -> String? { kept.withLock { $0[name] } }
    public func write(_ value: String, for name: String) { kept.withLock { $0[name] = value } }
    public func delete(_ name: String) { kept.withLock { $0[name] = nil } }
}
