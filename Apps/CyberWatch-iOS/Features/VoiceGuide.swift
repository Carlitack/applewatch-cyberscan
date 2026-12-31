import AVFoundation
import CyberDesign
import SwiftUI

/// Dit les consignes du scan à voix haute : les yeux restent sur la pièce, et une personne aveugle peut scanner.
@Observable
final class VoiceGuide {
    static let key = "cwScanVoice"
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var last: (text: String, date: Date)?

    func say(_ a: ScanAdvice?) {
        guard let a, UserDefaults.standard.bool(forKey: Self.key) else { return }
        let t = a.text
        // La même consigne ne se répète pas avant dix secondes. Seule une urgence coupe la phrase en cours.
        if let last, last.text == t, last.date.timeIntervalSinceNow > -10 { return }
        guard a.isUrgent || !voice.isSpeaking else { return }
        last = (t, Date())
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        voice.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: t)
        u.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        voice.speak(u)
    }
    func stop() {
        voice.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct VoiceToggle: View {
    @AppStorage(VoiceGuide.key) private var isOn = false
    var body: some View { Toggle(isOn: $isOn) { VStack(alignment: .leading) { Text("Dire les consignes"); Text("À voix haute, pendant le scan.").font(.caption).foregroundStyle(CW.secondary) } } }
}
