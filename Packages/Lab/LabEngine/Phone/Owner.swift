#if canImport(LocalAuthentication) && os(iOS)
import Foundation
import LocalAuthentication

/// Asks for the face, the finger or the code of the owner of the phone.
public enum Owner {
    public struct Refused: LocalizedError {
        public var errorDescription: String? { "Votre identité n’a pas été confirmée : rien n’a été fait." }
    }

    public static func confirm(_ why: String) async throws {
        let context = LAContext()
        // A phone without a code belongs to whoever holds it: the server still
        // knows which account asks.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why) else { throw Refused() }
        } catch { throw Refused() }
    }
}
#endif
