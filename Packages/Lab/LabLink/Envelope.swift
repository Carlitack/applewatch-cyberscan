import CyberCore
import LabCore
import WatchBridge

extension WristMessage {
    /// The same, for the link of the two apps.
    public func wrapped() throws -> WatchMessage { WatchMessage(module: .securityCenter, payload: .lab(try encoded())) }
}

extension WatchMessage {
    /// What the lab says in it, or nil when it says something else.
    public func lab() throws -> WristMessage? {
        switch payload {
        case .lab(let data): try WristMessage(decoding: data)
        case .failure(let why): throw CyberError.unavailable(why)
        case .action, .operation, .alert, .snapshot, .survey: nil
        }
    }
}
