import Foundation

/// Cache des parties d'une image sous de gros carreaux. Rien de l'image d'origine ne permet de les retrouver.
public enum Mosaic {
    /// Part de l'image, de 0 à 1, à partir du coin en haut à gauche.
    public struct Box: Sendable, Equatable {
        public var x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
        /// Un visage trouvé sur l'image tournée d'un ou plusieurs quarts de tour, dans le sens des aiguilles d'une montre, remis sur l'image d'origine.
        public func unturned(_ quarters: Int) -> Box {
            switch ((quarters % 4) + 4) % 4 {
            case 1: Box(x: y, y: 1 - x - width, width: height, height: width)
            case 2: Box(x: 1 - x - width, y: 1 - y - height, width: width, height: height)
            case 3: Box(x: 1 - y - height, y: x, width: height, height: width)
            default: self
            }
        }
        /// Élargie de tous les côtés : les cheveux et les oreilles aussi se reconnaissent.
        func grown(_ k: Double) -> Box { Box(x: x - width * k, y: y - height * k, width: width * (1 + 2 * k), height: height * (1 + 2 * k)) }
        /// Part de la plus petite des deux que l'autre recouvre.
        func overlap(_ b: Box) -> Double {
            let w = min(x + width, b.x + b.width) - max(x, b.x), h = min(y + height, b.y + b.height) - max(y, b.y)
            return w > 0 && h > 0 ? w * h / max(1e-12, min(width * height, b.width * b.height)) : 0
        }
    }
    /// Un même visage trouvé dans plusieurs sens ne compte qu'une fois.
    public static func distinct(_ b: [Box]) -> [Box] {
        b.sorted { $0.width * $0.height > $1.width * $1.height }.reduce(into: [Box]()) { out, x in if !out.contains(where: { $0.overlap(x) > 0.5 }) { out.append(x) } }
    }
    /// Six carreaux sur la largeur d'un visage : il n'en reste que la couleur. `bytes` : 3 ou 4 par point.
    public static func hide(_ boxes: [Box], in image: inout [UInt8], width: Int, height: Int, bytes: Int = 3) {
        guard width > 0, height > 0, image.count == width * height * bytes else { return }
        for b in boxes.map({ $0.grown(0.3) }) {
            let x0 = max(0, Int(b.x * Double(width))), y0 = max(0, Int(b.y * Double(height))), x1 = min(width, Int((b.x + b.width) * Double(width)) + 1), y1 = min(height, Int((b.y + b.height) * Double(height)) + 1)
            guard x1 > x0, y1 > y0 else { continue }
            let side = max(8, max(x1 - x0, y1 - y0) / 6 + 1)
            for top in stride(from: y0, to: y1, by: side) {
                for left in stride(from: x0, to: x1, by: side) {
                    let bottom = min(y1, top + side), right = min(x1, left + side), n = (bottom - top) * (right - left)
                    for c in 0..<min(3, bytes) {
                        var sum = 0
                        for y in top..<bottom { for x in left..<right { sum += Int(image[(y * width + x) * bytes + c]) } }
                        let v = UInt8(sum / n)
                        for y in top..<bottom { for x in left..<right { image[(y * width + x) * bytes + c] = v } }
                    }
                }
            }
        }
    }
}
