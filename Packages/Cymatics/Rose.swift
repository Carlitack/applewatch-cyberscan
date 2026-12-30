import Foundation

/// Une rose de cathédrale et ce que le calcul en a tiré (données fixes, voir `roses.json`).
public struct Rose: Decodable, Sendable, Identifiable {
    public struct Best: Decodable, Sendable { public let frequency: Double, radius: Double, rotation: Double, score: Double }
    public let id: String, name: String, who: String
    /// Diamètre réel en mètres, 0 s'il n'est pas connu.
    public let size: Double
    public let credit: String, license: String, source: String
    public let symmetry: Int
    /// Meilleure fréquence seule, sur la plaque de 80 cm.
    public let best: Best
    /// Ressemblance de l'accord selon son nombre de notes.
    public let scores: [Double]
    /// Ressemblance de l'image instantanée selon son nombre de fréquences.
    public let instant: [Double]
    /// Nombre d'essais où la photo a été un peu décalée.
    public let trials: Int
    let confidence: [[Int]], fakes: [Int]
    let mean: Double, modes: [[Double]], target: String
    let notes: [[Double]], chords: [[[Double]]]

    /// Fausses roses dont l'accord est aussi bon, sur le nombre d'essais.
    public var matchingFakes: (count: Int, total: Int) { (fakes[0], fakes[1]) }

    public struct Note: Sendable, Identifiable {
        public let id: Int, frequency: Double, share: Double
        /// Nombre d'essais qui gardent cette note ; connu pour l'accord de 12 notes.
        public let confidence: Int?
    }
    /// Notes de l'accord, de la plus forte à la plus faible.
    public func chord(_ count: Int) -> [Note] {
        let kept = Dictionary(confidence.map { ($0[0], $0[1]) }, uniquingKeysWith: { a, _ in a })
        return chords[min(max(count, 1), chords.count) - 1].map { e in
            let i = Int(e[0])
            return Note(id: i, frequency: Plate.frequency(notes[i][2]) / Rose.scale, share: e[1], confidence: count == 12 ? kept[i] : nil)
        }.sorted { $0.share > $1.share }
    }
    /// La plaque des roses mesure 80 cm, quatre fois celle du calcul : ses fréquences sont seize fois plus basses.
    static let scale = 16.0

    public static func load(_ data: Data) throws -> [Rose] { try JSONDecoder().decode([Rose].self, from: data) }
}

/// Nom d'une note tempérée et écart en centièmes de demi-ton, avec La4 = 440 Hz.
public enum Pitch {
    private static let names = ["Do", "Do♯", "Ré", "Mi♭", "Mi", "Fa", "Fa♯", "Sol", "La♭", "La", "Si♭", "Si"]
    public static func name(_ f: Double) -> (note: String, cents: Int) {
        let x = 69 + 12 * log2(f / 440), n = Int(x.rounded())
        return (names[n % 12] + "\(n / 12 - 1)", Int(((x - Double(n)) * 100).rounded()))
    }
}
