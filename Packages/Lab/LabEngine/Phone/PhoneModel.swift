import LabClient
import LabCore

/// The language model of this phone, when its system has one.
public struct PhoneModel: DeviceModel {
    public init() {}

    public var name: String {
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) { return AppleModel().name }
        #endif
        return "iPhone"
    }

    public var obstacle: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) { return AppleModel().obstacle }
        #endif
        return "L’IA de l’iPhone demande iOS 26."
    }

    public func answer(system: String, user: String, schema: [String: JSONValue]) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) { return try await AppleModel().answer(system: system, user: user, schema: schema) }
        #endif
        throw ConnectionFailure.notUnderstood(obstacle ?? "")
    }
}
