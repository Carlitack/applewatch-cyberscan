import Foundation

/// Ce qu'on regarde.
public enum Subject: Hashable, Sendable {
    /// Notes jouées ensemble sur la plaque de 80 cm : la figure reste tant que le son dure.
    case chord(rose: String, notes: Int)
    case single(rose: String, frequency: Double)
    /// L'instant où toutes les fréquences tombent en phase.
    case instant(rose: String, count: Int)
    case water(Double), plate(Double), drum(Double)
}

public struct Figure: Sendable {
    /// RVBA, alpha prémultiplié.
    public let pixels: [UInt8]
    public let size: Int
    /// Ressemblance avec la photo ; 1 serait parfait.
    public var score: Double?
    /// Mode le plus fort.
    public var mode: (m: Int, n: Int, frequency: Double)?
    /// Longueur d'onde sur l'eau, en mètres.
    public var wavelength: Double?
}

/// Calcule les figures. Acteur : jamais sur le fil principal, une à la fois.
public actor CymaticsEngine {
    public nonisolated let roses: [Rose]
    private lazy var table = BesselTable()
    private lazy var plate = Drive(Plate.family(1, limit: 64, table), radius: 1, count: 1, damping: 0.025, table: table)
    private lazy var drum = Drive(Drum.family(table), radius: 0.6, count: 1, damping: 0.025, table: table)
    private var prepared: [String: Prepared] = [:]
    private var families: [Int: [Mode]] = [:]
    private var canvas = Canvas(size: 8)

    public init(roses data: Data) throws { roses = try Rose.load(data) }

    /// `nil` si la rose n'existe pas.
    public func figure(_ subject: Subject, size: Int) -> Figure? {
        if canvas.size != size { canvas = Canvas(size: size) }
        switch subject {
        case .chord(let id, let notes):
            guard let p = prepare(id) else { return nil }
            let k = min(max(notes, 1), p.rose.chords.count)
            var terms: [Canvas.Term] = []
            // cos² et sin² : une part égale partout, plus une part d'ordre double.
            for e in p.rose.chords[k - 1] {
                let q = p.energies[Int(e[0])]
                terms.append(.init(m: 0, shape: q.shape, a: e[1] * (q.m == 0 ? 1 : 0.5), b: 0))
                if q.m > 0 { terms.append(.init(m: 2 * q.m, shape: q.shape, a: e[1] * (q.sine ? -0.5 : 0.5), b: 0)) }
            }
            canvas.sum(terms, step: p.rose.symmetry)
            canvas.mapInPhase { max(0, $0).squareRoot() }
            return Figure(pixels: canvas.glass(from: canvas.level(0.03), to: canvas.level(0.985), gamma: 1), size: size, score: p.rose.scores[k - 1])
        case .single(let id, let f):
            guard let p = prepare(id) else { return nil }
            let drive = driveFor(p)
            canvas.sum(drive.modes.indices.map { let (a, b) = drive.response($0, f * Rose.scale); return .init(m: drive.modes[$0].m, shape: drive.modes[$0].shape, a: a, b: b) },
                       step: p.rose.symmetry, rotation: p.rose.best.rotation * .pi / Double(p.rose.symmetry), late: true)
            canvas.amplitude()
            return Figure(pixels: canvas.glass(from: canvas.level(0.03), to: canvas.level(0.985), gamma: 1), size: size, score: likeness(p, drive, f))
        case .instant(let id, let count):
            guard let p = prepare(id) else { return nil }
            let k = min(max(count, 1), p.rose.modes.count)
            if p.modes == nil { p.modes = p.rose.modes.map { Plate.mode(Int($0[0]), Int($0[1]), $0[2], mass: 1, radius: 1, table) } }
            let modes = p.modes!, flat = [Double](repeating: 1, count: Mode.steps + 2)
            func draw(_ k: Int) {
                canvas.sum([.init(m: 0, shape: flat, a: p.rose.mean, b: 0)] + (0..<k).map { .init(m: modes[$0].m, shape: modes[$0].shape, a: p.rose.modes[$0][3], b: 0) }, step: p.rose.symmetry)
            }
            // L'éclat est réglé une fois, sur l'image complète.
            if p.brightest == nil { draw(modes.count); p.brightest = canvas.level(0.985) }
            draw(k)
            return Figure(pixels: canvas.glass(from: 0, to: p.brightest!, gamma: 0.8), size: size, score: p.rose.instant[k - 1])
        case .plate(let f): return forced(plate, f, rotation: .pi / 2)
        case .drum(let f): return forced(drum, f, rotation: .pi / 2)
        case .water(let f):
            let main = Water.faraday(f), second = Water.faraday(f * 1.25)
            // Pot secoué à 1,54 fois le seuil ; la seconde fréquence (rapport 4:5) a le sien.
            let push = 1.536 * main.threshold, e = push / main.threshold - 1, e2 = push * 0.8 / second.threshold - 1
            // Zone fixe de 7 cm au milieu de la cuve : la figure se resserre quand la fréquence monte.
            let field = 0.035
            canvas.clear()
            canvas.waves(main.k, 0.12 * min(e, 1.4).squareRoot() / main.k, field: field)
            if e2 > 0 { canvas.waves(second.k, 0.04 * min(e2, 1).squareRoot() / second.k, field: field) }
            canvas.meniscus(f, field: field)
            return Figure(pixels: canvas.contours(turning: false), size: size, wavelength: 2 * .pi / main.k)
        }
    }

    private func forced(_ d: Drive, _ f: Double, rotation: Double) -> Figure {
        var best = 0.0, near = d.modes[0], terms: [Canvas.Term] = []
        for i in d.modes.indices {
            let (a, b) = d.response(i, f), md = d.modes[i], z = (a * a + b * b).squareRoot() * md.top
            if z > best, md.frequency > 0 { best = z; near = md }
            terms.append(.init(m: md.m, shape: md.shape, a: a, b: b))
        }
        canvas.sum(terms, step: 1, rotation: rotation, late: true)
        return Figure(pixels: canvas.contours(turning: true), size: canvas.size, mode: (near.m, near.n, near.frequency))
    }

    // MARK: Roses

    private final class Prepared {
        let rose: Rose
        let energies: [(m: Int, sine: Bool, shape: [Double])]
        var modes: [Mode]?, brightest: Double?, drive: Drive?, target: Target?
        init(_ r: Rose, _ table: BesselTable) {
            rose = r
            energies = r.notes.map { q in
                let md = Plate.mode(Int(q[0]), Int(q[1]), q[2], mass: 1, radius: 1, table), e = md.norm / .pi
                return (md.m, q[3] == 1, md.shape.map { $0 * $0 / e })
            }
        }
    }
    /// Photo repliée sur un secteur : 75 rayons × 48 angles, centrée, réduite, pondérée par la surface.
    private struct Target { var s: [Double], w: [Double], sum: Double, rows: [[Double]], cos: [Double], orders: Int }

    private func prepare(_ id: String) -> Prepared? {
        if let p = prepared[id] { return p }
        guard let r = roses.first(where: { $0.id == id }) else { return nil }
        let p = Prepared(r, table)
        prepared = [id: p] // une seule rose en mémoire
        return p
    }
    private func driveFor(_ p: Prepared) -> Drive {
        if let d = p.drive { return d }
        let n = p.rose.symmetry
        if families[n] == nil { families = [n: Plate.family(n, limit: 112, table)] }
        let d = Drive(families[n]!, radius: p.rose.best.radius, count: n, damping: 0.005, table: table)
        p.drive = d
        return d
    }
    private func likeness(_ p: Prepared, _ d: Drive, _ f: Double) -> Double {
        let n = p.rose.symmetry
        if p.target == nil {
            let b = Data(base64Encoded: p.rose.target) ?? Data(count: 3600)
            var s = b.map(Double.init), w = (0..<75).map { (Double($0) + 0.5) / 75 < 0.985 ? Double($0) + 0.5 : 0 }
            let sum = w.reduce(0, +) * 48
            var mean = 0.0, v = 0.0
            for j in 0..<75 { for k in 0..<48 { mean += w[j] * s[j * 48 + k] / sum } }
            for j in 0..<75 { for k in 0..<48 { s[j * 48 + k] -= mean; v += w[j] * s[j * 48 + k] * s[j * 48 + k] } }
            for i in s.indices { s[i] /= v.squareRoot() }
            let orders = (d.modes.map(\.m).max() ?? 0) / n + 1
            var c = [Double](repeating: 0, count: orders * 48)
            for q in 0..<orders { for k in 0..<48 { c[q * 48 + k] = cos(Double(q) * ((2 * Double(k) + 0.5) / 96 * 2 * .pi - p.rose.best.rotation * .pi)) } }
            let rows = d.modes.map { md in (0..<75).map { md.shape[Int(((Double($0) + 0.5) / 75 * Double(Mode.steps)).rounded())] } }
            p.target = Target(s: s, w: w, sum: sum, rows: rows, cos: c, orders: orders)
        }
        let t = p.target!
        var a = [Double](repeating: 0, count: t.orders * 75), b = a
        for i in d.modes.indices {
            let (x, y) = d.response(i, f * Rose.scale), z = d.modes[i].m / n * 75, row = t.rows[i]
            for j in 0..<75 { a[z + j] += x * row[j]; b[z + j] += y * row[j] }
        }
        var m = 0.0, v = 0.0, c = 0.0
        for j in 0..<75 where t.w[j] > 0 {
            for k in 0..<48 {
                var x = 0.0, y = 0.0
                for q in 0..<t.orders { let w = t.cos[q * 48 + k]; x += a[q * 75 + j] * w; y += b[q * 75 + j] * w }
                let g = (x * x + y * y).squareRoot()
                m += t.w[j] * g; v += t.w[j] * g * g; c += t.w[j] * g * t.s[j * 48 + k]
            }
        }
        return c / (v - m * m / t.sum).squareRoot()
    }
}
