import Foundation
import Testing
@testable import LabCore

@Suite struct TopologyTests {
    private func machine(_ id: String, _ level: String = "none") throws -> RankedAsset {
        try Wire.decoder.decode(RankedAsset.self, from: Data(#"{"asset_id":"\#(id)","name":"\#(id)","kind":"host","criticality":"low","archived":false,"level":"\#(level)","score":null,"open_findings":0,"worst":null,"coverage":"unknown","last_seen_at":"2026-12-26T06:42:38Z"}"#.utf8))
    }
    private func link(_ from: String, _ to: String, gateway: Bool = false) -> Network.Link { .init(from: from, to: to, gateway: gateway, interface: "eth0", observedAt: Date()) }

    @Test func placesMachinesAroundTheirGateway() throws {
        let machines = try ["nas", "box", "pi", "tv", "old"].map { try machine($0) }
        let links = [link("nas", "box", gateway: true), link("box", "nas"), link("pi", "box", gateway: true), link("pi", "nas"), link("tv", "tv"), link("pi", "stranger")]
        let t = Topology(machines: machines, links: links)
        #expect(t.nodes.first?.id == "box")
        #expect(t.nodes.first?.x == 0.5 && t.nodes.first?.y == 0.5)
        #expect(Set(t.nodes.map(\.id)) == ["box", "nas", "pi"])
        #expect(t.edges.count == 3)
        #expect(t.edges.filter(\.isGateway).count == 2)
        #expect(t.alone.map(\.assetId) == ["old", "tv"])
        #expect(t.nodes.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        // The order of the answers does not change the drawing.
        #expect(Topology(machines: machines.reversed(), links: links.reversed()) == t)
    }

    /// A line that crosses a third machine reads as two links that do not exist.
    @Test(arguments: 2...12) func noLineCrossesTheGateway(count: Int) throws {
        let names = (0..<count).map { "m\($0)" }
        let links = names.map { link($0, "box", gateway: true) } + names.flatMap { a in names.filter { $0 > a }.map { link(a, $0) } }
        let t = Topology(machines: try (names + ["box"]).map { try machine($0) }, links: links)
        let box = try #require(t.nodes.first)
        for e in t.edges where !e.isGateway {
            let (dx, dy) = (e.to.x - e.from.x, e.to.y - e.from.y)
            let distance = abs(dx * (e.from.y - box.y) - dy * (e.from.x - box.x)) / (dx * dx + dy * dy).squareRoot()
            #expect(distance > 0.01, "\(e.from.name) – \(e.to.name)")
        }
    }

    @Test func worksWithoutAGateway() throws {
        #expect(Topology(machines: [], links: []).nodes.isEmpty)
        let t = Topology(machines: try ["a", "b", "c"].map { try machine($0) }, links: [link("a", "b"), link("b", "c")])
        #expect(t.nodes.first?.id == "b")
        let many = try (0..<40).map { try machine("m\($0)") }
        let big = Topology(machines: many, links: (1..<40).map { link("m\($0)", "m0", gateway: true) } + [link("m1", "m2", gateway: true)])
        #expect(big.nodes.count == 40)
        #expect(Set(big.nodes.map { [$0.x, $0.y] }).count == 40)
    }
}
