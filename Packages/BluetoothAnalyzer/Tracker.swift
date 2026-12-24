import CyberCore
import Foundation

public struct BLEAdvertisement: Sendable, Equatable {
    public var id: UUID
    public var name: String?
    public var rssi: Int
    public var serviceUUIDs: [String]
    /// Identifiant d'entreprise Bluetooth SIG extrait des données constructeur.
    public var companyID: UInt16?
    public var manufacturer: [UInt8]
    /// Balise du réseau « Localiser » séparée de son propriétaire, d'après le format de l'annonce.
    public var isFindMyBeacon: Bool
    public var isConnectable: Bool
    public var isConnected: Bool
    public var date: Date

    public init(id: UUID, name: String?, rssi: Int, serviceUUIDs: [String] = [], manufacturerData: Data? = nil,
                isConnectable: Bool = false, isConnected: Bool = false, date: Date) {
        self.id = id; self.name = name; self.rssi = rssi; self.serviceUUIDs = serviceUUIDs
        // Les deux premiers octets sont l'identifiant d'entreprise, petit-boutiste.
        companyID = manufacturerData.flatMap { $0.count >= 2 ? UInt16($0[$0.startIndex]) | UInt16($0[$0.startIndex + 1]) << 8 : nil }
        manufacturer = manufacturerData.map { Array($0.prefix(40)) } ?? []
        // Apple (0x004C), type 0x12, longueur 0x19 : format décrit par la recherche publique, pas par Apple.
        isFindMyBeacon = manufacturerData.map { Array($0.prefix(4)) == [0x4C, 0x00, 0x12, 0x19] } ?? false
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
    public var isFindMyBeacon = false
    public var manufacturer: [UInt8] = []
    public var appleTypes: Set<UInt8> = []
    /// Nom donné par l'utilisateur, prioritaire.
    public var nickname: String?
    public var isConnectable: Bool
    public var isConnected: Bool
    public var firstSeen: Date
    public var lastSeen: Date
    public var smoothedRSSI: Double
    public var history: [SignalSample]

    public var company: String? { companyID.flatMap(BLEAssignedNumbers.company) }
    public var serviceNames: [String] { services.map(BLEAssignedNumbers.service) }
    public var category: BLECategory { isFindMyBeacon ? .tracker : BLECategory(services: services) }
    /// Appareil à regarder de plus près. Une annonce s'imite facilement : c'est un indice, pas une preuve.
    public var notice: String? {
        switch category {
        // Un surnom vaut reconnaissance : la balise est connue de l'utilisateur.
        case .tracker where nickname != nil: nil
        case .tracker where isPersistent: "Balise supposée, captée depuis \(Int(presence / 60)) min. Si vous vous êtes déplacé et qu'elle n'est pas à vous, cherchez-la avec « Localiser »."
        case .tracker: "Balise de localisation (supposée). Si elle est à vous, donnez-lui un nom pour ne plus être averti."
        case .hackingTool: "S'annonce comme un Flipper Zero (supposé). Sa présence ne prouve aucune attaque."
        default: nil
        }
    }
    /// Attention à porter, d'après l'annonce seule. Le Bluetooth ne révèle aucune vulnérabilité.
    public var attention: Severity { isPersistent ? .high : notice != nil ? .medium : .low }
    /// Temps entre la première et la dernière annonce. Sans position : une balise immobile près de vous dure aussi.
    public var presence: TimeInterval { lastSeen.timeIntervalSince(firstSeen) }
    public var isPersistent: Bool { category == .tracker && nickname == nil && presence >= 600 }
    /// Annonce reçue depuis moins de 30 secondes.
    public func isRecent(at date: Date) -> Bool { date.timeIntervalSince(lastSeen) < 30 }
    /// Nature déduite des annonces quand aucun nom n'est émis.
    public var guess: String? {
        BLEIdentity.guess(companyID: companyID, bytes: manufacturer, appleTypes: appleTypes, isFindMyBeacon: isFindMyBeacon, services: services)
    }
    public var displayName: String { nickname ?? name ?? guess ?? "Sans nom" }
    public var isIdentified: Bool { nickname != nil || name != nil || guess != nil }
    /// Vrai si le nom affiché est une déduction, pas une déclaration.
    public var isNameGuessed: Bool { nickname == nil && name == nil && guess != nil }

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
    case wearable, input, audio, home, tracker, hackingTool, unknown
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .wearable: "Santé / montre"; case .input: "Saisie"; case .audio: "Audio"
        case .home: "Maison"; case .tracker: "Balise"; case .hackingTool: "Flipper Zero"; case .unknown: "Non déterminé"
        }
    }
    init(services: [String]) {
        let s = Set(services.map(BLEAssignedNumbers.short))
        self = if !s.isDisjoint(with: ["180D", "1816", "1818", "1826", "1814"]) { .wearable }
        else if s.contains("1812") { .input }
        else if !s.isDisjoint(with: ["184E", "1844", "FE2C"]) { .audio }
        else if !s.isDisjoint(with: ["FD5A", "FEED", "FEEC", "FEAA", "FCB2"]) { .tracker }
        // Projet home-of-flippers : 3081 noir, 3082 blanc, 3083 transparent.
        else if !s.isDisjoint(with: ["3081", "3082", "3083"]) { .hackingTool }
        else if !s.isDisjoint(with: ["FFF6", "FE0F"]) { .home }
        else { .unknown }
    }
}

