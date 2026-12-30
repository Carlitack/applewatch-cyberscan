import Foundation

/// Moindres carrés d'un trajet : chaque image n'est liée qu'à la précédente et à des inconnues communes (les murs).
/// La résolution suit le trajet pas à pas : son coût grandit comme la longueur du scan, pas comme son cube.
struct Arrow {
    let nodes: Int, block: Int, shared: Int
    private var diagonal: [Double], link: [Double], border: [Double], corner: [Double], right: [Double], rightShared: [Double]

    init(nodes: Int, block: Int, shared: Int) {
        self.nodes = nodes; self.block = block; self.shared = shared
        diagonal = .init(repeating: 0, count: nodes * block * block)
        link = .init(repeating: 0, count: nodes * block)
        border = .init(repeating: 0, count: nodes * block * shared)
        corner = .init(repeating: 0, count: shared * shared)
        right = .init(repeating: 0, count: nodes * block); rightShared = .init(repeating: 0, count: shared)
    }

    /// Ajoute l'équation Σ a·x(image) + Σ g·y(commun) = z, de poids w.
    mutating func add(_ node: Int, _ a: [Double], _ g: [(Int, Double)], _ z: Double, _ w: Double) {
        let d = node * block * block, b = node * block * shared
        for i in 0..<block {
            let wa = w * a[i]
            for j in 0..<block { diagonal[d + i * block + j] += wa * a[j] }
            for (k, v) in g { border[b + i * shared + k] += wa * v }
            right[node * block + i] += wa * z
        }
        add(g, z, w)
    }
    mutating func add(_ g: [(Int, Double)], _ z: Double, _ w: Double) {
        for (k, v) in g { for (l, u) in g { corner[k * shared + l] += w * v * u }; rightShared[k] += w * v * z }
    }
    /// Lie la composante i de deux images qui se suivent : x(node + 1) − x(node) = z.
    mutating func chain(_ node: Int, _ i: Int, _ z: Double, _ w: Double) {
        let s = block * block
        diagonal[node * s + i * block + i] += w; diagonal[(node + 1) * s + i * block + i] += w
        link[node * block + i] -= w
        right[node * block + i] -= w * z; right[(node + 1) * block + i] += w * z
    }

    struct Solution { var nodes: [Double], shared: [Double], covariance: [Double] }

    /// Élimine les images une à une, résout les inconnues communes, puis remonte. Rend aussi leur covariance.
    func solve() -> Solution? {
        let b = block, g = shared, link = link
        var diagonal = diagonal, border = border, corner = corner, right = right, rightShared = rightShared
        var inverse = [Double](repeating: 0, count: nodes * b * b)
        for k in 0..<nodes {
            guard let inv = Dense.inverse(Array(diagonal[(k * b * b)..<((k + 1) * b * b)]), b) else { return nil }
            for i in inv.indices { inverse[k * b * b + i] = inv[i] }
            // M = D⁻¹·[bord | second membre]
            var m = [Double](repeating: 0, count: b * (g + 1))
            for i in 0..<b { for j in 0..<b {
                let f = inv[i * b + j]
                for c in 0..<g { m[i * (g + 1) + c] += f * border[(k * b + j) * g + c] }
                m[i * (g + 1) + g] += f * right[k * b + j]
            } }
            border.withUnsafeMutableBufferPointer { B in corner.withUnsafeMutableBufferPointer { S in m.withUnsafeBufferPointer { M in
                for i in 0..<b {
                    for r in 0..<g {
                        let f = B[(k * b + i) * g + r]
                        if f == 0 { continue }
                        for c in 0..<g { S[r * g + c] -= f * M[i * (g + 1) + c] }
                        rightShared[r] -= f * M[i * (g + 1) + g]
                    }
                    guard k + 1 < nodes else { continue }
                    let e = link[k * b + i]
                    if e == 0 { continue }
                    for c in 0..<g { B[((k + 1) * b + i) * g + c] -= e * M[i * (g + 1) + c] }
                    right[(k + 1) * b + i] -= e * M[i * (g + 1) + g]
                }
            } } }
            if k + 1 < nodes { for i in 0..<b { for j in 0..<b { diagonal[(k + 1) * b * b + i * b + j] -= link[k * b + i] * inv[i * b + j] * link[k * b + j] } } }
        }
        guard let covariance = g == 0 ? [] : Dense.inverse(corner, g) else { return nil }
        let y = (0..<g).map { r in (0..<g).reduce(0) { $0 + covariance[r * g + $1] * rightShared[$1] } }
        var x = [Double](repeating: 0, count: nodes * b)
        for k in stride(from: nodes - 1, through: 0, by: -1) {
            let v = (0..<b).map { i in right[k * b + i] - (0..<g).reduce(0) { $0 + border[(k * b + i) * g + $1] * y[$1] } - (k + 1 < nodes ? link[k * b + i] * x[(k + 1) * b + i] : 0) }
            for i in 0..<b { x[k * b + i] = (0..<b).reduce(0) { $0 + inverse[k * b * b + i * b + $1] * v[$1] } }
        }
        return Solution(nodes: x, shared: y, covariance: covariance)
    }
}

enum Dense {
    /// Inverse d'une matrice symétrique définie positive, par Cholesky. Nil si elle ne l'est pas.
    static func inverse(_ a: [Double], _ n: Int) -> [Double]? {
        var l = a
        for j in 0..<n {
            var d = l[j * n + j]
            for k in 0..<j { d -= l[j * n + k] * l[j * n + k] }
            guard d > 0, d.isFinite else { return nil }
            let s = d.squareRoot()
            l[j * n + j] = s
            for i in (j + 1)..<max(n, j + 1) {
                var v = l[i * n + j]
                for k in 0..<j { v -= l[i * n + k] * l[j * n + k] }
                l[i * n + j] = v / s
            }
        }
        // L⁻¹, puis L⁻ᵀ·L⁻¹.
        var m = [Double](repeating: 0, count: n * n)
        for j in 0..<n {
            m[j * n + j] = 1 / l[j * n + j]
            for i in (j + 1)..<max(n, j + 1) {
                var v = 0.0
                for k in j..<i { v -= l[i * n + k] * m[k * n + j] }
                m[i * n + j] = v / l[i * n + i]
            }
        }
        var out = [Double](repeating: 0, count: n * n)
        for i in 0..<n { for j in 0...i {
            var v = 0.0
            for k in i..<n { v += m[k * n + i] * m[k * n + j] }
            out[i * n + j] = v; out[j * n + i] = v
        } }
        return out
    }
}
