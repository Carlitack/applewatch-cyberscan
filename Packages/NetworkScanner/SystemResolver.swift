import CyberCore
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// DNS inverse par le résolveur du système (`getnameinfo`), avec délai maximal.
public struct SystemNameResolver: NameResolving {
    let timeout: TimeInterval
    public init(timeout: TimeInterval = 2.5) { self.timeout = timeout }

    public func reverseName(of ip: IPv4) async -> String? {
        let once = Once<String?>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard once.attach(continuation) else { return }
                let queue = DispatchQueue.global(qos: .utility)
                queue.async { once.resume(Self.lookup(ip)) }
                queue.asyncAfter(deadline: .now() + timeout) { once.resume(nil) }
            }
        } onCancel: { once.resume(nil) } // `getnameinfo` ne s'interrompt pas : on cesse seulement de l'attendre.
    }

    private static func lookup(_ ip: IPv4) -> String? {
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = ip.value.bigEndian
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &buffer, socklen_t(buffer.count), nil, 0, NI_NAMEREQD)
            }
        }
        guard status == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// Garantit une seule reprise de continuation entre plusieurs rappels concurrents.
public final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    private var early: T?
    private var isDone = false
    public init(_ c: CheckedContinuation<T, Never>) { continuation = c }
    public init() {}
    /// Faux si la valeur est arrivée avant la continuation, qui est alors reprise aussitôt.
    public func attach(_ c: CheckedContinuation<T, Never>) -> Bool {
        lock.lock()
        let value = early
        if value == nil { continuation = c }
        lock.unlock()
        if let value { c.resume(returning: value) }
        return value == nil
    }
    @discardableResult
    public func resume(_ value: T) -> Bool {
        lock.lock()
        guard !isDone else { lock.unlock(); return false }
        isDone = true
        let c = continuation
        continuation = nil
        if c == nil { early = value }
        lock.unlock()
        c?.resume(returning: value)
        return true
    }
}

public struct LocalInterface: Sendable, Equatable, Codable {
    public let name: String
    public let ip: IPv4
    public let network: IPv4Network

    /// Interface Wi-Fi (`en0`) active, si elle possède une adresse IPv4.
    public static func wifi() -> LocalInterface? { all().first { $0.name == "en0" } }

    public static func all() -> [LocalInterface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        return sequence(first: head, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let e = entry?.pointee, let a = e.ifa_addr, let m = e.ifa_netmask, a.pointee.sa_family == sa_family_t(AF_INET),
                  let ip = ipv4(a), let mask = ipv4(m), let network = IPv4Network(address: ip, netmask: mask) else { return nil }
            return LocalInterface(name: String(cString: e.ifa_name), ip: ip, network: network)
        }
    }
    /// Adresses IPv6 (16 octets) de l'interface Wi-Fi.
    public static func wifiIPv6() -> [[UInt8]] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        return sequence(first: head, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let e = entry?.pointee, let a = e.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET6), String(cString: e.ifa_name) == "en0" else { return nil }
            return a.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) } }
        }
    }
    private static func ipv4(_ p: UnsafeMutablePointer<sockaddr>) -> IPv4? {
        p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4(value: UInt32(bigEndian: $0.pointee.sin_addr.s_addr)) }
    }
}
