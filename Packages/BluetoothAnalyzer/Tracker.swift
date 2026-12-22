import CyberCore
import Foundation

public struct BLEAdvertisement: Sendable, Equatable {
    public var id: UUID
    public var name: String?
    public var rssi: Int
    public var serviceUUIDs: [String]
    /// Identifiant d'entreprise Bluetooth SIG extrait des données constructeur.
    public var companyID: UInt16?
    public var isConnectable: Bool
    public var isConnected: Bool
    public var date: Date

    public init(id: UUID, name: String?, rssi: Int, serviceUUIDs: [String] = [], manufacturerData: Data? = nil,
                isConnectable: Bool = false, isConnected: Bool = false, date: Date) {
        self.id = id; self.name = name; self.rssi = rssi; self.serviceUUIDs = serviceUUIDs
        // Les deux premiers octets sont l'identifiant d'entreprise, petit-boutiste.
        companyID = manufacturerData.flatMap { $0.count >= 2 ? UInt16($0[$0.startIndex]) | UInt16($0[$0.startIndex + 1]) << 8 : nil }
        self.isConnectable = isConnectable; self.isConnected = isConnected; self.date = date
    }
}

public struct SignalSample: Codable, Sendable, Equatable {
    public let date: Date
    public let rssi: Int
    public init(date: Date, rssi: Int) { self.date = date; self.rssi = rssi }
}

public struct TrackedPeripheral: Identifiable, Sendable, Equatable {
    /// Identifiant attribué par iOS à CET iPhone : ce n'est pas l'adresse MAC, et il peut changer.
    public let id: UUID
    public var name: String?
    public var services: [String]
    public var companyID: UInt16?
    public var isConnectable: Bool
    public var isConnected: Bool
    public var firstSeen: Date
    public var lastSeen: Date
    public var smoothedRSSI: Double
    public var history: [SignalSample]

    public var company: String? { companyID.flatMap { BLEAssignedNumbers.companies[$0] } }
    public var serviceNames: [String] { services.map { BLEAssignedNumbers.services[$0.uppercased()] ?? $0 } }
    public var category: BLECategory { BLECategory(services: services) }
    public var displayName: String { name ?? company.map { "Appareil \($0)" } ?? "Sans nom" }

    public enum Proximity: String, Sendable, CaseIterable {
        case near, medium, far
        public var title: String { switch self { case .near: "Signal fort"; case .medium: "Signal moyen"; case .far: "Signal faible" } }
    }
    /// Qualifie le signal, pas une distance : obstacles et puissance d'émission faussent toute conversion en mètres.
    public var proximity: Proximity { smoothedRSSI > -60 ? .near : smoothedRSSI > -80 ? .medium : .far }
    /// 0 (très faible) … 1 (très fort), pour le radar.
    public var strength: Double { min(max((smoothedRSSI + 100) / 65, 0), 1) }
}

public enum BLECategory: String, Sendable, CaseIterable, Identifiable {
    case wearable, input, audio, home, tracker, unknown
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .wearable: "Santé / montre"; case .input: "Saisie"; case .audio: "Audio"
        case .home: "Maison"; case .tracker: "Balise"; case .unknown: "Non déterminé"
        }
    }
    init(services: [String]) {
        let s = Set(services.map { $0.uppercased() })
        self = if !s.isDisjoint(with: ["180D", "1816", "1818", "1826", "1814"]) { .wearable }
        else if s.contains("1812") { .input }
        else if !s.isDisjoint(with: ["184E", "1844", "FE2C"]) { .audio }
        else if !s.isDisjoint(with: ["FD5A", "FEED", "FEAA", "FCB2"]) { .tracker }
        else if !s.isDisjoint(with: ["FFF6", "FE0F"]) { .home }
        else { .unknown }
    }
}

public struct BLETracker: Sendable {
    public private(set) var peripherals: [UUID: TrackedPeripheral] = [:]
    private let historyLimit: Int
    private let smoothing = 0.3
    public init(historyLimit: Int = 120) { self.historyLimit = historyLimit }

    /// Renvoie true si le périphérique est vu pour la première fois dans cette session.
    @discardableResult
    public mutating func ingest(_ ad: BLEAdvertisement) -> Bool {
        // 127 = RSSI indisponible (documentation CoreBluetooth).
        let valid = ad.rssi != 127 && ad.rssi < 0
        guard var p = peripherals[ad.id] else {
            guard valid || ad.isConnected else { return false }
            peripherals[ad.id] = TrackedPeripheral(
                id: ad.id, name: ad.name, services: ad.serviceUUIDs, companyID: ad.companyID, isConnectable: ad.isConnectable,
                isConnected: ad.isConnected, firstSeen: ad.date, lastSeen: ad.date, smoothedRSSI: valid ? Double(ad.rssi) : -100,
                history: valid ? [SignalSample(date: ad.date, rssi: ad.rssi)] : [])
            return true
        }
        p.name = ad.name ?? p.name
        p.services = Array(Set(p.services).union(ad.serviceUUIDs)).sorted()
        p.companyID = ad.companyID ?? p.companyID
        p.isConnectable = ad.isConnectable || p.isConnectable
        p.isConnected = ad.isConnected
        p.lastSeen = ad.date
        if valid {
            p.smoothedRSSI = p.history.isEmpty ? Double(ad.rssi) : smoothing * Double(ad.rssi) + (1 - smoothing) * p.smoothedRSSI
            p.history.append(SignalSample(date: ad.date, rssi: ad.rssi))
            if p.history.count > historyLimit { p.history.removeFirst(p.history.count - historyLimit) }
        }
        peripherals[ad.id] = p
        return false
    }

    public func filtered(text: String = "", category: BLECategory? = nil, minimumRSSI: Double = -127) -> [TrackedPeripheral] {
        peripherals.values.filter { p in
            (category == nil || p.category == category) && p.smoothedRSSI >= minimumRSSI
                && (text.isEmpty || p.displayName.localizedCaseInsensitiveContains(text)
                    || p.serviceNames.contains { $0.localizedCaseInsensitiveContains(text) })
        }.sorted { ($0.smoothedRSSI, $0.id.uuidString) > ($1.smoothedRSSI, $1.id.uuidString) }
    }
}

/// Extrait des « Assigned Numbers » du Bluetooth SIG.
public enum BLEAssignedNumbers {
    public static let services: [String: String] = [
        "1800": "Generic Access", "1801": "Generic Attribute", "180A": "Informations appareil", "180D": "Fréquence cardiaque",
        "180F": "Batterie", "1812": "HID (saisie)", "1814": "Course / marche", "1816": "Vélo : vitesse et cadence",
        "1818": "Vélo : puissance", "181A": "Capteur environnemental", "1826": "Machine de fitness", "1844": "Contrôle du volume",
        "184E": "Flux audio", "FE2C": "Google Fast Pair", "FEAA": "Eddystone", "FEED": "Tile", "FD5A": "Samsung SmartTag",
        "FCB2": "Détection de traceurs (DULT)", "FFF6": "Matter", "FE0F": "Philips Hue",
    ]
    public static let companies: [UInt16: String] = [
        0x0006: "Microsoft", 0x000F: "Broadcom", 0x004C: "Apple", 0x0059: "Nordic Semiconductor", 0x0075: "Samsung",
        0x0087: "Garmin", 0x009E: "Bose", 0x00E0: "Google", 0x012D: "Sony", 0x0157: "Huami (Amazfit)", 0x0171: "Amazon",
        0x02E5: "Espressif", 0x038F: "Xiaomi",
    ]
}
