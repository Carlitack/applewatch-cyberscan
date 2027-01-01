import Foundation

// Calculs des instruments de l'iPhone, sans framework Apple : testables partout.

extension LevelMath {
    /// iPhone tenu debout : rotation de l'écran autour de l'axe de visée, en degrés. 0 quand il est droit, positif penché vers la droite.
    public static func roll(gx: Double, gy: Double) -> Double { atan2(gx, -gy) * 180 / .pi }
    /// Écart à la verticale ou à l'horizontale la plus proche, entre -45 et 45 : l'iPhone se pose sur n'importe quelle tranche.
    public static func offSquare(_ degrees: Double) -> Double { degrees - (degrees / 90).rounded() * 90 }
    /// Hauteur de la visée de la caméra, en degrés au-dessus de l'horizon.
    public static func elevation(gz: Double) -> Double { asin(max(-1, min(1, gz))) * 180 / .pi }
    /// Pente en pour cent. 45° font 100 %. Nil près de la verticale, où elle n'a plus de sens.
    public static func percent(degrees: Double) -> Double? { abs(degrees) < 85 ? tan(degrees * .pi / 180) * 100 : nil }
    /// Angle entre deux directions de la gravité : la surface mesurée, et celle prise pour zéro.
    public static func angle(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let l = ((a * a).sum() * (b * b).sum()).squareRoot()
        return l > 1e-9 ? acos(max(-1, min(1, (a * b).sum() / l))) * 180 / .pi : 0
    }
}

/// Recherche de fer et d'acier : suit l'écart au champ ambiant, et note chaque pièce quand on vient de la dépasser.
public struct MetalScan: Sendable {
    public private(set) var field = 0.0, baseline = 0.0, highest = 0.0
    /// Écarts récents, pour la courbe.
    public private(set) var trace: [Double] = []
    public private(set) var isReady = false
    private var warmup: [Double] = []
    private var ambient: EMA
    private var run = 0.0
    private let rate: Double
    /// Écart à partir duquel quelque chose est là, en microteslas.
    public static let threshold = 6.0
    public init(rate: Double = 50) { self.rate = rate; ambient = EMA(factor: 1 / (rate * 5)) }

    public var offset: Double { isReady ? abs(field - baseline) : 0 }
    /// De 0 à 1, pour le rythme du son. Logarithmique : une vis s'entend, un aimant ne sature pas tout de suite.
    public var strength: Double { offset < Self.threshold ? 0 : min(1, log(offset / Self.threshold) / log(50) * 0.9 + 0.1) }

    /// Renvoie l'écart maximal d'une pièce qui vient d'être dépassée, sinon nil.
    public mutating func add(_ f: Double) -> Double? {
        field = f
        guard isReady else {
            warmup.append(f); baseline = warmup.reduce(0, +) / Double(warmup.count)
            if Double(warmup.count) >= rate { isReady = true; warmup = []; _ = ambient.update(baseline) }
            return nil
        }
        // La référence ne suit que le calme : sinon elle avalerait la pièce cherchée.
        if offset < Self.threshold { baseline = ambient.update(f) }
        let d = offset
        trace.append(d); if trace.count > Int(rate * 8) { trace.removeFirst(trace.count - Int(rate * 8)) }
        highest = max(highest, d)
        if d < Self.threshold {
            // Retour au calme : prêt pour la suivante.
            defer { run = 0; isPassed = false }
            return run > 0 && !isPassed ? run : nil
        }
        run = max(run, d)
        // Dépassée : l'écart est retombé sous 60 % de son sommet. Une seule fois par pièce.
        if isPassed {
            if d > low * 1.7 { isPassed = false; run = d } else { low = min(low, d) }
            return nil
        }
        guard d < run * 0.6 else { return nil }
        isPassed = true; low = d
        return run
    }
    private var isPassed = false
    private var low = 0.0
}

