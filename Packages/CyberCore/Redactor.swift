import Foundation

/// Masque ce qui identifie une personne ou une machine dans un texte destiné à être partagé.
public enum Redactor {
    /// `names` : noms connus de l'app (serveurs, appareils) à masquer littéralement.
    public static func scrub(_ text: String, names: [String] = []) -> String {
        let text = names.filter { $0.count >= 3 }.sorted { $0.count > $1.count }
            .reduce(text) { $0.replacingOccurrences(of: $1, with: "[nom]", options: .caseInsensitive) }
        let rules: [(String, String)] = [
            (#"«[^»]*»"#, "« … »"),
            (#"[\w.+-]+@[\w.-]+"#, "[adresse]"),
            (#"\b[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\b"#, "[id]"),
            (#"\b([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b"#, "[mac]"),
            (#"\b\d{1,3}(\.\d{1,3}){3}(/\d+)?\b"#, "[ip]"),
            (#"\b([0-9A-Fa-f]{1,4}:){3,}[0-9A-Fa-f:]*"#, "[ip]"),
            (#"\b([\w-]+\.)+[A-Za-z]{2,}\b"#, "[hôte]"),
        ]
        return rules.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }
}
