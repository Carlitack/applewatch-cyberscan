import Foundation
import WatchBridge
import WatchKit

/// Joue un rythme au poignet, un coup après l'autre : watchOS ignore un coup qui arrive pendant le précédent.
enum Wrist {
    static let key = "cwWrist"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    private static var playing: Task<Void, Never>?

    static func play(_ beats: [SurveyCue.Beat]) {
        playing?.cancel()
        playing = Task {
            for (i, b) in beats.enumerated() {
                if i > 0 { try? await Task.sleep(for: .milliseconds(320)) }
                guard !Task.isCancelled else { return }
                WKInterfaceDevice.current().play(haptic(b))
            }
        }
    }
    private static func haptic(_ b: SurveyCue.Beat) -> WKHapticType {
        switch b { case .knock: .start; case .strong: .notification; case .up: .directionUp; case .down: .directionDown; case .success: .success }
    }
}
