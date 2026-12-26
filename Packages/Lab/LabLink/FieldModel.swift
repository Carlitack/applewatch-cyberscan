import LabCore
import Foundation
import Observation

/// The way from the watch to the iPhone.
@MainActor public protocol Carrier: AnyObject {
    var isReachable: Bool { get }
    /// Now, or never.
    func send(_ message: WristMessage) async throws -> WristMessage?
    /// Sooner or later.
    func deliver(_ message: WristMessage) throws
}

/// What the app of the watch knows and does, without its screens.
@MainActor @Observable
public final class FieldModel {
    public private(set) var snapshot: WristSnapshot?
    /// What was asked last, until its answer was read.
    public private(set) var asked: WristRequest?
    public private(set) var reply: WristReply?
    public private(set) var isAsking = false
    public private(set) var news: [WristSnapshot.News] = []

    @ObservationIgnored private let carrier: any Carrier
    @ObservationIgnored private let save: (WristSnapshot?) -> Void
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var following: Task<Void, Never>?
    /// For a tap on the wrist.
    @ObservationIgnored public var onNews: (([WristSnapshot.News]) -> Void)?

    public init(carrier: any Carrier, last: WristSnapshot?, pause: Duration = .seconds(2), save: @escaping (WristSnapshot?) -> Void = { _ in }) {
        self.carrier = carrier
        self.save = save
        self.pause = pause
        snapshot = last
    }

    public var isReachable: Bool { carrier.isReachable }
    /// Older than this, the numbers may no longer be true.
    public func isOld(at now: Date = Date()) -> Bool { snapshot.map { $0.isOld || now.timeIntervalSince($0.at) > 120 } ?? true }

    /// The state in one breath, for Siri.
    public var spoken: String {
        guard let s = snapshot else { return "Aucune donnée du labo. Ouvrez CYBER WATCH sur l’iPhone." }
        let grave = s.grave
        var out = "\(s.workspace) : \(grave == 0 ? "aucun constat grave" : grave == 1 ? "un constat grave" : "\(grave) constats graves")"
        if s.awaitingApproval > 0 { out += ", \(s.awaitingApproval) à décider" }
        if s.agentsOffline > 0 { out += ", \(s.agentsOffline) \(s.agentsOffline > 1 ? "agents" : "agent") hors ligne" }
        if isOld() { out += ". Ces données ont plus de deux minutes" }
        return out + "."
    }

    /// Asks again and again while the app is on screen: the system lets a watch
    /// app do nothing the rest of the time.
    public func follow(every period: Duration = .seconds(20)) {
        guard following == nil else { return }
        following = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: period)
            }
        }
    }

    public func rest() {
        following?.cancel()
        following = nil
    }

    /// Reads the state. It says nothing when it fails: the date on screen does.
    public func refresh() async {
        guard !isAsking, case .reply(let r) = try? await carrier.send(.request(WristRequest(action: .refresh))) else { return }
        if let s = r.snapshot { show(s) }
    }

    /// Does what the person asked, and says what happened. An emergency stop is
    /// sent again while it can still be obeyed, always as the same request, so
    /// that it happens once.
    public func perform(_ action: WristAction, at now: @Sendable () -> Date = { Date() }) async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        let request = WristRequest(at: now(), action: action)
        asked = request
        reply = nil
        while true {
            do {
                guard case .reply(let r) = try await carrier.send(.request(request)) else { throw NoAnswer() }
                if let s = r.snapshot { show(s) }
                reply = r
                if r.done || action != .emergencyStop { return }
            } catch {
                reply = WristReply(id: request.id, text: error.localizedDescription, done: false)
                // Anything else is asked again by the person.
                if action != .emergencyStop { return }
            }
            if now().timeIntervalSince(request.at) >= WristLedger.lifetime - 5 { return }
            do { try await Task.sleep(for: pause) } catch { return }
        }
    }

    struct NoAnswer: LocalizedError {
        var errorDescription: String? { "L’iPhone n’a pas répondu. Ouvrez CYBER WATCH sur l’iPhone." }
    }

    /// The person read the answer.
    public func dismiss() {
        guard !isAsking else { return }
        asked = nil
        reply = nil
    }

    public func readNews() { news = [] }

    /// Sends what the watch heard. The iPhone stores it when it can.
    public func keep(_ sweep: BluetoothSweep) throws { try carrier.deliver(.sweep(sweep)) }

    /// What the iPhone says by itself.
    public func receive(_ message: WristMessage) {
        switch message {
        case .snapshot(let s): show(s)
        case .ended:
            snapshot = nil
            news = []
            save(nil)
        case .request, .reply, .sweep: break
        }
    }

    private func show(_ new: WristSnapshot) {
        guard new != snapshot else { return } // The system gives the same again with every other news of the iPhone.
        if let old = snapshot, old.workspace == new.workspace, new.at < old.at { return } // It came late.
        let fresh = new.news(since: snapshot)
        snapshot = new
        save(new)
        guard !fresh.isEmpty else { return }
        news = Array((fresh + news).prefix(10))
        onNews?(fresh)
    }
}
