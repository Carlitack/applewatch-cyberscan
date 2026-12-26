import CyberCore
import Foundation
import SensorKit

/// Lieu à visiter, décrit par Wikipédia.
public struct Discovery: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case museum, castle, sacred, monument, nature, culture, sport
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .museum: "Musées"; case .castle: "Châteaux"; case .sacred: "Églises et temples"; case .monument: "Monuments"
            case .nature: "Nature"; case .culture: "Spectacles"; case .sport: "Sport"
            }
        }
        public var symbol: String {
            switch self {
            case .museum: "building.columns.fill"; case .castle: "crown.fill"; case .sacred: "bell.fill"; case .monument: "camera.fill"
            case .nature: "leaf.fill"; case .culture: "theatermasks.fill"; case .sport: "sportscourt.fill"
            }
        }
        private static let words: [(Kind, [String])] = [
            (.museum, ["musee", "museum", "art contemporain", "galerie d'art"]),
            (.castle, ["chateau", "forteresse", "citadelle", "fort", "manoir", "donjon"]),
            (.sacred, ["eglise", "cathedrale", "basilique", "abbaye", "chapelle", "couvent", "monastere", "temple", "mosquee", "synagogue", "prieure", "cloitre", "ensemble conventuel"]),
            (.culture, ["theatre", "opera", "salle de spectacle", "salle de concert", "cinema"]),
            (.sport, ["stade", "arena", "hippodrome", "velodrome", "circuit"]),
            (.nature, ["parc", "jardin", "lac", "cascade", "grotte", "plage", "montagne", "sommet", "foret", "gouffre", "gorges", "ile", "reserve naturelle", "zoo", "aquarium", "dune", "falaise", "canal"]),
            (.monument, ["monument", "palais", "pont", "place", "tour", "statue", "fontaine", "rempart", "phare", "moulin", "hotel particulier", "cimetiere", "arc de triomphe", "site archeologique", "vestige", "ruines", "amphitheatre", "arenes", "halle", "edifice", "batiment", "viaduc", "aqueduc", "memorial", "bibliotheque", "villa", "port", "mairie", "beffroi"]),
        ]
        /// Une page dont la description commence ainsi n'est pas un lieu à visiter.
        private static let excluded = ["commune", "ancienne commune", "canton", "ancien canton", "arrondissement", "unite urbaine", "aire urbaine", "gare", "station",
                                       "departement", "ancien departement", "region", "bataille", "episode", "intercommunalite", "communaute", "quartier administratif", "ligne",
                                       "institution", "academie", "ministere", "organisation", "etablissement humain", "ville", "capitale", "circonscription", "aeroport", "explosion", "service"]

        /// nil quand rien n'indique un lieu à visiter. La description, plus fiable, passe avant le titre.
        static func classify(title: String, description: String?) -> Kind? {
            func normal(_ s: String) -> String {
                " " + s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")).lowercased().replacingOccurrences(of: "’", with: "'")
                    .map { $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : " " }.joined() + " "
            }
            let d = normal(description ?? ""), t = normal(title)
            if excluded.contains(where: { d.hasPrefix(" \($0) ") || d.hasPrefix(" \($0)s ") }) || t.hasPrefix(" gare ") || t.contains(" metro de ") { return nil }
            for text in [d, t] {
                // Le premier mot reconnu l'emporte : « musée installé dans un château » est un musée.
                let hits = words.flatMap { kind, list in list.compactMap { w -> (String.Index, Kind)? in
                    (text.range(of: " \(w) ") ?? text.range(of: " \(w)s ")).map { ($0.lowerBound, kind) }
                } }
                if let first = hits.min(by: { $0.0 < $1.0 }) { return first.1 }
            }
            return nil
        }
    }
    public let id: Int, title: String, detail: String?, kind: Kind, point: GeoPoint, image: URL?, page: URL
}

/// Interroge Wikipédia en français. Seule une position arrondie à une centaine de mètres est transmise.
public struct DiscoveryService: Sendable {
    private let http: any HTTPClient
    public init(http: any HTTPClient) { self.http = http }
    private static let host = "fr.wikipedia.org"

