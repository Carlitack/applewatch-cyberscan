import Foundation

/// Où un scan a été fait : une position GPS, et la direction du nord. Facultatif, et jamais écrit dans un fichier sans l'accord de la personne.
public struct Georeference: Codable, Sendable, Equatable {
    /// Degrés WGS 84. Altitude au-dessus du niveau de la mer, en mètres.
    public var latitude: Double, longitude: Double, altitude: Double?
    /// Rayon d'incertitude du GPS, en mètres. Vide si l'endroit a été posé à la main sur la carte.
    public var accuracy: Double?
    /// Direction de l'axe -z du scan, en degrés depuis le nord vrai, dans le sens des aiguilles. Vide sans boussole sûre.
    public var heading: Double?, headingAccuracy: Double?
    /// Endroit du scan où se trouvait l'iPhone à cette position.
    public var spot: V3
    public init(latitude: Double, longitude: Double, altitude: Double? = nil, accuracy: Double?, heading: Double? = nil, headingAccuracy: Double? = nil, spot: V3 = .zero) {
        self.latitude = latitude; self.longitude = longitude; self.altitude = altitude; self.accuracy = accuracy
        self.heading = heading; self.headingAccuracy = headingAccuracy; self.spot = spot
    }
    /// Suit une surface tournée autour de la verticale, de l'axe x vers l'axe z.
    public func turned(_ angle: Double) -> Georeference {
        var out = self
        let c = cos(angle), s = sin(angle)
        out.spot = V3(spot.x * c - spot.z * s, spot.y, spot.x * s + spot.z * c)
        out.heading = heading.map { Self.wrapped($0 - angle * 180 / .pi) }
        return out
    }
    static func wrapped(_ d: Double) -> Double { let r = d.truncatingRemainder(dividingBy: 360); return r < 0 ? r + 360 : r }

    /// Écart d'un point du scan à la position GPS, en mètres : vers l'est, vers le nord, vers le haut. Sans boussole, -z est pris pour le nord.
    public func offset(of p: V3) -> (east: Double, north: Double, up: Double) {
        let e = p - spot, a = (heading ?? 0) * .pi / 180, ahead = -e.z
        return (e.x * cos(a) + ahead * sin(a), ahead * cos(a) - e.x * sin(a), e.y)
    }
    /// Position d'un point du scan sur la Terre. Exact au millimètre sur quelques centaines de mètres.
    public func position(of p: V3) -> (latitude: Double, longitude: Double, altitude: Double?) {
        let o = offset(of: p), f = latitude * .pi / 180, w = 1 - Ellipsoid.e2 * sin(f) * sin(f), m = Ellipsoid.a * (1 - Ellipsoid.e2) / (w * w.squareRoot()), n = Ellipsoid.a / w.squareRoot()
        return (latitude + o.north / m * 180 / .pi, longitude + o.east / (n * cos(f)) * 180 / .pi, altitude.map { $0 + o.up })
    }
    /// La plus sûre des deux. Une place corrigée à la main l'emporte sur un GPS.
    public static func best(_ a: Georeference?, _ b: Georeference?) -> Georeference? {
        guard let a, let b else { return a ?? b }
        let pair = (a.accuracy ?? 0) <= (b.accuracy ?? 0) ? (a, b) : (b, a), other = pair.1
        var out = pair.0
        if out.heading == nil { out.heading = other.heading; out.headingAccuracy = other.headingAccuracy }
        return out
    }
    /// Le même endroit, repéré par un autre point du scan.
    public func anchored(at p: V3) -> Georeference {
        var out = self
        (out.latitude, out.longitude, out.altitude) = position(of: p)
        out.spot = p
        return out
    }
    /// Cap de l'axe -z du scan, d'après la boussole et ARKit au même instant. Vide si l'iPhone vise le sol ou le plafond.
    /// `rows` : matrice de CoreMotion, repère x au nord vrai et z en haut ; `gravity` : la pesanteur vue par l'iPhone ; `aim` : direction visée, dans le scan.
    public static func heading(rows: (V3, V3, V3), gravity: V3, aim: V3) -> Double? {
        func back(_ v: V3) -> V3 { rows.0 * v.x + rows.1 * v.y + rows.2 * v.z }
        func through(_ v: V3) -> V3 { V3((rows.0 * v).sum(), (rows.1 * v).sum(), (rows.2 * v).sum()) }
        func isDown(_ v: V3) -> Bool { v.z < -0.95 && abs(v.x) < 0.3 && abs(v.y) < 0.3 }
        // La pesanteur dit dans quel sens lire la matrice. L'appareil photo du dos vise à l'opposé de l'écran.
        let lens = V3(0, 0, -1), f: V3
        if isDown(back(gravity)) { f = back(lens) } else if isDown(through(gravity)) { f = through(lens) } else { return nil }
        guard hypot(f.x, f.y) > 0.5, hypot(aim.x, aim.z) > 0.5 else { return nil }
        // Vu du dessus, x pointe au nord et y à l'ouest.
        return wrapped((atan2(-f.y, f.x) - atan2(aim.x, -aim.z)) * 180 / .pi)
    }
    /// Rassemble les caps relevés pendant le scan : chacun dit où est le nord, la plupart s'accordent, quelques-uns se trompent près du métal.
    /// `readings` : direction de l'axe -z, en degrés. Rend le milieu, et l'écart que 7 relevés sur 10 respectent, d'au moins 5 degrés.
    public static func north(_ readings: [Double]) -> (heading: Double, accuracy: Double)? {
        guard readings.count >= 10 else { return nil }
        func gap(_ a: Double, _ b: Double) -> Double { let d = wrapped(a - b); return d > 180 ? d - 360 : d }
        // La direction dont les autres sont en moyenne les plus proches résiste aux relevés faux.
        let tried = stride(from: 0, to: readings.count, by: max(1, readings.count / 200)).map { readings[$0] }
        guard let best = tried.min(by: { a, b in tried.reduce(0) { $0 + abs(gap($1, a)) } < tried.reduce(0) { $0 + abs(gap($1, b)) } }) else { return nil }
        let gaps = readings.map { gap($0, best) }, near = gaps.filter { abs($0) < 20 }, middle = near.reduce(0, +) / Double(max(near.count, 1))
        let spread = gaps.map { abs($0 - middle) }.sorted()[min(gaps.count - 1, gaps.count * 7 / 10)]
        // Les relevés se contredisent : mieux vaut ne rien dire.
        return spread > 30 ? nil : (wrapped(best + middle), max(5, spread))
    }
}

