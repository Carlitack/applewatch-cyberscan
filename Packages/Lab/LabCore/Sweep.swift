import Foundation

/// What a person keeps of a Bluetooth listening: a file for the evidence vault.
/// It holds what was announced to everybody around, and says where that comes from.
public struct BluetoothSweep: Codable, Sendable, Hashable, Identifiable {
    public static let currentFormat = "cwx.ble-sweep/1"
    public static let limit = 500

    public struct Device: Codable, Sendable, Hashable {
        /// What the device announces.
        public var name: String?
        /// What the person calls it.
        public var nickname: String?
        public var guess: String?
        public var category: String
        public var brand: String?
        public var services: [String]
        public var signal: Int
        public var firstSeenAt: Date
        public var lastSeenAt: Date

        enum CodingKeys: String, CodingKey {
            case name, nickname, guess, category, brand, services, signal
            case firstSeenAt = "first_seen_at"
            case lastSeenAt = "last_seen_at"
        }

        public init(name: String?, nickname: String? = nil, guess: String?, category: String, brand: String?, services: [String], signal: Int, firstSeenAt: Date, lastSeenAt: Date) {
            self.name = name
            self.nickname = nickname
            self.guess = guess
            self.category = category
            self.brand = brand
            self.services = services
            self.signal = signal
            self.firstSeenAt = firstSeenAt
            self.lastSeenAt = lastSeenAt
        }
    }

    public var format = BluetoothSweep.currentFormat
    public var id: UUID
    public var recorder: String
    public var startedAt: Date
    public var endedAt: Date
    public var devices: [Device]
    public var limitations: [String]

    enum CodingKeys: String, CodingKey {
        case format, id, recorder, devices, limitations
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }

    /// The devices come with the strongest signal first.
    public init(id: UUID = UUID(), devices: [Device], recorder: String, at now: Date = Date()) {
        self.id = id
        self.recorder = recorder
        self.devices = Array(devices.prefix(Self.limit))
        startedAt = self.devices.map(\.firstSeenAt).min() ?? now
        endedAt = self.devices.map(\.lastSeenAt).max() ?? now
        limitations = [
            "Only devices that announced themselves in Bluetooth Low Energy were heard.",
            "An announcement can be imitated. Names, brands and guesses are clues.",
            "The system hides hardware addresses: a device that changes its address is counted twice.",
        ]
        if devices.count > Self.limit { limitations.append("Only the \(Self.limit) strongest devices were kept.") }
    }

    public var fileName: String {
        "ble-" + Wire.text(startedAt).prefix(19).replacingOccurrences(of: ":", with: "") + "Z.json"
    }
    public func file() throws -> Data { try Wire.encoder.encode(self) }
}
