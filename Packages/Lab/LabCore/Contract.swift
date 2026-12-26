import Foundation

/// A closed list of the contract. A value that this version does not know
/// becomes `unknown`: a newer server must not empty a screen.
public protocol Word: RawRepresentable, Codable, Sendable, Hashable, CaseIterable where RawValue == String {
    static var unknown: Self { get }
}

extension Word {
    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// One page of a list.
public struct Page<Item: Codable & Sendable>: Codable, Sendable {
    public var items: [Item]
    public var nextCursor: String?

    public init(items: [Item], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }
}

/// Any JSON value, for the details of an observation.
public enum JSONValue: Codable, Sendable, Hashable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() { self = .null }
        else if let v = try? box.decode(Bool.self) { self = .bool(v) }
        else if let v = try? box.decode(Double.self) { self = .number(v) }
        else if let v = try? box.decode(String.self) { self = .string(v) }
        else if let v = try? box.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try box.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case .bool(let v): try box.encode(v)
        case .number(let v): if let whole = Int(exactly: v) { try box.encode(whole) } else { try box.encode(v) }
        case .string(let v): try box.encode(v)
        case .array(let v): try box.encode(v)
        case .object(let v): try box.encode(v)
        }
    }

    /// Pairs of names and values to show, with the path of each value.
    public func lines(_ path: String = "") -> [(name: String, value: String)] {
        switch self {
        case .null: []
        case .bool(let v): [(path, v ? "oui" : "non")]
        case .number(let v): [(path, Int(exactly: v).map(String.init) ?? String(v))]
        case .string(let v): v.isEmpty ? [] : [(path, v)]
        case .array(let items): items.enumerated().flatMap { $1.lines(path.isEmpty ? "\($0 + 1)" : "\(path) \($0 + 1)") }
        case .object(let fields):
            fields.sorted { $0.key < $1.key }.flatMap { key, value in
                let name = key.replacingOccurrences(of: "_", with: " ")
                return value.lines(path.isEmpty ? name : "\(path) › \(name)")
            }
        }
    }
}

/// The JSON of the server: dates of RFC 3339, with any number of decimals.
public enum Wire {
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let box = try decoder.singleValueContainer()
            let text = try box.decode(String.self)
            guard let date = instant(text) else { throw DecodingError.dataCorruptedError(in: box, debugDescription: "not a date: \(text)") }
            return date
        }
        return d
    }()

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, encoder in
            var box = encoder.singleValueContainer()
            try box.encode(text(date))
        }
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    /// Reads `2026-12-26T06:42:38.556300338Z`, or the same with an offset.
    public static func instant(_ text: String) -> Date? {
        let s = Array(text.utf8)
        func number(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= s.count else { return nil }
            var n = 0
            for c in s[from..<from + count] {
                guard (48...57).contains(c) else { return nil }
                n = n * 10 + Int(c - 48)
            }
            return n
        }
        func mark(_ at: Int, _ c: Character) -> Bool { at < s.count && s[at] == c.asciiValue }
        guard let year = number(0, 4), mark(4, "-"), let month = number(5, 2), (1...12).contains(month), mark(7, "-"), let day = number(8, 2),
              (1...31).contains(day), mark(10, "T"), let hour = number(11, 2), hour < 24, mark(13, ":"), let minute = number(14, 2), minute < 60,
              mark(16, ":"), let second = number(17, 2), second <= 60 else { return nil }
        var at = 19, fraction = 0.0
        if mark(at, ".") {
            at += 1
            var unit = 0.1
            let start = at
            while let digit = number(at, 1) {
                fraction += Double(digit) * unit
                unit /= 10
                at += 1
            }
            guard at > start else { return nil }
        }
        var offset = 0
        if mark(at, "Z") {
            at += 1
        } else {
            guard mark(at, "+") || mark(at, "-"), let h = number(at + 1, 2), mark(at + 3, ":"), let m = number(at + 4, 2) else { return nil }
            offset = (h * 3600 + m * 60) * (s[at] == 45 ? -1 : 1)
            at += 6
        }
        guard at == s.count else { return nil }
        // Days since 1970 in the Gregorian calendar, with years that start in March.
        let y = month > 2 ? year : year - 1, m = (month + 9) % 12
        let days = 365 * y + y / 4 - y / 100 + y / 400 + (m * 306 + 5) / 10 + day - 1 - 719_468
        return Date(timeIntervalSince1970: Double(days * 86400 + hour * 3600 + minute * 60 + second - offset) + fraction)
    }

    /// Writes an instant with milliseconds, in UTC.
    public static func text(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }
}
