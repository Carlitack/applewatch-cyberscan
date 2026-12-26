import CyberCore
import Foundation
@testable import ServiceAudit
import XCTest
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

/// Transport POSIX, pour confronter l'audit à de vrais services sous Linux. L'app utilise `NetworkTransport`.
struct SocketTransport: AuditTransport {
    func exchange(host: String, port: UInt16, tls: Bool, steps: [Step], timeout: Duration) async throws -> [Data] {
        guard !tls else { throw CyberError.unavailable("TLS non pris en charge par le transport de test") }
        return try await withCheckedThrowingContinuation { k in
            DispatchQueue.global().async { k.resume(with: Result { try Self.run(host, port, steps, Int(timeout.components.seconds)) }) }
        }
    }
    private static func run(_ host: String, _ port: UInt16, _ steps: [Step], _ seconds: Int) throws -> [Data] {
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0), noSignal = Int32(MSG_NOSIGNAL)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0), noSignal: Int32 = 0
        #endif
        defer { close(fd) }
        var tv = timeval(tv_sec: max(1, seconds), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr(host)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { throw CyberError.unavailable("connexion refusée") }
        var out: [Data] = []
        for s in steps {
            if let d = s.send { _ = d.withUnsafeBytes { send(fd, $0.baseAddress, d.count, noSignal) } }
            var got = Data(), buffer = [UInt8](repeating: 0, count: 65_536), closed = false
            while !closed, got.isEmpty || !s.isComplete(got) {
                let n = recv(fd, &buffer, buffer.count, 0)
                if n <= 0 { closed = true } else { got.append(contentsOf: buffer[0..<n]) }
            }
            out.append(got)
            if closed { break }
        }
        return out
    }
}

/// `CW_AUDIT_PORTS="21=ftp-anon,ftp-clear 445=smb1"` : chaque port doit produire au moins ces constats. Voir Scripts/audit-integration.sh.
final class AuditIntegrationTests: XCTestCase {
    func testFindsKnownMisconfigurations() async throws {
        guard let spec = ProcessInfo.processInfo.environment["CW_AUDIT_PORTS"] else { throw XCTSkip("CW_AUDIT_PORTS absent") }
        let expected = Dictionary(uniqueKeysWithValues: spec.split(separator: " ").map { e -> (UInt16, Set<String>) in
            let p = e.split(separator: "=", omittingEmptySubsequences: false)
            return (UInt16(p[0])!, Set(p[1].split(separator: ",").map(String.init)))
        })
        let policy = ScopePolicy(scopes: [try AuthorizedScope(label: "banc", target: .network(IPv4Network("127.0.0.1/32")!), justification: "local")])
        var transports: [any AuditTransport] = [SocketTransport()]
        #if canImport(Network)
        transports.append(NetworkTransport())
        #endif
        for t in transports {
            let r = try await ServiceAuditor(transport: t).audit(host: "127.0.0.1", ports: Array(expected.keys), accessChecks: true, policy: policy)
            print(String(decoding: try r.json(), as: UTF8.self))
            for (port, checks) in expected {
                let found = Set(r.findings.filter { $0.port == port }.map(\.check))
                XCTAssertTrue(checks.isSubset(of: found), "\(type(of: t)) port \(port) : attendu \(checks.sorted()), obtenu \(found.sorted())")
                let service = r.services.first { $0.port == port }
                XCTAssertNotNil(service?.name, "port \(port) non identifié")
                // 21443 refuse TLS 1.3, 21444 n'accepte que lui.
                if port == 21443 { XCTAssertEqual(service?.tls.contains("TLS 1.3"), false, "\(service?.tls ?? [])"); XCTAssertEqual(service?.tls.contains("TLS 1.2"), true) }
                if port == 21444 { XCTAssertEqual(service?.tls, ["TLS 1.3"]) }
                if port == 21445 { XCTAssertEqual(service?.tls.isEmpty, false, "HTTPS sur un port inhabituel pris pour du HTTP") }
            }
        }
    }
}
