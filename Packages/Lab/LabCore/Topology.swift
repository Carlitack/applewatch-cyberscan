import Foundation

/// A drawing of who sees whom. The same network always gives the same one.
public struct Topology: Sendable, Hashable {
    public struct Node: Sendable, Hashable, Identifiable {
        public var id: String, name: String, level: RiskLevel
        /// From 0 to 1, in the width and in the height.
        public var x: Double, y: Double
    }
    public struct Edge: Sendable, Hashable {
        public var from: Node, to: Node
        /// The machine reaches the rest through the other one.
        public var isGateway: Bool
    }

    public private(set) var nodes: [Node] = []
    public private(set) var edges: [Edge] = []
    /// Machines that nobody sees yet, and that see nobody.
    public private(set) var alone: [RankedAsset] = []

    /// Places the machines around the gateways that they use.
    public init(machines: [RankedAsset], links: [Network.Link]) {
        let known = Dictionary(machines.map { ($0.assetId, $0) }) { first, _ in first }
        // Two machines that see each other are one line, and a gateway wins.
        var lines: [Set<String>: (from: String, to: String, isGateway: Bool)] = [:]
        for l in links where l.from != l.to && known[l.from] != nil && known[l.to] != nil {
            let pair: Set = [l.from, l.to]
            if lines[pair] == nil || (l.gateway && lines[pair]?.isGateway == false) { lines[pair] = (l.from, l.to, l.gateway) }
        }
        func byName(_ a: String, _ b: String) -> Bool { (known[a]?.name ?? "", a) < (known[b]?.name ?? "", b) }
        var near: [String: Set<String>] = [:], gateways: Set<String> = [], uses: [String: Set<String>] = [:]
        for l in lines.values {
            near[l.from, default: []].insert(l.to)
            near[l.to, default: []].insert(l.from)
            if l.isGateway {
                gateways.insert(l.to)
                uses[l.from, default: []].insert(l.to)
            }
        }
        let linked = near.keys.sorted(by: byName)
        // Without a gateway, the machine that sees the most is the centre.
        let hubs = gateways.isEmpty ? Array(linked.sorted { (near[$0]?.count ?? 0) > (near[$1]?.count ?? 0) || (near[$0]?.count == near[$1]?.count && byName($0, $1)) }.prefix(1))
            : gateways.sorted(by: byName)
        var around: [String: [String]] = [:]
        for id in linked where !hubs.contains(id) {
            let best = (uses[id] ?? []).sorted(by: byName).first ?? (near[id] ?? []).filter(hubs.contains).sorted(by: byName).first ?? hubs[0]
            around[best, default: []].append(id)
        }

        var placed: [String: Node] = [:]
        func put(_ id: String, _ x: Double, _ y: Double) {
            guard let m = known[id] else { return }
            let node = Node(id: id, name: m.name, level: m.level, x: x, y: y)
            placed[id] = node
            nodes.append(node)
        }
        // A phone is tall: the gateways are one above the other.
        let slot = 1 / Double(max(hubs.count, 1))
        for (i, hub) in hubs.enumerated() {
            let y = slot * (Double(i) + 0.5), ring = around[hub] ?? []
            put(hub, 0.5, y)
            // An odd number of places: no two of them face each other, so a line between them never crosses the gateway.
            let places = ring.count | 1
            for (k, id) in ring.enumerated() {
                let angle = Double(k) / Double(places) * 2 * .pi - .pi / 2
                // Two rings when one is too crowded for the names.
                let far = ring.count > 10 && k % 2 == 1 ? 0.55 : 1
                put(id, 0.5 + cos(angle) * 0.38 * far, y + sin(angle) * slot * 0.4 * far)
            }
        }
        edges = lines.values.compactMap { l in
            guard let a = placed[l.from], let b = placed[l.to] else { return nil }
            return Edge(from: a, to: b, isGateway: l.isGateway)
        }.sorted { ($0.from.id, $0.to.id) < ($1.from.id, $1.to.id) }
        alone = machines.filter { near[$0.assetId] == nil }.sorted { byName($0.assetId, $1.assetId) }
    }
}