public struct BLETracker: Sendable {
    public private(set) var peripherals: [UUID: TrackedPeripheral] = [:]
    private let historyLimit: Int
    private let smoothing = 0.3
    private var nicknames: [UUID: String]
    public init(historyLimit: Int = 120, nicknames: [UUID: String] = [:], firstSeen: [UUID: Date] = [:]) {
        self.historyLimit = historyLimit; self.nicknames = nicknames; earlier = firstSeen
    }
    /// Premières détections des écoutes précédentes.
    private let earlier: [UUID: Date]

    public mutating func setNickname(_ name: String?, for id: UUID) {
        nicknames[id] = name
        peripherals[id]?.nickname = name
    }
    /// Nom obtenu lors d'une connexion acceptée par l'utilisateur.
    public mutating func setName(_ name: String, for id: UUID) { peripherals[id]?.name = name }

    /// Renvoie true si le périphérique est vu pour la première fois dans cette session.
    @discardableResult
    public mutating func ingest(_ ad: BLEAdvertisement) -> Bool {
        // 127 = RSSI indisponible (documentation CoreBluetooth).
        let valid = ad.rssi != 127 && ad.rssi < 0
        guard var p = peripherals[ad.id] else {
            guard valid || ad.isConnected else { return false }
            peripherals[ad.id] = TrackedPeripheral(
                id: ad.id, name: ad.name, services: ad.serviceUUIDs, companyID: ad.companyID,
                isFindMyBeacon: ad.isFindMyBeacon, manufacturer: ad.manufacturer, appleTypes: BLEIdentity.appleMessageTypes(ad.manufacturer),
                nickname: nicknames[ad.id], isConnectable: ad.isConnectable, isConnected: ad.isConnected, firstSeen: min(earlier[ad.id] ?? ad.date, ad.date), lastSeen: ad.date, smoothedRSSI: valid ? Double(ad.rssi) : -100,
                history: valid ? [SignalSample(date: ad.date, rssi: ad.rssi)] : [])
            return true
        }
        p.name = ad.name ?? p.name
        p.services = Array(Set(p.services).union(ad.serviceUUIDs)).sorted()
        p.companyID = ad.companyID ?? p.companyID
        if !ad.manufacturer.isEmpty { p.manufacturer = ad.manufacturer }
        p.appleTypes.formUnion(BLEIdentity.appleMessageTypes(ad.manufacturer))
        p.isFindMyBeacon = ad.isFindMyBeacon || p.isFindMyBeacon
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
    /// « 0000180D-0000-1000-8000-00805F9B34FB » et « 180d » désignent le même service.
    public static func short(_ uuid: String) -> String {
        let u = uuid.uppercased()
        return u.count == 36 && u.hasPrefix("0000") && u.hasSuffix("-0000-1000-8000-00805F9B34FB") ? String(u.dropFirst(4).prefix(4)) : u
    }
    public static func company(_ id: UInt16) -> String? { companies[id] ?? BLERegistry.companies[id] }
    public static func service(_ uuid: String) -> String {
        let s = short(uuid)
        return services[s] ?? UInt16(s, radix: 16).flatMap { BLERegistry.members[$0] }.map { "\($0) (\(s))" } ?? s
    }
    public static let services: [String: String] = [
        "1800": "Generic Access", "1801": "Generic Attribute", "180A": "Informations appareil", "180D": "Fréquence cardiaque",
        "180F": "Batterie", "1812": "HID (saisie)", "1814": "Course / marche", "1816": "Vélo : vitesse et cadence",
        "1818": "Vélo : puissance", "181A": "Capteur environnemental", "1826": "Machine de fitness", "1844": "Contrôle du volume",
        "184E": "Flux audio", "FE2C": "Google Fast Pair", "FEAA": "Eddystone", "FEED": "Tile", "FEEC": "Tile", "3081": "Flipper Zero noir", "3082": "Flipper Zero blanc", "3083": "Flipper Zero transparent", "FD5A": "Samsung SmartTag",
        "FCB2": "Détection de traceurs (DULT)", "FFF6": "Matter", "FE0F": "Philips Hue",
    ]
    public static let companies: [UInt16: String] = [
        0x0006: "Microsoft", 0x000F: "Broadcom", 0x004C: "Apple", 0x0059: "Nordic Semiconductor", 0x0075: "Samsung",
        0x0087: "Garmin", 0x009E: "Bose", 0x00E0: "Google", 0x012D: "Sony", 0x0157: "Huami (Amazfit)", 0x0171: "Amazon",
        0x02E5: "Espressif", 0x038F: "Xiaomi",
    ]
}
