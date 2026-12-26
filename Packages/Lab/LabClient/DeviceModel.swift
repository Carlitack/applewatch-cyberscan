import LabCore
import Foundation

/// The language model of the phone.
public protocol DeviceModel: Sendable {
    var name: String { get }
    /// Why it cannot answer now, or nil.
    var obstacle: String? { get async }
    /// Answers with the JSON document that the schema describes.
    func answer(system: String, user: String, schema: [String: JSONValue]) async throws -> String
}

extension Client {
    /// Has the model of this phone answer a question that waits for one. The
    /// server prepared the text, without the secrets, and checks the answer like
    /// the one of any other model.
    public func answer(_ analysis: AiAnalysis, in workspace: WorkspaceAPI, with model: any DeviceModel) async throws -> AiAnalysis {
        let prompt = try await call(workspace.prompt(of: analysis.id))
        let text = try await model.answer(system: prompt.system, user: prompt.user, schema: prompt.schema)
        return try await call(workspace.answer(analysis.id, model: model.name, text: text))
    }
}

/// Puts back the real names in a text that a model wrote.
public func reveal(_ text: String, _ aliases: [String: String]) -> String {
    // The longest first: HOST_1 is the beginning of HOST_12.
    aliases.sorted { ($0.key.count, $0.key) > ($1.key.count, $1.key) }.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
}
