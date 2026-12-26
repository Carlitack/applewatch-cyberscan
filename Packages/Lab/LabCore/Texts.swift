import Foundation

/// French words of the platform. They come from packages/texts, which the
/// dashboard and the reports use too.
public enum French {
    /// The lists of words.json.
    public enum List: String {
        case severity, confidence, exploitability, coverage, findingState, operationState, runStatus, role, riskLevel, criticality, assetKind
        case assetSource, trust, observationSource, agentState, scopeMode, capability, risk, scopeReason, area, verdict, outcome, format
        case indicatorKind, aiTask, aiLocation, aiState, claimKind, aiWarning, cause, paused, family, language, principal, signalKind
        case auditOutcome, fact, action, problem
    }

    private static let words: [String: [String: String]] = {
        do { return try JSONDecoder().decode([String: [String: String]].self, from: Data(wordsJSON.utf8)) } catch {
            fatalError("words.json: \(error)") // Written by the generator: a test sees it first.
        }
    }()

    public static func word(_ list: List, _ value: String) -> String? { words[list.rawValue]?[value] }

    public static func word(_ list: List, _ value: some Word) -> String {
        word(list, value.rawValue) ?? "Inconnu de cette version"
    }

    // The same rules as packages/texts/texts.go. Each runs packages/texts/cases.json.
    private struct Phrase {
        var literals: [String]
        var holes: [String]
        var to: String
    }

    private static let (exact, phrases): ([String: String], [Phrase]) = {
        guard let pairs = try? JSONDecoder().decode([[String]].self, from: Data(phrasesJSON.utf8)) else { fatalError("phrases.json") }
        var exact: [String: String] = [:], phrases: [Phrase] = []
        for pair in pairs {
            var phrase = Phrase(literals: [], holes: [], to: pair[1]), rest = Substring(pair[0])
            while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
                phrase.literals.append(String(rest[..<open]))
                phrase.holes.append(String(rest[open...close]))
                rest = rest[rest.index(after: close)...]
            }
            phrase.literals.append(String(rest))
            if phrase.holes.isEmpty { exact[pair[0]] = pair[1] } else { phrases.append(phrase) }
        }
        return (exact, phrases)
    }()

    /// Translates a text that the platform wrote, or returns nil: what a tool or
    /// a person wrote stays as it is.
    public static func translate(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let known = exact[text] { return known }
        for phrase in phrases {
            if let found = fill(phrase, text) { return found }
        }
        return nil
    }

    public static func text(_ text: String) -> String { translate(text) ?? text }

    // Each literal is looked for once, from left to right: a text that comes from
    // a log or a tool cannot make this slow.
    private static func fill(_ phrase: Phrase, _ text: String) -> String? {
        guard text.hasPrefix(phrase.literals[0]) else { return nil }
        var rest = text.dropFirst(phrase.literals[0].count), values: [String: String] = [:]
        for (i, hole) in phrase.holes.enumerated() {
            let literal = phrase.literals[i + 1]
            var value: String
            if i == phrase.holes.count - 1 {
                guard rest.hasSuffix(literal) else { return nil }
                value = String(rest.dropLast(literal.count))
            } else {
                guard let found = rest.range(of: literal) else { return nil }
                value = String(rest[..<found.lowerBound])
                rest = rest[found.upperBound...]
            }
            if value.isEmpty { return nil }
            if hole.hasSuffix("+}") {
                guard let known = translate(value) else { return nil }
                value = known
            }
            values[hole] = value
        }
        var out = "", from = Substring(phrase.to)
        while let open = from.firstIndex(of: "{"), let close = from[open...].firstIndex(of: "}") {
            let mark = String(from[open...close])
            out += from[..<open] + (values[mark] ?? mark)
            from = from[from.index(after: close)...]
        }
        return out + from
    }
}

extension Summary.NewFinding {
    /// The start of its day, where the reader is: « 2026-12-26 » names no hour.
    public var date: Date? { try? Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
}
