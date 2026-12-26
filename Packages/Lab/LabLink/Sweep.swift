import BluetoothAnalyzer
import Foundation
import LabCore

extension BluetoothSweep {
    /// What the radar of the app heard, to keep it as evidence.
    public init(of heard: [TrackedPeripheral], recorder: String) {
        self.init(devices: heard.sorted { ($0.smoothedRSSI, $0.id.uuidString) > ($1.smoothedRSSI, $1.id.uuidString) }.map {
            Device(name: $0.name, nickname: $0.nickname, guess: $0.guess, category: $0.category.rawValue, brand: $0.company, services: $0.services.map(BLEAssignedNumbers.short).sorted(),
                   signal: Int($0.smoothedRSSI.rounded()), firstSeenAt: $0.firstSeen, lastSeenAt: $0.lastSeen)
        }, recorder: recorder)
    }
}
