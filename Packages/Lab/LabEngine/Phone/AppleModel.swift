#if canImport(FoundationModels)
import LabClient
import LabCore
import Foundation
import FoundationModels

/// The language model of Apple Intelligence, which runs on this phone. Nothing
/// that it reads leaves the phone, except for its answer, which goes to the
/// server of the person.
@available(iOS 26, macOS 26, *)
struct AppleModel: DeviceModel {
    var name: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "Apple Intelligence (iOS \(v.majorVersion).\(v.minorVersion))"
    }

    var obstacle: String? {
        switch SystemLanguageModel.default.availability {
        case .available: SystemLanguageModel.default.supportsLocale(Locale(identifier: "fr_FR")) ? nil : "Le modèle installé ne connaît pas le français."
        case .unavailable(.appleIntelligenceNotEnabled): "Activez Apple Intelligence dans Réglages."
        case .unavailable(.deviceNotEligible): "Cet iPhone n’a pas Apple Intelligence."
        case .unavailable(.modelNotReady): "Le modèle se télécharge. Réessayez plus tard, en charge et en Wi-Fi."
        case .unavailable: "Apple Intelligence n’est pas disponible."
        }
    }

    // The form of the server, for a model that only follows a Swift type. The
    // server checks the answer again, with the items that it may cite.
    @Generable
    struct Answer: Encodable {
        @Guide(description: "Two to five sentences.")
        var summary: String
        @Guide(description: "What the data shows, one thing at a time.", .maximumCount(8))
        var claims: [Claim]
        @Guide(description: "What to do now, the most useful first.", .maximumCount(5))
        var nextSteps: [Step]
        @Guide(description: "What the data cannot tell.", .maximumCount(4))
        var limitations: [String]

        enum CodingKeys: String, CodingKey {
            case summary, claims, limitations
            case nextSteps = "next_steps"
        }
    }

    @Generable
    struct Claim: Encodable {
        var statement: String
        @Guide(description: "fact when an item says it, inference when it is deduced, context for general knowledge.")
        var kind: Kind
        @Guide(description: "Names of the items that support it, such as E1.", .maximumCount(6))
        var evidence: [String]
        var confidence: Level
    }

    @Generable
    struct Step: Encodable {
        var action: String
        var reason: String
        @Guide(description: "Names of the items that support it, such as E1.", .maximumCount(6))
        var evidence: [String]
    }

    @Generable
    enum Kind: String, Encodable { case fact, inference, context }

    @Generable
    enum Level: String, Encodable { case low, medium, high }

    func answer(system: String, user: String, schema: [String: JSONValue]) async throws -> String {
        let session = LanguageModelSession(instructions: system)
        do {
            let answer = try await session.respond(to: user, generating: Answer.self, options: GenerationOptions(sampling: .greedy)).content
            return String(decoding: try JSONEncoder().encode(answer), as: UTF8.self)
        } catch let error as LanguageModelSession.GenerationError {
            throw Failure(why: error)
        }
    }

    struct Failure: LocalizedError {
        let why: LanguageModelSession.GenerationError
        var errorDescription: String? {
            switch why {
            case .exceededContextWindowSize: "Il y a trop de données pour le modèle de l’iPhone. Choisissez une autre IA."
            case .guardrailViolation: "Le modèle d’Apple refuse de traiter ce texte. Choisissez une autre IA."
            default: "Le modèle de l’iPhone n’a pas pu répondre : \(why.localizedDescription)"
            }
        }
    }
}
#endif