    /// Lieux autour d'un point, les plus cités par les autres articles d'abord.
    public func around(_ center: GeoPoint, radius: Double) async throws -> [Discovery] {
        var found: [Discovery] = [], offset = 0
        // Hors des grandes villes, la première page ne contient presque que des communes.
        for _ in 0..<3 {
            let (page, next) = try Self.parse(try await http.get(HTTPRequest(Self.searchURL(center, radius: radius, offset: offset))))
            found += page
            guard found.count < 25, let next else { break }
            offset = next
        }
        var seen = Set<Int>()
        return found.filter { seen.insert($0.id).inserted }
    }

    public func summary(of id: Int) async throws -> String? {
        struct R: Decodable { struct Q: Decodable { struct P: Decodable { let extract: String? }; let pages: [P] }; let query: Q? }
        let url = Self.url(["prop": "extracts", "exintro": "1", "explaintext": "1", "exsentences": "4", "pageids": String(id)])
        let r = try Self.decode(R.self, try await http.get(HTTPRequest(url)))
        return r.query?.pages.first?.extract.flatMap { $0.isEmpty ? nil : $0 }
    }

    static func searchURL(_ c: GeoPoint, radius: Double, offset: Int) -> URL {
        func f(_ v: Double) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), v) }
        let km = min(10, max(1, Int((radius / 1000).rounded(.up))))
        return url(["generator": "search", "gsrsearch": "nearcoord:\(km)km,\(f(c.latitude)),\(f(c.longitude))", "gsrlimit": "50", "gsroffset": String(offset),
                    "gsrsort": "incoming_links_desc", "gsrnamespace": "0", "prop": "coordinates|pageimages|description|info", "inprop": "url",
                    "colimit": "max", "pilimit": "max", "piprop": "thumbnail", "pithumbsize": "480"])
    }
    private static func url(_ q: [String: String]) -> URL {
        var c = URLComponents()
        c.scheme = "https"; c.host = host; c.path = "/w/api.php"
        c.queryItems = (["action": "query", "format": "json", "formatversion": "2"].merging(q) { $1 }).sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }
    private static func decode<T: Decodable>(_ t: T.Type, _ d: Data) throws -> T {
        do { return try JSONDecoder().decode(t, from: d) } catch { throw CyberError.malformedResponse("Wikipédia") }
    }

    static func parse(_ data: Data) throws -> ([Discovery], next: Int?) {
        struct Response: Decodable {
            struct Query: Decodable { let pages: [Page] }
            struct Page: Decodable {
                struct Coordinate: Decodable { let lat: Double, lon: Double }
                struct Thumb: Decodable { let source: String }
                let pageid: Int, title: String, index: Int?, coordinates: [Coordinate]?, thumbnail: Thumb?, description: String?, fullurl: String?
            }
            struct Next: Decodable { let gsroffset: Int? }
            struct Failure: Decodable { let info: String? }
            let query: Query?, `continue`: Next?, error: Failure?
        }
        let r = try decode(Response.self, data)
        if let e = r.error { throw CyberError.unavailable("Wikipédia : \(String((e.info ?? "erreur").prefix(150)))") }
        let list = (r.query?.pages ?? []).sorted { ($0.index ?? .max) < ($1.index ?? .max) }.compactMap { p -> Discovery? in
            guard let c = p.coordinates?.first, (-90...90).contains(c.lat), (-180...180).contains(c.lon),
                  let kind = Discovery.Kind.classify(title: p.title, description: p.description),
                  let page = p.fullurl.flatMap(URL.init(string:)), page.scheme == "https", page.host == host else { return nil }
            let image = p.thumbnail.flatMap { URL(string: $0.source) }.flatMap { $0.scheme == "https" && ($0.host ?? "").hasSuffix(".wikimedia.org") ? $0 : nil }
            return Discovery(id: p.pageid, title: p.title, detail: p.description, kind: kind, point: GeoPoint(latitude: c.lat, longitude: c.lon), image: image, page: page)
        }
        return (list, r.continue?.gsroffset)
    }
}
