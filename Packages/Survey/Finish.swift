import Dispatch
import Foundation

/// Développement de l'image d'un scan, comme pour une photo. Les pages gardées ne changent jamais : le réglage s'ajoute à l'écran et dans les fichiers.
public struct Finish: Codable, Sendable, Equatable {
    /// De -1 à 1 ; zéro ne change rien.
    public var light = 0.0, contrast = 0.0, warmth = 0.0, colour = 0.0
    /// Ce que l'app corrige seule : la clarté d'ensemble, et le blanc de la lumière de la pièce.
    public var exposure = 1.0, white = V3(1, 1, 1)
    public init() {}
    public static let original = Finish()
    public var isOriginal: Bool { self == .original }

    /// Multiplicateur de chaque couleur, en lumière réelle.
    public var gain: F3 {
        let e = exposure * pow(2, light), w = 1 + 0.22 * warmth
        return F3(Float(e * white.x * w), Float(e * white.y), Float(e * white.z / w))
    }
    /// Pente autour du gris moyen, et force des couleurs.
    public var slope: Float { Float(pow(2, contrast * 0.6)) }
    public var vividness: Float { Float(1 + colour) }
    static let grey: Float = 0.18, knee: Float = 0.72
    private static func steep(_ x: Float, _ slope: Float) -> Float { slope == 1 ? max(0, x) : grey * pow(max(0, x) / grey, slope) }
    /// Une valeur de lumière après contraste. Au-dessus du genou, les blancs se tassent au lieu de brûler ; `top`, le blanc de la photo après réglage, reste blanc.
    static func curve(_ x: Float, _ slope: Float, top: Float) -> Float {
        let y = steep(x, slope)
        guard y > knee else { return y }
        let t = (y - knee) / (1 - knee), most = max(1, (steep(top, slope) - knee) / (1 - knee))
        return min(1, knee + (1 - knee) * t * (1 + t / (most * most)) / (1 + t))
    }
    static func linear(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func coded(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }

    /// Applique le réglage à une image rouge, vert, bleu.
    public func develop(_ rgb: inout [UInt8]) {
        guard !isOriginal else { return }
        let g = gain, k = slope, c = vividness
        let tables = (0..<3).map { z in (0..<256).map { Self.curve(Self.linear(Float($0) / 255) * g[z], k, top: g[z]) } }, r = tables[0], v = tables[1], b = tables[2]
        let back = (0...4096).map { UInt8(max(0, min(255, Self.coded(Float($0) / 4096) * 255 + 0.5))) }
        let n = rgb.count / 3, part = 1 << 16
        rgb.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            DispatchQueue.concurrentPerform(iterations: (n + part - 1) / part) { j in
                for i in (j * part)..<min(n, (j + 1) * part) {
                    let x = r[Int(p[i * 3])], y = v[Int(p[i * 3 + 1])], z = b[Int(p[i * 3 + 2])], l = 0.2126 * x + 0.7152 * y + 0.0722 * z
                    p[i * 3] = back[Int(max(0, min(1, l + (x - l) * c)) * 4096)]
                    p[i * 3 + 1] = back[Int(max(0, min(1, l + (y - l) * c)) * 4096)]
                    p[i * 3 + 2] = back[Int(max(0, min(1, l + (z - l) * c)) * 4096)]
                }
            }
        }
    }

