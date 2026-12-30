#if canImport(WatchConnectivity)
import CyberCore
import Foundation
import Observation
import WatchConnectivity

/// Enveloppe unique de WCSession pour les deux apps. Le lien est chiffré par le système.
@MainActor @Observable
public final class WatchLink {
    public private(set) var isActivated = false
    public private(set) var isReachable = false
    /// iPhone : app Watch installée. Watch : app iPhone installée.
    public private(set) var isCounterpartInstalled = false
    public private(set) var lastError: String?

    @ObservationIgnored public var onMessage: (@MainActor (WatchMessage) async -> WatchMessage?)?
    /// Contenu d'un fichier envoyé par l'autre app.
    @ObservationIgnored public var onFile: (@MainActor (Data) -> Void)?
    @ObservationIgnored public var onStateChange: (@MainActor () -> Void)?
    @ObservationIgnored private var hasHeardFromCounterpart = false
    @ObservationIgnored private var proxy: SessionProxy?

    public init() {}

    public func activate() {
        guard WCSession.isSupported(), proxy == nil else { return }
        let p = SessionProxy(link: self)
        proxy = p
        WCSession.default.delegate = p
        WCSession.default.activate()
    }

    /// Envoi immédiat avec accusé. Lève une erreur si l'autre app n'est pas joignable.
    public func send(_ message: WatchMessage) async throws -> WatchMessage? {
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            throw CyberError.unavailable("Appareil jumelé injoignable.")
        }
        let data = try message.encoded()
        let reply: Data = try await withCheckedThrowingContinuation { c in
            WCSession.default.sendMessageData(data, replyHandler: { @Sendable d in c.resume(returning: d) },
                                              errorHandler: { @Sendable e in c.resume(throwing: e) })
        }
        return reply.isEmpty ? nil : try WatchMessage(decoding: reply)
    }

    /// Livraison garantie mais différée, dans l'ordre. Pour les résultats et alertes, jamais pour les commandes.
    public func queue(_ message: WatchMessage) {
        guard WCSession.default.activationState == .activated, let data = try? message.encoded() else { return }
        WCSession.default.transferUserInfo(["m": data])
    }

    /// Livraison garantie d'un fichier trop gros pour un message. Il est supprimé une fois remis ; d'ici là, le redemander est sans effet.
    public func transfer(_ file: URL) {
        let s = WCSession.default
        guard s.activationState == .activated, !s.outstandingFileTransfers.contains(where: { $0.file.fileURL.lastPathComponent == file.lastPathComponent }) else { return }
        s.transferFile(file, metadata: nil)
    }

    /// Dernier état connu : seul le plus récent est conservé par le système.
    public func publish(_ snapshot: DashboardSnapshot) {
        publish(WatchMessage(module: .securityCenter, payload: .snapshot(snapshot.trimmed())), as: "m")
    }

    /// Dernier état du labo, à côté du précédent. Nil l'efface.
    public func publish(lab message: WatchMessage?) { publish(message, as: "lab") }

    private func publish(_ message: WatchMessage?, as key: String) {
        guard WCSession.default.activationState == .activated else { return }
        #if os(iOS)
        guard isCounterpartInstalled || WCSession.default.isWatchAppInstalled else { return }
        #endif
        do {
            // Le contexte est remplacé en entier : l'autre partie doit y rester.
            var context = WCSession.default.applicationContext
            context[key] = try message?.encoded()
            try WCSession.default.updateApplicationContext(context)
            lastError = nil
        } catch { lastError = error.localizedDescription }
    }

    fileprivate func forgetCounterpart() { hasHeardFromCounterpart = false; refreshState() }

    fileprivate func refreshState(error: String? = nil) {
        let s = WCSession.default
        isActivated = s.activationState == .activated
        isReachable = isActivated && s.isReachable
        #if os(iOS)
        isCounterpartInstalled = isActivated && (s.isWatchAppInstalled || s.isReachable || hasHeardFromCounterpart)
        #else
        isCounterpartInstalled = isActivated && s.isCompanionAppInstalled
        #endif
        if let error { lastError = error }
        onStateChange?()
    }

    fileprivate func receive(file: Data) { onFile?(file) }

    fileprivate func receive(_ data: Data) async -> Data {
        // Un message reçu prouve la présence de l'autre app, même si le système tarde à la déclarer installée.
        if !hasHeardFromCounterpart { hasHeardFromCounterpart = true; refreshState() }
        do {
            let reply = await onMessage?(try WatchMessage(decoding: data))
            return try reply?.encoded() ?? Data()
        } catch {
            lastError = error.localizedDescription
            return (try? WatchMessage(module: .securityCenter, payload: .failure(error.localizedDescription)).encoded()) ?? Data()
        }
    }
}

/// Les rappels WCSession arrivent sur une file d'arrière-plan ; ils sont transférés au MainActor.
private final class SessionProxy: NSObject, WCSessionDelegate, @unchecked Sendable {
    private weak var link: WatchLink?
    init(link: WatchLink) { self.link = link }

    private func update(_ error: String? = nil) { Task { @MainActor [weak link] in link?.refreshState(error: error) } }
    private func deliver(_ dictionary: [String: Any]) {
        for data in ["m", "lab"].compactMap({ dictionary[$0] as? Data }) {
            Task { @MainActor [weak link] in _ = await link?.receive(data) }
        }
    }

    func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        update(error?.localizedDescription)
        if !s.receivedApplicationContext.isEmpty { deliver(s.receivedApplicationContext) }
    }
    func sessionReachabilityDidChange(_ s: WCSession) { update() }
    func session(_ s: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
        let reply = UncheckedReply(send: replyHandler)
        Task { @MainActor [weak link] in reply.send(await link?.receive(data) ?? Data()) }
    }
    func session(_ s: WCSession, didFinish transfer: WCSessionFileTransfer, error: (any Error)?) {
        if error == nil { try? FileManager.default.removeItem(at: transfer.file.fileURL) }
    }
    /// Le système supprime le fichier au retour de cette méthode : il est lu ici.
    func session(_ s: WCSession, didReceive file: WCSessionFile) {
        guard let data = try? Data(contentsOf: file.fileURL) else { return }
        Task { @MainActor [weak link] in link?.receive(file: data) }
    }
    func session(_ s: WCSession, didReceiveUserInfo info: [String: Any]) { deliver(info) }
    func session(_ s: WCSession, didReceiveApplicationContext context: [String: Any]) { deliver(context) }
    #if os(iOS)
    func sessionDidBecomeInactive(_ s: WCSession) { update() }
    /// Changement de montre : réactiver pour la nouvelle.
    func sessionDidDeactivate(_ s: WCSession) {
        Task { @MainActor [weak link] in link?.forgetCounterpart() }
        s.activate()
    }
    func sessionWatchStateDidChange(_ s: WCSession) { update() }
    #else
    func sessionCompanionAppInstalledDidChange(_ s: WCSession) { update() }
    #endif
}

/// WCSession garantit un appel unique du bloc depuis n'importe quelle file.
private struct UncheckedReply: @unchecked Sendable { let send: (Data) -> Void }
#endif
