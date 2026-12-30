import CyberCore
import CyberDesign
import ServiceAudit
import Survey
import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Rédaction par le modèle d'Apple Intelligence, exécuté sur l'iPhone : aucune donnée d'audit ne sort de l'appareil.
enum Assistant {
    /// nil : disponible. Sinon, la raison à afficher.
    static var unavailability: String? {
        #if canImport(FoundationModels)
        guard #available(iOS 26, *) else { return "Demande iOS 26 ou plus récent." }
        switch SystemLanguageModel.default.availability {
        case .available:
            return SystemLanguageModel.default.supportsLocale(Locale(identifier: "fr_FR")) ? nil : "Le modèle installé ne prend pas en charge le français."
        case .unavailable(.appleIntelligenceNotEnabled): return "Activez Apple Intelligence dans Réglages."
        case .unavailable(.deviceNotEligible): return "Cet iPhone ne prend pas en charge Apple Intelligence."
        case .unavailable(.modelNotReady): return "Le modèle se télécharge. Réessayez plus tard, iPhone en charge et en Wi-Fi."
        case .unavailable: return "Apple Intelligence est indisponible."
        }
        #else
        return "Demande iOS 26 ou plus récent."
        #endif
    }

    static let rules = """
        Tu aides à rédiger un rapport d'audit de sécurité défensif, en français, pour une machine que l'auteur possède. \
        Utilise uniquement les constats fournis. N'invente ni faille, ni version, ni CVE, ni chiffre. \
        Style sobre et professionnel, phrases courtes, sans Markdown.
        """
    static func write(_ prompt: String, rules: String = Assistant.rules) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) { return try await LanguageModelSession(instructions: rules).respond(to: prompt).content }
        #endif
        throw CancellationError()
    }

    /// Uniquement les textes de l'app. Les réponses des machines auditées sont exclues : elles pourraient contenir des consignes pour le modèle.
    static func summaryPrompt(_ r: AuditReport) -> String {
        // Le modèle est limité à 4 096 jetons, réponse comprise.
        let lines = r.findings.prefix(15).map { "- [\($0.severity.title)] \($0.title), port \($0.port). Correction : \($0.recommendation)" }.joined(separator: "\n")
        return "Rédige une synthèse en trois courts paragraphes : état général, risques principaux, corrections par priorité.\n"
            + "\(r.services.count) ports audités, \(r.findings.count) constats" + (r.findings.count > 15 ? ", dont les 15 plus graves ci-dessous" : "") + ".\n\(lines)"
    }
    // MARK: Fiche d'un bâtiment

    /// Les mesures sont écrites par l'app. Le modèle décrit seulement ce que le scan a reconnu : un texte contenant un chiffre est écarté.
    static func sheet(_ p: FloorPlan) async throws -> String {
        let rules = """
            Tu décris l'intérieur d'un bâtiment à partir d'un relevé, en français, pour la fiche d'un plan. \
            Utilise uniquement les éléments fournis. N'invente ni pièce, ni meuble, ni état, ni usage. N'écris aucun chiffre ni aucun nombre en lettres : l'app ajoute les mesures. \
            Style sobre, une ou deux phrases par pièce, sans Markdown.
            """
        for _ in 0..<2 {
            let text = try await write(sheetPrompt(p), rules: rules)
            if hasNoFigure(text, in: p) { return text + "\n\n" + figures(p) }
        }
        throw CyberError.unavailable("il a ajouté des chiffres non vérifiés, le texte est écarté. Recommencez.")
    }
    /// Un nom de pièce comme « Pièce 2 » a le droit d'être cité.
    static func hasNoFigure(_ text: String, in p: FloorPlan) -> Bool {
        let rest = p.rooms.map(\.name).sorted { $0.count > $1.count }.reduce(text) { $0.replacingOccurrences(of: $1, with: "", options: .caseInsensitive) }
        return !rest.contains(where: \.isNumber)
    }
    static func sheetPrompt(_ p: FloorPlan) -> String {
        // Le modèle est limité à 4 096 jetons, réponse comprise.
        "Décris ce bâtiment pièce par pièce : ouvertures et équipements reconnus.\n" + p.rooms.prefix(12).map { r in
            func list(_ names: [String]) -> String { Set(names).sorted().joined(separator: ", ") }
            let holes = list(p.openings.filter { $0.room == r.id }.map { $0.kind.title.lowercased() }), items = list(p.items.filter { $0.room == r.id && $0.kind != .other }.map { $0.kind.title.lowercased() })
            return "- \(r.name) : ouvertures : \(holes.isEmpty ? "aucune relevée" : holes) ; équipements : \(items.isEmpty ? "aucun reconnu" : items)"
        }.joined(separator: "\n")
    }
    static func figures(_ p: FloorPlan) -> String {
        p.rooms.map { "\($0.name) : \(Units.squareMetres($0.area)), hauteur \(Units.metres($0.height))" }.joined(separator: "\n") + "\nTotal : \(Units.squareMetres(p.area)) (± \(Units.squareMetres(p.margin(area: p.area))))"
    }

    static func explainPrompt(_ f: AuditFinding) -> String {
        "Explique ce constat à un étudiant en cybersécurité : ce qu'il signifie, le risque concret, puis comment vérifier la correction. 120 mots au maximum.\nConstat : \(f.title). Gravité : \(f.severity.title). Référence : \(f.reference). Correction : \(f.recommendation)"
    }
}

/// Texte produit à la demande, toujours signalé comme généré.
struct AssistantText: View {
    let title: String
    let produce: () async throws -> String
    init(title: String, prompt: String) { self.init(title: title) { try await Assistant.write(prompt) } }
    init(title: String, produce: @escaping () async throws -> String) { self.title = title; self.produce = produce }
    @State private var text = ""
    @State private var failure: String?
    @State private var isWriting = false
    var body: some View {
        if let reason = Assistant.unavailability {
            Text("Apple Intelligence : \(reason)").font(.caption).foregroundStyle(CW.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if !text.isEmpty {
                    Text(text).font(.callout).textSelection(.enabled)
                    Text("Généré par Apple Intelligence sur cet iPhone. Relisez avant usage.").font(.caption2).foregroundStyle(CW.secondary)
                    ShareLink(item: text).font(.caption)
                }
                if let failure { Text(failure).font(.caption).foregroundStyle(CW.orange) }
                if isWriting { ProgressView() }
                else { Button(text.isEmpty ? title : "Recommencer", systemImage: "apple.intelligence") { Task { await write() } }.buttonStyle(.borderless) }
            }
        }
    }
    private func write() async {
        isWriting = true
        failure = nil
        defer { isWriting = false }
        do { text = try await produce() }
        catch { failure = "Le modèle n'a pas pu répondre : \(error.localizedDescription)" }
    }
}
