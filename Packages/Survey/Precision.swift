import Foundation

/// Ce que les points du LiDAR ont appris sur les murs d'un plan, et à quel point c'est sûr.
public struct Precision: Codable, Sendable, Equatable {
    public struct Wall: Codable, Sendable, Equatable {
        public var id: UUID
        /// Point du mur autour duquel l'angle est compté.
        public var pivot: V2
        /// Images qui ont vu ce mur. Zéro : il est resté là où le scan d'Apple l'a mis.
        public var views: Int
        /// Écart avec une autre grande surface parallèle, comme un placard ou un renfoncement. Le mur retenu est peut-être le mauvais.
        public var rival: Double?
        public init(id: UUID, pivot: V2, views: Int, rival: Double? = nil) { self.id = id; self.pivot = pivot; self.views = views; self.rival = rival }
        /// Écart type supplémentaire dû à ce doute.
        var doubt: Double { (rival ?? 0) / 2.5 }
    }
    public var walls: [Wall]
    /// Covariance des (angle, décalage) de chaque mur, dans l'ordre de `walls`. Le décalage est compté vers la gauche du mur, du début vers la fin.
    public var covariance: [Double]
    /// Plus grande correction du trajet, en mètres.
    public var drift: Double
    public var frames: Int
    /// Écart type de chaque hauteur sous plafond mesurée.
    public var heights: [UUID: Double]
}

/// Erreur d'échelle d'un iPhone : ses longueurs sont à multiplier par 1 + scale.
public struct Bias: Codable, Sendable, Equatable {
    public var scale: Double, sigma: Double
    public init(scale: Double, sigma: Double) { self.scale = scale; self.sigma = sigma }
    /// Avant toute vérification. Les essais publiés et ceux d'ARKitScenes donnent des écarts de 0 à 2 %.
    public static let unknown = Bias(scale: 0, sigma: 0.008)

    /// Ce que des bâtiments déjà vérifiés disent du suivant. D'un scan à l'autre, l'échelle d'un même appareil varie encore d'environ 0,4 %.
    public static func learned(_ known: [Bias]) -> Bias {
        let w = known.reduce(0) { $0 + 1 / ($1.sigma * $1.sigma + spread * spread) }
        guard w > 0 else { return unknown }
        let mean = known.reduce(0) { $0 + $1.scale / ($1.sigma * $1.sigma + spread * spread) } / w
        return Bias(scale: mean, sigma: (spread * spread + 1 / w).squareRoot())
    }
    static let spread = 0.004
}

/// Mise à jour d'inconnues déjà estimées par quelques mesures plus sûres.
enum Update {
    /// `jacobian` : une ligne par mesure. `gap` : mesure moins estimation. Rend la correction et la covariance qui reste.
    static func apply(_ covariance: [Double], jacobian j: [[Double]], gap: [Double], sigma: [Double]) -> (step: [Double], covariance: [Double])? {
        let n = Int(Double(covariance.count).squareRoot().rounded()), m = j.count
        guard m > 0 else { return ([Double](repeating: 0, count: n), covariance) }
        let pj = j.map { row in (0..<n).map { r in (0..<n).reduce(0) { $0 + covariance[r * n + $1] * row[$1] } } }
        var s = [Double](repeating: 0, count: m * m)
        for a in 0..<m { for b in 0..<m { s[a * m + b] = zip(j[a], pj[b]).reduce(a == b ? sigma[a] * sigma[a] : 0) { $0 + $1.0 * $1.1 } } }
        guard let i = Dense.inverse(s, m) else { return nil }
        let w = (0..<m).map { a in (0..<m).reduce(0) { $0 + i[a * m + $1] * gap[$1] } }
        var out = covariance
        for r in 0..<n { for c in 0..<n { for a in 0..<m { for b in 0..<m { out[r * n + c] -= pj[a][r] * i[a * m + b] * pj[b][c] } } } }
        return ((0..<n).map { r in (0..<m).reduce(0) { $0 + pj[$1][r] * w[$1] } }, out)
    }
    /// Une vraie mesure très loin de l'estimation dénonce ses propres murs (mauvaise surface retenue), pas l'échelle de tout le plan :
    /// leurs décalages sont rendus plus libres, jusqu'à ce que l'écart redevienne plausible. `offsets` : inconnues de décalage.
    static func loosened(_ covariance: [Double], jacobian j: [[Double]], gap: [Double], sigma: [Double], offsets: [Int]) -> [Double] {
        var out = covariance
        let n = j.first?.count ?? 0
        for k in j.indices {
            let own = offsets.reduce(0) { $0 + j[k][$1] * j[k][$1] }, extra = gap[k] * gap[k] / 2.25 - variance(covariance, j[k]) - sigma[k] * sigma[k]
            guard own > 1e-9, extra > 0 else { continue }
            for i in offsets where j[k][i] != 0 { out[i * n + i] = max(out[i * n + i], covariance[i * n + i] + extra / own) }
        }
        return out
    }
    static func variance(_ covariance: [Double], _ row: [Double]) -> Double {
        let n = row.count
        return max(0, (0..<n).reduce(0) { a, r in row[r] == 0 ? a : a + row[r] * (0..<n).reduce(0) { $0 + covariance[r * n + $1] * row[$1] } })
    }
}
