import Foundation
import Testing
@testable import LabCore

@Suite struct TypedTests {
    @Test func understandsTargets() {
        let typed = " 192.168.1.10 \n10.0.0.0/8\nfd00::1\nfd00::/64\n\n*.Lab.example\nNAS.local\n1.2.3"
        #expect(Target.read(typed) == [
            Target(kind: .network, value: "192.168.1.10/32"), Target(kind: .network, value: "10.0.0.0/8"), Target(kind: .network, value: "fd00::1/128"),
            Target(kind: .network, value: "fd00::/64"), Target(kind: .domain, value: "lab.example"), Target(kind: .hostname, value: "nas.local"),
            Target(kind: .hostname, value: "1.2.3"),
        ])
        #expect(Target.read(" \n").isEmpty)
    }

    @Test func writesTargetsBack() {
        let targets = [Target(kind: .asset, value: "x"), Target(kind: .domain, value: "lab.example"), Target(kind: .network, value: "10.0.0.0/8")]
        #expect(Target.text(targets) == "*.lab.example\n10.0.0.0/8")
        #expect(Target.read(Target.text(targets)) == Array(targets.dropFirst()))
    }

    @Test(arguments: [("AA-bb-cc-00-11-22", Asset.Identifier.Kind.mac, "aa:bb:cc:00:11:22"), ("192.168.1.4", .ip, "192.168.1.4"), ("fe80::1", .ip, "fe80::1"),
                      ("Printer", .hostname, "printer"), ("aa:bb:cc:00:11", .ip, "aa:bb:cc:00:11")])
    func understandsIdentifiers(typed: String, kind: Asset.Identifier.Kind, value: String) {
        #expect(Asset.Identifier(typed: typed) == Asset.Identifier(kind: kind, value: value))
    }

    @Test func understandsPorts() {
        #expect(Asset.Identifier(typed: "  ") == nil)
        #expect(Ports.read("22, 80;443  8080") == [22, 80, 443, 8080])
        for bad in ["", "ssh", "22, ssh", "0", "65536", "-1", "22-80"] { #expect(Ports.read(bad) == nil, "\(bad)") }
    }
}
