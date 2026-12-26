import Foundation

// What a person types, understood like in the dashboard. The server judges
// whether it is allowed.

extension Target {
    /// Reads one address, network, name or `*.lab.example` per line.
    public static func read(_ typed: String) -> [Target] {
        typed.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { line in
            let address = String(line.prefix { $0 != "/" }), hasBits = line.contains("/")
            if isIPv4(address) { return Target(kind: .network, value: hasBits ? line : "\(address)/32") }
            if address.contains(":") { return Target(kind: .network, value: hasBits ? line : "\(address)/128") }
            if line.hasPrefix("*.") { return Target(kind: .domain, value: line.dropFirst(2).lowercased()) }
            return Target(kind: .hostname, value: line.lowercased())
        }
    }

    /// The same text again, to change it.
    public static func text(_ targets: [Target]) -> String {
        targets.filter { $0.kind != .asset }.map { $0.kind == .domain ? "*.\($0.value)" : $0.value }.joined(separator: "\n")
    }

    static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }
    }
}

extension Asset.Identifier {
    /// Understands an address or a name that a person typed.
    public init?(typed: String) {
        let text = typed.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        let groups = text.split { $0 == ":" || $0 == "-" }
        if groups.count == 6, groups.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) {
            self.init(kind: .mac, value: groups.joined(separator: ":").lowercased())
        } else if Target.isIPv4(text) || text.contains(":") {
            self.init(kind: .ip, value: text)
        } else {
            self.init(kind: .hostname, value: text.lowercased())
        }
    }
}

public enum Ports {
    /// Reads `22, 80 443`. Nil when something is not a port.
    public static func read(_ typed: String) -> [Int]? {
        let words = typed.split { $0 == "," || $0 == ";" || $0.isWhitespace }
        let ports = words.compactMap { Int($0) }.filter { (1...65535).contains($0) }
        return ports.isEmpty || ports.count != words.count ? nil : ports
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