/// Transformée de Fourier rapide, et ce que les instruments en tirent.
public enum Spectrum {
    /// Puissance de chaque fréquence, de 0 à la moitié de la cadence. La taille doit être une puissance de deux.
    /// Calée pour qu'un son pur d'amplitude 1 totalise 0,5, comme sa moyenne des carrés.
    public static func power(_ samples: [Float]) -> [Double] {
        let n = samples.count
        guard n >= 4, n & (n - 1) == 0 else { return [] }
        var re = [Double](repeating: 0, count: n), im = re, energy = 0.0
        for i in 0..<n { let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(n)); re[i] = Double(samples[i]) * w; energy += w * w }
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j |= bit
            if i < j { re.swapAt(i, j) }
        }
        var size = 2
        while size <= n {
            let half = size / 2, step = -2 * Double.pi / Double(size)
            for k in 0..<half {
                let c = cos(step * Double(k)), s = sin(step * Double(k))
                for i in stride(from: k, to: n, by: size) {
                    let x = re[i + half] * c - im[i + half] * s, y = re[i + half] * s + im[i + half] * c
                    re[i + half] = re[i] - x; im[i + half] = im[i] - y; re[i] += x; im[i] += y
                }
            }
            size *= 2
        }
        return (0...n / 2).map { i in (re[i] * re[i] + im[i] * im[i]) * (i == 0 || i == n / 2 ? 1 : 2) / (energy * Double(n)) }
    }
    /// Fréquence dominante en hertz, affinée entre deux cases. Nil si rien ne ressort du bruit.
    public static func peak(_ p: [Double], rate: Double, above low: Double = 0) -> Double? {
        let step = rate / Double(max(1, (p.count - 1) * 2)), first = max(1, Int((low / step).rounded(.up)))
        guard p.count > first + 2, let i = (first..<p.count - 1).max(by: { p[$0] < p[$1] }) else { return nil }
        let mean = p[first...].reduce(0, +) / Double(p.count - first)
        guard p[i] > mean * 6, p[i] > 0 else { return nil }
        let a = log(max(p[i - 1], 1e-30)), b = log(p[i]), c = log(max(p[i + 1], 1e-30)), d = a - 2 * b + c
        return (Double(i) + (abs(d) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (a - c) / d)) : 0)) * step
    }
    /// Pondération A : l'oreille entend moins les graves. En décibels, 0 à 1 kHz.
    public static func weightA(_ f: Double) -> Double {
        guard f > 0 else { return -200 }
        let q = f * f, r = 12194.0 * 12194 * q * q / ((q + 20.6 * 20.6) * ((q + 107.7 * 107.7) * (q + 737.9 * 737.9)).squareRoot() * (q + 12194.0 * 12194))
        return 20 * log10(r) + 2
    }
    /// Milieux des bandes d'octave, des graves aux aigus.
    public static let octaves = [31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    /// Niveau de chaque octave et total, en décibels pondérés A sous la pleine échelle.
    public static func levels(_ p: [Double], rate: Double) -> (bands: [Double], total: Double) {
        let step = rate / Double(max(1, (p.count - 1) * 2)), root = 2.0.squareRoot()
        var sums = [Double](repeating: 0, count: octaves.count), all = 0.0
        for i in p.indices.dropFirst() {
            let f = Double(i) * step, e = p[i] * pow(10, weightA(f) / 10)
            all += e
            if let b = octaves.firstIndex(where: { f >= $0 / root && f < $0 * root }) { sums[b] += e }
        }
        // +3 dB : un son pur à pleine échelle vaut 0, comme sur les vumètres.
        func dB(_ e: Double) -> Double { e > 1e-13 ? 10 * log10(e) + 3.01 : -120 }
        return (sums.map(dB), dB(all))
    }
}

/// Visée à la caméra, à partir de la matrice d'orientation de CoreMotion : x vers le nord, z vers le haut.
public enum Sighting {
    /// Cap visé, de 0 à 360. Caméra pointée vers le sol ou le ciel : c'est le haut de l'iPhone qui donne la direction.
    public static func heading(m21: Double, m22: Double, m31: Double, m32: Double, m33: Double) -> Double {
        let a = abs(m33) > 0.8 ? atan2(-m22, m21) : atan2(m32, -m31), d = a * 180 / .pi
        return d < 0 ? d + 360 : d
    }
}

/// Mesure gardée par un instrument.
public struct InstrumentRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID, tool: String, date: Date, value: String
    public var details: [String], columns: [String], rows: [[Double]]
    public init(tool: String, date: Date = Date(), value: String, details: [String] = [], columns: [String] = [], rows: [[Double]] = []) {
        id = UUID(); self.tool = tool; self.date = date; self.value = value; self.details = details; self.columns = columns; self.rows = rows
    }
    /// Tableau ouvert sans réglage par un tableur français : point-virgule et virgule.
    public var csv: String {
        func safe(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = [safe(tool) + ";" + safe(value)] + details.map(safe)
        if !columns.isEmpty { lines.append(""); lines.append(columns.map(safe).joined(separator: ";")) }
        lines += rows.map { $0.map { v in v.isFinite ? String((v * 1000).rounded() / 1000).replacingOccurrences(of: ".", with: ",") : "" }.joined(separator: ";") }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
