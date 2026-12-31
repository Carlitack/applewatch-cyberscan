import CyberCore
import Foundation

/// Actions que la montre peut demander. Volontairement fermé.
public enum WatchAction: Codable, Sendable, Equatable {
    case refresh
    /// Télécommande du scan et du mètre : un geste immédiat, sans effet si l'écran n'est pas ouvert sur l'iPhone.
    case survey(SurveyCommand)
    /// Note à poser à l'endroit retenu par `mark`.
    case note(SurveyNote)
}

public enum MessagePayload: Codable, Sendable, Equatable {
    case action(WatchAction)
    case snapshot(PhoneSnapshot)
    case survey(SurveyStatus)
    case failure(String)
}

public struct WatchMessage: Codable, Sendable, Equatable, Identifiable {
    /// 3 : consignes senties au poignet, notes dictées, écrans ouverts depuis la montre.
    public static let currentVersion = 3
    public let version: Int
    public let id: UUID
    public let date: Date
    public let payload: MessagePayload

    public init(id: UUID = UUID(), date: Date = Date(), _ payload: MessagePayload) {
        version = Self.currentVersion
        self.id = id; self.date = date; self.payload = payload
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }
    public init(decoding data: Data) throws {
        struct Header: Decodable { let version: Int }
        guard let h = try? JSONDecoder().decode(Header.self, from: data) else { throw CyberError.malformedResponse("l'appareil jumelé") }
        guard h.version == Self.currentVersion else { throw CyberError.unavailable("Versions iPhone et Watch incompatibles : mettez les deux apps à jour.") }
        self = try JSONDecoder().decode(Self.self, from: data)
    }
}

/// Instantané envoyé à la montre. Listes tronquées : l'applicationContext doit rester petit.
public struct PhoneSnapshot: Codable, Sendable, Equatable {
    /// Point de la carte. Icône et couleur en texte : une montre pas encore à jour garde le reste de l'instantané.
    public struct PlaceItem: Codable, Sendable, Hashable, Identifiable {
        public var id: UUID, name: String, latitude: Double, longitude: Double, icon: String, tint: String
        public init(id: UUID, name: String, latitude: Double, longitude: Double, icon: String, tint: String) {
            self.id = id; self.name = name; self.latitude = latitude; self.longitude = longitude; self.icon = icon; self.tint = tint
        }
    }
    /// Plan gardé sur l'iPhone, en une ligne. Aucune géométrie : la montre le montre, elle ne le dessine pas.
    public struct PlanItem: Codable, Sendable, Hashable, Identifiable {
        public var id: UUID, name: String, detail: String
        public init(id: UUID, name: String, detail: String) { self.id = id; self.name = name; self.detail = detail }
    }
    public static let placeLimit = 60
    public static let planLimit = 20

    public var date = Date.distantPast
    public var places: [PlaceItem] = []
    public var plans: [PlanItem] = []
    /// Destination choisie sur l'iPhone.
    public var destination: PlaceItem?
    public init() {}
    /// Une liste absente (instantané d'une autre version) ne fait pas perdre le reste.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(Date.self, forKey: .date)
        places = try c.decodeIfPresent([PlaceItem].self, forKey: .places) ?? []
        plans = try c.decodeIfPresent([PlanItem].self, forKey: .plans) ?? []
        destination = try c.decodeIfPresent(PlaceItem.self, forKey: .destination)
    }

    public func trimmed() -> PhoneSnapshot {
        func cut(_ s: String) -> String { s.count > 120 ? String(s.prefix(119)) + "…" : s }
        var s = self
        s.places = places.prefix(Self.placeLimit).map { var p = $0; p.name = cut(p.name); return p }
        s.plans = plans.prefix(Self.planLimit).map { PlanItem(id: $0.id, name: cut($0.name), detail: cut($0.detail)) }
        s.destination?.name = cut(destination?.name ?? "")
        return s
    }
}
