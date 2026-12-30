import Foundation
import SensorKit

/// Point enregistré par l'utilisateur. Reste sur l'iPhone et la montre jumelée.
public struct Place: Codable, Sendable, Hashable, Identifiable {
    public enum Icon: String, Codable, Sendable, CaseIterable, Identifiable {
        case pin, star, heart, home, car, food, view, bed, work, warning
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .pin: "Repère"; case .star: "Favori"; case .heart: "Coup de cœur"; case .home: "Maison"; case .car: "Voiture"
            case .food: "Restaurant"; case .view: "Point de vue"; case .bed: "Hébergement"; case .work: "Travail"; case .warning: "Attention"
            }
        }
        public var symbol: String {
            switch self {
            case .pin: "mappin"; case .star: "star.fill"; case .heart: "heart.fill"; case .home: "house.fill"; case .car: "car.fill"
            case .food: "fork.knife"; case .view: "binoculars.fill"; case .bed: "bed.double.fill"; case .work: "briefcase.fill"; case .warning: "exclamationmark.triangle.fill"
            }
        }
    }
    public enum Tint: String, Codable, Sendable, CaseIterable, Identifiable {
        case green, blue, purple, yellow, orange, red
        public var id: String { rawValue }
        public var title: String {
            switch self { case .green: "Vert"; case .blue: "Bleu"; case .purple: "Violet"; case .yellow: "Jaune"; case .orange: "Orange"; case .red: "Rouge" }
        }
    }
    public var id: UUID, name: String, note: String, latitude: Double, longitude: Double, icon: Icon, tint: Tint, createdAt: Date
    public init(id: UUID = UUID(), name: String, note: String = "", point: GeoPoint, icon: Icon = .pin, tint: Tint = .green, createdAt: Date = Date()) {
        self.id = id; self.name = name; self.note = note; latitude = point.latitude; longitude = point.longitude
        self.icon = icon; self.tint = tint; self.createdAt = createdAt
    }
    public var point: GeoPoint {
        get { GeoPoint(latitude: latitude, longitude: longitude) }
        set { latitude = newValue.latitude; longitude = newValue.longitude }
    }
}

/// Trajet enregistré pendant un déplacement.
public struct Track: Codable, Sendable, Equatable, Identifiable {
    public struct Fix: Codable, Sendable, Equatable {
        public let latitude: Double, longitude: Double, altitude: Double?, date: Date
        public var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
    }
    public let id: UUID
    public var name: String
    public private(set) var fixes: [Fix] = []
    public private(set) var distance = 0.0
    /// Rang du premier relevé après chaque pause. Optionnels : absents des trajets déjà enregistrés.
    public private(set) var breaks: [Int]?
    /// Durée hors pauses, connue des sorties de la montre.
    public private(set) var active: TimeInterval?
    public init(id: UUID = UUID(), name: String) { self.id = id; self.name = name }

    /// Ignore les relevés imprécis et le tremblement du GPS à l'arrêt, qui gonfleraient la distance.
    @discardableResult
    public mutating func add(_ p: GeoPoint, altitude: Double?, accuracy: Double, at date: Date) -> Bool {
        guard (0...30).contains(accuracy) else { return false }
        if let last = fixes.last {
            guard date > last.date else { return false }
            // Le chemin fait pendant une pause ne compte pas.
            if breaks?.last != fixes.count {
                let d = last.point.distance(to: p)
                guard d >= max(5, accuracy / 2) else { return false }
                distance += d
            }
        }
        fixes.append(Fix(latitude: p.latitude, longitude: p.longitude, altitude: altitude, date: date))
        return true
    }
    /// Coupe le tracé : le prochain relevé ouvrira un nouveau tronçon.
    mutating func interrupt() { if !fixes.isEmpty, breaks?.last != fixes.count { breaks = (breaks ?? []) + [fixes.count] } }
    mutating func close(active: TimeInterval) { self.active = active }
    public var duration: TimeInterval { fixes.first.flatMap { a in fixes.last.map { $0.date.timeIntervalSince(a.date) } } ?? 0 }
}

/// Lieux et trajets, dans un fichier unique. Un fichier illisible n'est jamais remplacé.
public struct Atlas: Codable, Sendable, Equatable {
    public var places: [Place] = []
    public var tracks: [Track] = []
    public init() {}

    public static func load(from url: URL) throws -> Atlas {
        guard FileManager.default.fileExists(atPath: url.path) else { return Atlas() }
        return try JSONDecoder().decode(Atlas.self, from: Data(contentsOf: url))
    }
    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        // La montre peut réveiller l'app pendant que l'iPhone est verrouillé.
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        #endif
    }
}

/// Format d'échange GPX 1.1, lu par la plupart des apps de carte et de randonnée.
public enum GPX {
    public static func export(places: [Place] = [], tracks: [Track] = []) -> Data {
        let iso = ISO8601DateFormatter()
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"CYBER WATCH\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
        for p in places {
            x += "<wpt lat=\"\(p.latitude)\" lon=\"\(p.longitude)\"><time>\(iso.string(from: p.createdAt))</time><name>\(escape(p.name))</name>"
            if !p.note.isEmpty { x += "<desc>\(escape(p.note))</desc>" }
            x += "</wpt>\n"
        }
        for t in tracks {
            x += "<trk><name>\(escape(t.name))</name>"
            for s in t.segments {
                x += "<trkseg>\n"
                for f in s {
                    x += "<trkpt lat=\"\(f.latitude)\" lon=\"\(f.longitude)\">" + (f.altitude.map { "<ele>\($0)</ele>" } ?? "") + "<time>\(iso.string(from: f.date))</time></trkpt>\n"
                }
                x += "</trkseg>"
            }
            x += "</trk>\n"
        }
        return Data((x + "</gpx>\n").utf8)
    }
    /// XML 1.0 interdit les caractères de contrôle, même échappés.
    static func escape(_ s: String) -> String {
        String(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" })
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
