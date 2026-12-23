import Foundation

/// Déduit ce qu'est un appareil qui n'annonce pas son nom, d'après le contenu de ses annonces.
/// Toujours une supposition : une annonce peut être imitée.
public enum BLEIdentity {
    /// Messages Apple « Continuity », tels que documentés par la recherche publique (projet furiousMAC/continuity).
    static func appleMessageTypes(_ bytes: [UInt8]) -> Set<UInt8> {
        guard bytes.count >= 4, bytes[0] == 0x4C, bytes[1] == 0 else { return [] }
        var out = Set<UInt8>(), i = 2
        while i + 1 < bytes.count {
            out.insert(bytes[i])
            i += 2 + Int(bytes[i + 1])
        }
        return out
    }

    private static func apple(_ types: Set<UInt8>) -> String {
        if types.contains(0x07) { return "AirPods ou Beats" }
        if types.contains(0x06) { return "Accessoire HomeKit" }
        if types.contains(0x09) { return "Apple TV, HomePod ou AirPlay" }
        if types.contains(0x0B) { return "Apple Watch" }
        if !types.isDisjoint(with: [0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x05, 0x0A]) { return "iPhone, iPad, Mac ou Watch" }
        return "Appareil Apple"
    }

    /// Balise [MS-CDP] : scénario 1, puis type d'appareil sur les 5 bits de poids faible.
    static func microsoft(_ bytes: [UInt8]) -> String {
        guard bytes.count >= 4, bytes[2] == 0x01 else { return "Appareil Microsoft" }
        return switch bytes[3] & 0x1F {
        case 1: "Xbox"; case 6: "iPhone (app Microsoft)"; case 7: "iPad (app Microsoft)"; case 8: "Android (app Microsoft)"
        case 9: "PC Windows de bureau"; case 12: "Appareil Linux"; case 13: "Windows IoT"; case 14: "Surface Hub"
        case 15: "PC portable Windows"; case 16: "Tablette Windows"; default: "PC Windows"
        }
    }

    static func guess(companyID: UInt16?, bytes: [UInt8], appleTypes: Set<UInt8>, isFindMyBeacon: Bool, services: [String]) -> String? {
        let s = Set(services.map(BLEAssignedNumbers.short))
        if s.contains("FD5A") { return "Samsung SmartTag" }
        if !s.isDisjoint(with: ["FEED", "FEEC"]) { return "Balise Tile" }
        if isFindMyBeacon { return "Balise Localiser (type AirTag)" }
        if s.contains("FCB2") { return "Balise de localisation" }
        if !s.isDisjoint(with: ["3081", "3082", "3083"]) { return "Flipper Zero" }
        let brand = companyID.flatMap { BLEAssignedNumbers.company($0) }
            ?? s.lazy.compactMap { UInt16($0, radix: 16) }.compactMap { BLERegistry.members[$0] }.min()
        let kind: String? =
            s.contains("180D") ? "Capteur cardiaque" : s.contains("1812") ? "Clavier, souris ou manette"
            : s.contains("1826") ? "Machine de fitness" : !s.isDisjoint(with: ["1816", "1818"]) ? "Capteur vélo"
            : s.contains("FFF6") ? "Objet connecté Matter" : s.contains("FE0F") ? "Éclairage Philips Hue"
            : s.contains("181A") ? "Capteur d'ambiance" : !s.isDisjoint(with: ["184E", "1844"]) ? "Appareil audio" : nil
        if companyID == 0x004C { return kind ?? apple(appleTypes) }
        if let kind { return brand.map { "\(kind) \($0)" } ?? kind }
        if companyID == 0x0006 { return microsoft(bytes) }
        if s.contains("FE2C") { return "Écouteurs ou accessoire Android" + (companyID == nil ? "" : brand.map { " (\($0))" } ?? "") }
        if s.contains("FEAA") { return "Balise Eddystone ou Android" }
        return brand.map { "Appareil \($0)" }
    }
}

/// Relevé partageable du radar : assez pour améliorer l'identification, sans nom, identifiant ni date.
public struct RadarSample: Codable, Sendable, Equatable {
    public let company: String?
    public let announcementTypes: [String]
    /// Six premiers octets au plus : le format, pas les données tournantes ou chiffrées qui suivent.
    public let formatBytes: String
    public let dataLength: Int
    public let services: [String]
    public let rssi: Int
    public let announcesName: Bool
    public let shownAs: String

    public init(_ p: TrackedPeripheral) {
        func hex<S: Sequence>(_ b: S) -> String where S.Element == UInt8 { b.map { String(format: "%02X", $0) }.joined() }
        company = p.companyID.map { String(format: "0x%04X", $0) }
        announcementTypes = p.appleTypes.sorted().map { hex([$0]) }
        formatBytes = hex(p.manufacturer.prefix(6))
        dataLength = p.manufacturer.count
        // Un identifiant long peut être propre à un seul appareil : seule sa présence est signalée.
        services = p.services.map { let s = BLEAssignedNumbers.short($0); return s.count == 4 ? s : "128 bits" }
        rssi = Int(p.smoothedRSSI)
        announcesName = p.name != nil
        shownAs = p.guess ?? "Sans nom"
    }
}