/// WGS 84, et sa projection en mètres que lisent les logiciels de topographie.
enum Ellipsoid {
    static let a = 6_378_137.0, f = 1 / 298.257_223_563, e2 = f * (2 - f)
}

/// Un endroit dans la grille UTM : fuseau, nord ou sud, mètres, et angle entre le nord de la grille et le nord vrai.
public struct GridPoint: Sendable, Equatable {
    public var zone: Int, isNorth: Bool, east: Double, north: Double, convergence: Double
    /// Un écart mesuré vers le nord vrai, compté dans la grille. Les longueurs restent celles du terrain.
    func local(_ o: (east: Double, north: Double, up: Double)) -> (east: Double, north: Double, up: Double) {
        let g = convergence * .pi / 180
        return (o.east * cos(g) - o.north * sin(g), o.north * cos(g) + o.east * sin(g), o.up)
    }
    /// Numéro EPSG du système, 32631 pour la moitié est de la France.
    public var code: Int { (isNorth ? 32_600 : 32_700) + zone }

    /// Séries de Krüger, justes à mieux que le millimètre dans le fuseau.
    public init?(latitude: Double, longitude: Double) {
        guard abs(latitude) <= 84, abs(longitude) <= 180 else { return nil }
        var zone = min(60, Int((longitude + 180) / 6) + 1)
        // Le sud-ouest de la Norvège et le Svalbard ont leur propre découpage.
        if latitude >= 56, latitude < 64, longitude >= 3, longitude < 12 { zone = 32 }
        if latitude >= 72, longitude >= 0, longitude < 42 { zone = longitude < 9 ? 31 : longitude < 21 ? 33 : longitude < 33 ? 35 : 37 }
        let n = Ellipsoid.f / (2 - Ellipsoid.f), n2 = n * n, n3 = n2 * n, e = Ellipsoid.e2.squareRoot()
        let radius = Ellipsoid.a / (1 + n) * (1 + n2 / 4 + n2 * n2 / 64)
        let alpha = [n / 2 - 2 * n2 / 3 + 5 * n3 / 16, 13 * n2 / 48 - 3 * n3 / 5, 61 * n3 / 240]
        let phi = latitude * .pi / 180, l = (longitude - Double(zone * 6 - 183)) * .pi / 180
        let t = sinh(atanh(sin(phi)) - e * atanh(e * sin(phi))), xi = atan2(t, cos(l)), eta = atanh(sin(l) / (1 + t * t).squareRoot())
        var x = eta, y = xi, sigma = 1.0, tau = 0.0
        for j in 0..<3 {
            let k = 2 * Double(j + 1)
            x += alpha[j] * cos(k * xi) * sinh(k * eta); y += alpha[j] * sin(k * xi) * cosh(k * eta)
            sigma += k * alpha[j] * cos(k * xi) * cosh(k * eta); tau += k * alpha[j] * sin(k * xi) * sinh(k * eta)
        }
        let root = (1 + t * t).squareRoot()
        self.zone = zone; isNorth = latitude >= 0
        east = 500_000 + 0.9996 * radius * x; north = 0.9996 * radius * y + (latitude < 0 ? 10_000_000 : 0)
        convergence = atan2(tau * root + sigma * t * tan(l), sigma * root - tau * t * tan(l)) * 180 / .pi
    }
}
