import CyberCore
import Foundation
import SensorKit

/// Photo aérienne pour la montre, où MapKit n'affiche que le plan. Projection Web Mercator (EPSG:3857), unités en mètres projetés.
public struct AerialView: Sendable, Equatable {
    /// Qui fournit la photo. Les deux services sont publics et sans clé.
    public enum Source: Sendable, Equatable, CaseIterable {
        /// France : orthophotos de l'IGN, licence ouverte.
        case ign
        /// Monde : Sentinel-2 sans nuages 2016, environ 10 m par pixel, CC BY 4.0.
        case sentinel

        public var credit: String { switch self { case .ign: "© IGN"; case .sentinel: "Sentinel-2 cloudless, EOX" } }
        var base: String { switch self { case .ign: "https://data.geopf.fr/wms-r/wms"; case .sentinel: "https://tiles.maps.eox.at/wms" } }
        var layer: String { switch self { case .ign: "ORTHOIMAGERY.ORTHOPHOTOS"; case .sentinel: "s2cloudless_3857" } }
    }

    public static let zooms = 5.0...19.5
    private static let radius = 6_378_137.0
    /// Au-delà, la projection n'est plus définie.
    private static let maxLatitude = 85.0

    public var center: GeoPoint
    public private(set) var zoom: Double
    public init(center: GeoPoint, zoom: Double) {
        self.center = center
        self.zoom = min(max(zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
    }

    /// Mètres projetés par point d'écran.
    public var unitsPerPoint: Double { 2 * .pi * Self.radius / 256 / pow(2, zoom) }

    /// Position d'un lieu à l'écran, en points depuis le centre (x vers la droite, y vers le bas).
    public func offset(of p: GeoPoint) -> (x: Double, y: Double) {
        let a = Self.project(center), b = Self.project(p)
        return ((b.x - a.x) / unitsPerPoint, (a.y - b.y) / unitsPerPoint)
    }

    /// La vue après un glissement du doigt : le terrain suit le doigt.
    public func dragged(x: Double, y: Double) -> AerialView {
        let c = Self.project(center)
        return AerialView(center: Self.unproject(x: c.x - x * unitsPerPoint, y: c.y + y * unitsPerPoint), zoom: zoom)
    }

    public func url(_ source: Source, width: Double, height: Double, scale: Double) -> URL {
        let c = Self.project(center), w = width * unitsPerPoint / 2, h = height * unitsPerPoint / 2
        // Au centimètre : assez précis, et aucune notation scientifique dans l'adresse.
        let box = [c.x - w, c.y - h, c.x + w, c.y + h].map { String(format: "%.2f", $0) }.joined(separator: ",")
        var u = URLComponents(string: source.base)!
        u.queryItems = [("SERVICE", "WMS"), ("VERSION", "1.3.0"), ("REQUEST", "GetMap"), ("LAYERS", source.layer), ("STYLES", ""), ("CRS", "EPSG:3857"),
                        ("BBOX", box), ("WIDTH", "\(Int((width * scale).rounded()))"), ("HEIGHT", "\(Int((height * scale).rounded()))"),
                        ("FORMAT", "image/jpeg")].map { URLQueryItem(name: $0.0, value: $0.1) }
        return u.url!
    }

    /// Télécharge la photo : l'IGN d'abord, puis Sentinel-2 là où l'IGN n'a rien.
    public func photo(width: Double, height: Double, scale: Double, http: any HTTPClient) async throws -> (data: Data, source: Source) {
        if let d = try await fetch(.ign, width, height, scale, http) { return (d, .ign) }
        guard let d = try await fetch(.sentinel, width, height, scale, http) else { throw CyberError.unavailable("Aucune photo aérienne ici.") }
        return (d, .sentinel)
    }

    private func fetch(_ s: Source, _ w: Double, _ h: Double, _ scale: Double, _ http: any HTTPClient) async throws -> Data? {
        let d: Data
        do { d = try await http.get(HTTPRequest(url(s, width: w, height: h, scale: scale), maxBytes: 3_000_000)) }
        catch {
            // Annulée, ou dernière source : rien d'autre à essayer.
            if Task.isCancelled || s == .sentinel { throw error }
            return nil
        }
        // Un service WMS signale ses erreurs en XML, avec un statut 200.
        guard d.starts(with: [0xFF, 0xD8]) else { return nil }
        return s == .ign && Self.isBlank(bytes: d.count, pixels: w * h * scale * scale) ? nil : d
    }

    /// Hors de France, l'IGN renvoie une image unie : un JPEG sans détail pèse presque rien.
    static func isBlank(bytes: Int, pixels: Double) -> Bool { Double(bytes) < pixels * 0.03 }

    static func project(_ p: GeoPoint) -> (x: Double, y: Double) {
        let lat = min(max(p.latitude, -maxLatitude), maxLatitude) * .pi / 180
        return (radius * p.longitude * .pi / 180, radius * log(tan(.pi / 4 + lat / 2)))
    }
    static func unproject(x: Double, y: Double) -> GeoPoint {
        let lat = (2 * atan(exp(y / radius)) - .pi / 2) * 180 / .pi
        let lon = (x / radius * 180 / .pi + 180).truncatingRemainder(dividingBy: 360)
        return GeoPoint(latitude: min(max(lat, -maxLatitude), maxLatitude), longitude: (lon < 0 ? lon + 360 : lon) - 180)
    }
}
