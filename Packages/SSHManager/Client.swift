import CyberCore
import Foundation
import NIOCore
import NIOPosix
import NIOSSH

public struct SSHEndpoint: Sendable, Equatable {
    public var host: String
    public var port: Int
    public var user: String
    /// Empreinte approuvée ; nil tant que l'utilisateur ne l'a pas validée.
    public var trustedFingerprint: String?
    public init(host: String, port: Int = 22, user: String, trustedFingerprint: String?) throws {
        guard IPv4(host) != nil || Hostname.normalize(host) != nil else { throw CyberError.invalidInput("Adresse de serveur invalide.") }
        guard (1...65535).contains(port) else { throw CyberError.invalidInput("Port invalide.") }
        guard user.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_.\-]{0,31}/) != nil else { throw CyberError.invalidInput("Nom d'utilisateur invalide.") }
        self.host = host; self.port = port; self.user = user; self.trustedFingerprint = trustedFingerprint
    }
}

public struct CommandOutput: Sendable, Equatable {
    public var exitStatus: Int?
    public var standardOutput: String
    public var standardError: String
    public init(exitStatus: Int?, standardOutput: String, standardError: String) {
        self.exitStatus = exitStatus; self.standardOutput = standardOutput; self.standardError = standardError
    }
}

public protocol RemoteExecuting: Sendable {
    func run(_ command: String, on endpoint: SSHEndpoint, key: SSHKeyPair, policy: ScopePolicy, timeout: Duration) async throws -> CommandOutput
}

/// Une connexion par commande : pas de session persistante, donc rien à maintenir en arrière-plan.
public struct SSHClient: RemoteExecuting {
    static let maxOutput = 512 * 1024
    public init() {}

    public func run(_ command: String, on endpoint: SSHEndpoint, key: SSHKeyPair, policy: ScopePolicy, timeout: Duration = .seconds(20)) async throws -> CommandOutput {
        try policy.authorize(host: endpoint.host)
        let hostKey = HostKeyVerifier(trusted: endpoint.trustedFingerprint)
        let auth = KeyAuthentication(user: endpoint.user, key: NIOSSHPrivateKey(ed25519Key: key.key))
        let limit = TimeAmount.nanoseconds(timeout.components.seconds * 1_000_000_000 + timeout.components.attoseconds / 1_000_000_000)

        let bootstrap = ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connectTimeout(min(limit, .seconds(10)))
            .channelOption(.tcpOption(.tcp_nodelay), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let ssh = NIOSSHHandler(role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: hostKey)),
                                            allocator: channel.allocator, inboundChildChannelInitializer: nil)
                    try channel.pipeline.syncOperations.addHandler(ssh)
                    try channel.pipeline.syncOperations.addHandler(ErrorCloser(auth: auth))
                }
            }
        let channel: any Channel
        do { channel = try await bootstrap.connect(host: endpoint.host, port: endpoint.port).get() }
        catch { throw SSHError.connectionFailed(Self.describe(error)) }

        return try await withTaskCancellationHandler {
            do {
                let output = try await Self.execute(command, on: channel, limit: limit)
                try? await channel.close()
                return output
            } catch {
                try? await channel.close()
                try Task.checkCancellation()
                // La cause réelle (clé d'hôte, authentification) prime sur l'erreur de canal qui en découle.
                if let cause = hostKey.failure ?? auth.failure { throw cause }
                if let e = error as? SSHError { throw e }
                throw SSHError.connectionFailed(Self.describe(error))
            }
        } onCancel: { channel.close(promise: nil) }
    }

    private static func execute(_ command: String, on channel: any Channel, limit: TimeAmount) async throws -> CommandOutput {
        let result = channel.eventLoop.makePromise(of: CommandOutput.self)
        // Délai global couvrant négociation, authentification et exécution.
        let timer = channel.eventLoop.scheduleTask(in: limit) {
            result.fail(SSHError.timeout)
            channel.close(promise: nil)
        }
        channel.closeFuture.whenComplete { _ in result.fail(SSHError.connectionFailed("connexion fermée par le serveur")) }
        channel.eventLoop.execute {
            do {
                let ssh = try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                let opened = channel.eventLoop.makePromise(of: (any Channel).self)
                ssh.createChannel(opened, channelType: .session) { child, _ in
                    child.eventLoop.makeCompletedFuture {
                        try child.pipeline.syncOperations.addHandler(ExecHandler(command: command, promise: result))
                    }
                }
                opened.futureResult.whenFailure { result.fail($0) }
            } catch { result.fail(error) }
        }
        defer { timer.cancel() }
        return try await result.futureResult.get()
    }

    private static func describe(_ error: any Error) -> String {
        if let e = error as? NIOConnectionError {
            if let c = e.connectionErrors.first { return describe(c.error) }
            if e.dnsAError != nil { return "nom introuvable" }
        }
        if let e = error as? IOError { return String(cString: strerror(e.errnoCode)) }
        if case ChannelError.connectTimeout = error { return "délai dépassé" }
        return String(describing: error)
    }
}