    /// Réglage automatique. `pages` : les images de l'habillage, éventuellement réduites, et leur côté.
    /// Un plafond est presque toujours blanc : il sert de référence, puis les murs clairs et peu colorés.
    public static func automatic(_ p: Painting, pages: [(rgb: [UInt8], side: Int)]) -> Finish {
        var seen: [(c: F3, l: Float, w: Float, isUnder: Bool)] = []
        let count = p.triangles.count / 3, hop = max(1, count / 60_000)
        for (k, r) in p.pages.enumerated() where k < pages.count && pages[k].side > 0 {
            let (rgb, side) = pages[k]
            for t in stride(from: r.lowerBound, to: r.upperBound, by: 3 * hop) {
                let a = Int(p.triangles[t]), b = Int(p.triangles[t + 1]), c = Int(p.triangles[t + 2]), m = (p.spots[a] + p.spots[b] + p.spots[c]) / 3
                let i = (min(side - 1, max(0, Int(m.y * Float(side)))) * side + min(side - 1, max(0, Int(m.x * Float(side))))) * 3
                guard i + 2 < rgb.count else { continue }
                let v = F3(linear(Float(rgb[i]) / 255), linear(Float(rgb[i + 1]) / 255), linear(Float(rgb[i + 2]) / 255)), n = crossed(p.positions[b] - p.positions[a], p.positions[c] - p.positions[a]), s = length(n)
                guard s > 0 else { continue }
                seen.append((v, 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z, s, n.y < -0.9 * s))
            }
        }
        guard seen.count > 50 else { return .original }
        seen.sort { $0.l < $1.l }
        let all = seen.reduce(Float(0)) { $0 + $1.w }
        func level(_ q: Float) -> Float { var sum: Float = 0; for s in seen { sum += s.w; if sum >= q * all { return s.l } }; return seen[seen.count - 1].l }
        let half = level(0.5), top = level(0.95)
        var out = Finish()
        // Clarté : les zones claires montent près du blanc, sans brûler, et sans trahir une pièce sombre.
        if top > 0.01 { out.exposure = Double(max(0.8, min(1.9, min(0.78 / top, 0.34 / max(0.02, half))))) }
        // Blanc : ce qui est clair et presque gris. Un mur franchement coloré n'est pas une référence.
        var sum = F3.zero, weight: Float = 0
        for s in seen where s.l > max(0.05, half * 0.9) && s.l < 0.97 {
            let high = max(s.c.x, s.c.y, s.c.z), low = min(s.c.x, s.c.y, s.c.z), dull = 1 - (high - low) / high
            // Un plafond jauni par une ampoule reste une référence ; un mur de la même teinte peut être peint ainsi.
            let least: Float = s.isUnder ? 0.42 : 0.6
            guard dull > least else { continue }
            let w = s.w * (dull - least) * (s.isUnder ? 5 : 1)
            sum += s.c / s.l * w; weight += w
        }
        if weight > 0.02 * all {
            let m = sum / weight, l = 0.2126 * m.x + 0.7152 * m.y + 0.0722 * m.z
            func fix(_ v: Float) -> Double { Double(max(0.8, min(1.35, pow(l / max(0.01, v), 0.75)))) }
            out.white = V3(fix(m.x), fix(m.y), fix(m.z))
        }
        out.contrast = 0.12; out.colour = 0.08
        return out
    }
}

extension Painter {
    /// Rend leur netteté aux petits détails, sans grossir le grain : une différence de un ou deux niveaux est laissée telle quelle.
    static func sharpen(_ sheet: inout [UInt8], _ side: Int, _ force: Float = 0.55) {
        guard side > 4 else { return }
        let from = sheet
        sheet.withUnsafeMutableBufferPointer { out in from.withUnsafeBufferPointer { p in
            nonisolated(unsafe) let out = out
            nonisolated(unsafe) let p = p
            DispatchQueue.concurrentPerform(iterations: side - 2) { j in
                func grey(_ i: Int) -> Int { Int(p[i * 3]) + 2 * Int(p[i * 3 + 1]) + Int(p[i * 3 + 2]) }
                for x in 1..<(side - 1) {
                    let i = (j + 1) * side + x, c = grey(i)
                    let around = 2 * (grey(i - 1) + grey(i + 1) + grey(i - side) + grey(i + side)) + grey(i - side - 1) + grey(i - side + 1) + grey(i + side - 1) + grey(i + side + 1) + 4 * c
                    let d = Float(c) / 4 - Float(around) / 64, a = abs(d)
                    guard a > 1.5 else { continue }
                    let add = Int((min(14, a - 1.5) * force * (d > 0 ? 1 : -1)).rounded())
                    if add != 0 { for z in 0..<3 { out[i * 3 + z] = UInt8(max(0, min(255, Int(p[i * 3 + z]) + add))) } }
                }
            }
        } }
    }
}
