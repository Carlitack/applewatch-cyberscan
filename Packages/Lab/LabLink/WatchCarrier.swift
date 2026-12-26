#if canImport(WatchConnectivity)
import CyberCore
import LabCore
import WatchBridge

/// Carries the messages of the lab over the only link that the two apps have.
@MainActor public final class WatchCarrier: Carrier {
    private let link: WatchLink
    public init(link: WatchLink) { self.link = link }

    public var isReachable: Bool { link.isReachable }

    public func send(_ message: WristMessage) async throws -> WristMessage? {
        try await link.send(message.wrapped())?.lab()
    }

    public func deliver(_ message: WristMessage) throws {
        guard link.isActivated else { throw CyberError.unavailable("La liaison avec l'iPhone n'est pas prête. Réessayez.") }
        link.queue(try message.wrapped())
    }
}
#endif