/// Épinglage : seule une empreinte explicitement approuvée est acceptée.
final class HostKeyVerifier: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let trusted: String?
    private let lock = NSLock()
    private var _failure: SSHError?
    var failure: SSHError? { lock.withLock { _failure } }
    init(trusted: String?) { self.trusted = trusted }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let received = HostKeyFingerprint.sha256(openSSHPublicKey: String(openSSHPublicKey: hostKey)) ?? "illisible"
        if let trusted, trusted == received { validationCompletePromise.succeed(()); return }
        let error: SSHError = trusted.map { .hostKeyChanged(expected: $0, received: received) } ?? .unknownHostKey(fingerprint: received)
        lock.withLock { _failure = error }
        validationCompletePromise.fail(error)
    }
}

/// Propose la clé une seule fois ; un second appel signifie un refus.
final class KeyAuthentication: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let user: String
    private let key: NIOSSHPrivateKey
    private let lock = NSLock()
    private var offered = false
    private var _failure: SSHError?
    var failure: SSHError? { lock.withLock { _failure } }
    init(user: String, key: NIOSSHPrivateKey) { self.user = user; self.key = key }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        let first = lock.withLock { () -> Bool in
            if !offered && availableMethods.contains(.publicKey) { offered = true; return true }
            _failure = .authenticationFailed
            return false
        }
        if first { nextChallengePromise.succeed(.init(username: user, serviceName: "", offer: .privateKey(.init(privateKey: key)))) }
        else { nextChallengePromise.fail(SSHError.authenticationFailed) }
    }
}

private final class ErrorCloser: ChannelInboundHandler {
    typealias InboundIn = Any
    let auth: KeyAuthentication
    init(auth: KeyAuthentication) { self.auth = auth }
    func errorCaught(context: ChannelHandlerContext, error: any Error) { context.close(promise: nil) }
}

private final class ExecHandler: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias OutboundIn = Never
    typealias OutboundOut = SSHChannelData
    private let command: String
    private let promise: EventLoopPromise<CommandOutput>
    private var out: [UInt8] = []
    private var err: [UInt8] = []
    private var status: Int?

    init(command: String, promise: EventLoopPromise<CommandOutput>) { self.command = command; self.promise = promise }

    func channelActive(context: ChannelHandlerContext) {
        let request = SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)
        let promise = self.promise
        context.triggerUserOutboundEvent(request).whenFailure { promise.fail($0) }
        context.fireChannelActive()
    }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard case .byteBuffer(let buffer) = message.data else { return }
        if message.type == .stdErr { err += buffer.readableBytesView } else { out += buffer.readableBytesView }
        if out.count + err.count > SSHClient.maxOutput {
            promise.fail(SSHError.outputTooLarge)
            context.close(promise: nil)
        }
    }
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        switch event {
        case let e as SSHChannelRequestEvent.ExitStatus: status = e.exitStatus
        case is ChannelFailureEvent:
            promise.fail(SSHError.connectionFailed("exécution de commande refusée par le serveur"))
            context.close(promise: nil)
        default: context.fireUserInboundEventTriggered(event)
        }
    }
    func channelInactive(context: ChannelHandlerContext) {
        promise.succeed(CommandOutput(exitStatus: status, standardOutput: String(decoding: out, as: UTF8.self), standardError: String(decoding: err, as: UTF8.self)))
        context.fireChannelInactive()
    }
    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        promise.fail(error)
        context.close(promise: nil)
    }
}
