import CyberCore
@testable import NetworkScanner
import Foundation
import XCTest

final class NetworkRiskTests: XCTestCase {
    private func host(_ ip: String, _ ports: [UInt16]) -> HostObservation {
        HostObservation(ip: IPv4(ip)!, openPorts: ports.map { OpenPort(port: $0, latencyMS: 1) }, lastSeen: Date())
    }
    private func report(_ hosts: [HostObservation]) -> ScanReport {
        ScanReport(network: IPv4Network(address: IPv4("192.168.1.0")!, prefix: 24)!, startedAt: Date(), finishedAt: Date(),
                   ports: [23, 2375, 6379, 9100, 445, 3306, 3389], hosts: hosts)
    }
    func testDangerousServicesAreFlagged() {
        let f = NetworkRisk.assess(report([
            host("192.168.1.10", [23]),       // telnet
            host("192.168.1.11", [2375]),     // docker api
            host("192.168.1.12", [6379]),     // redis
            host("192.168.1.13", [9100]),     // imprimante
        ]))
        XCTAssertTrue(f.contains { $0.check == "svc-23" && $0.severity == .high })
        XCTAssertTrue(f.contains { $0.check == "svc-2375" && $0.severity == .critical })
        XCTAssertTrue(f.contains { $0.check == "svc-6379" && $0.severity == .critical })
        XCTAssertTrue(f.contains { $0.check == "printer" })
        // Le plus grave en tête.
        XCTAssertEqual(f.first?.severity, .critical)
        XCTAssertEqual(NetworkRisk.level(f), .critical)
    }
    func testHighlyExposedHost() {
        let f = NetworkRisk.assess(report([host("192.168.1.20", [445, 3306, 3389, 23])]))
        XCTAssertTrue(f.contains { $0.check == "multi" && $0.severity == .high })
    }
    func testCleanHostNoFindings() {
        let f = NetworkRisk.assess(report([host("192.168.1.30", [443])]))
        XCTAssertTrue(f.isEmpty)
    }
    func testConnectionGuideListsOnlyKnownServices() {
        XCTAssertEqual(ConnectionGuide.ways([445, 22, 6379], ip: "10.0.0.5").map(\.port), [22, 445])
        XCTAssertTrue(ConnectionGuide.ways([8443], ip: "10.0.0.5")[0].how.contains("https://10.0.0.5:8443"))
    }
}
