import Foundation
@testable import Survey

/// Surfaces dessinées au millimètre, pour des essais dont on connaît la réponse.
extension Skin {
    /// Rectangle quadrillé tourné vers `n`. `grain` : relief du bruit, `lift` : hauteur ajoutée le long de `n`, selon la place de 0 à 1.
    mutating func sheet(_ o: V3, _ u: V3, _ v: V3, facing n: V3, step: Double = 0.025, grain: Double = 0.001, lift: ((Double, Double) -> Double)? = nil) {
        let c = max(1, Int((norm(u) / step).rounded())), r = max(1, Int((norm(v) / step).rounded())), first = UInt32(positions.count), isFlipped = dot(cross(u, v), n) < 0
        for y in 0...r { for x in 0...c {
            let a = Double(x) / Double(c), b = Double(y) / Double(r), p = o + u * a + v * b + n * ((lift?(a, b) ?? 0) + grain * sin(Double(x * 13 + y * 7)))
            positions.append(F3(p)); normals.append(F3(n)); colours.append([200, 180, 160, 255])
        } }
        for y in 0..<r { for x in 0..<c {
            let a = first + UInt32(y * (c + 1) + x), b = a + 1, d = a + UInt32(c + 1), e = d + 1
            triangles += isFlipped ? [a, d, b, b, d, e] : [a, b, d, b, e, d]
        } }
    }
    /// Côtés et dessus d'une caisse, vus du dehors. `bottom` : le dessous aussi.
    mutating func crate(_ o: V3, _ s: V3, bottom: Bool = false, step: Double = 0.025, grain: Double = 0.001) {
        let x = V3(s.x, 0, 0), y = V3(0, s.y, 0), z = V3(0, 0, s.z)
        sheet(o, x, y, facing: V3(0, 0, -1), step: step, grain: grain); sheet(o + z, x, y, facing: V3(0, 0, 1), step: step, grain: grain)
        sheet(o, z, y, facing: V3(-1, 0, 0), step: step, grain: grain); sheet(o + x, z, y, facing: V3(1, 0, 0), step: step, grain: grain)
        sheet(o + y, x, z, facing: V3(0, 1, 0), step: step, grain: grain)
        if bottom { sheet(o, x, z, facing: V3(0, -1, 0), step: step, grain: grain) }
    }
    /// Pièce vue du dedans : sol et quatre murs.
    static func room(_ s: V3) -> Skin {
        var out = Skin()
        let x = V3(s.x, 0, 0), y = V3(0, s.y, 0), z = V3(0, 0, s.z)
        out.sheet(.zero, x, z, facing: V3(0, 1, 0))
        out.sheet(.zero, x, y, facing: V3(0, 0, 1)); out.sheet(z, x, y, facing: V3(0, 0, -1))
        out.sheet(.zero, z, y, facing: V3(1, 0, 0)); out.sheet(x, z, y, facing: V3(-1, 0, 0))
        return out
    }
}
