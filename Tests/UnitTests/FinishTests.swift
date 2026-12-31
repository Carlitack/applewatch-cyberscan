@testable import Survey
import XCTest

final class FinishTests: XCTestCase {
    /// Un plafond de la couleur donnée au-dessus d'un sol en bois sombre.
    private func room(_ colour: [UInt8]) -> (Painting, [(rgb: [UInt8], side: Int)]) {
        var p = Painting()
        let side = 64
        for i in 0..<200 {
            let x = Float(i / 2), a = UInt32(p.positions.count), isUnder = i % 2 == 0, y: Float = isUnder ? 2.5 : 0, low: Float = isUnder ? 0 : 0.5
            // Le plafond se voit de dessous, le sol de dessus. L'un est dans la moitié gauche de l'image, l'autre à droite.
            p.positions += isUnder ? [F3(x, y, 0), F3(x + 1, y, 0), F3(x, y, 1)] : [F3(x, y, 0), F3(x, y, 1), F3(x + 1, y, 0)]
            p.normals += [F3](repeating: F3(0, isUnder ? -1 : 1, 0), count: 3)
            p.spots += [SIMD2<Float>(low + 0.05, 0.1), SIMD2(low + 0.45, 0.1), SIMD2(low + 0.05, 0.9)]; p.triangles += [a, a + 1, a + 2]
        }
        p.side = side; p.pages = [0..<p.triangles.count]
        return (p, [((0..<(side * side)).flatMap { i -> [UInt8] in i % side < side / 2 ? colour : [84, 62, 44] }, side)])
    }
    func testDimYellowRoomBecomesWhite() {
        let (p, pages) = room([150, 135, 112]), f = Finish.automatic(p, pages: pages)
        var one: [UInt8] = [150, 135, 112]
        f.develop(&one)
        XCTAssertGreaterThan(f.exposure, 1.3); XCTAssertGreaterThan(Int(one[1]), 165)
        XCTAssertLessThan(Int(one.max()!) - Int(one.min()!), 20, "\(one)")
    }
    /// Un mur vraiment rouge reste rouge.
    func testColouredWallKeepsItsColour() {
        let (p, pages) = room([190, 60, 50]), f = Finish.automatic(p, pages: pages)
        XCTAssertEqual(f.white, V3(1, 1, 1))
        var one: [UInt8] = [190, 60, 50]
        f.develop(&one)
        XCTAssertGreaterThan(Int(one[0]) - Int(one[1]), 90)
    }
    func testOriginalChangesNothingAndWhiteNeverBurns() {
        var all = (0..<256).flatMap { i -> [UInt8] in [UInt8(i), UInt8(255 - i), 128] }
        let before = all
        Finish.original.develop(&all)
        XCTAssertEqual(all, before)
        var f = Finish()
        f.light = 1; f.contrast = 0.5
        var ramp = (0..<256).flatMap { i -> [UInt8] in [UInt8(i), UInt8(i), UInt8(i)] }
        f.develop(&ramp)
        for i in 1..<256 { XCTAssertGreaterThanOrEqual(ramp[i * 3], ramp[i * 3 - 3]) }
        XCTAssertGreaterThan(ramp[765] - ramp[600], 3, "les blancs gardent un dégradé"); XCTAssertEqual(ramp[765], 255)
        XCTAssertEqual(try JSONDecoder().decode(Finish.self, from: JSONEncoder().encode(f)), f)
    }
    /// Un bord devient plus net, un léger grain reste comme il est.
    func testSharpeningLeavesGrainAlone() {
        let side = 32
        var s = (0..<(side * side)).flatMap { i -> [UInt8] in let v = UInt8((i % side < 16 ? 90 : 160) + (i * 7 + i / side) % 2); return [v, v, v] }
        let before = s
        Painter.sharpen(&s, side)
        let row = 10 * side
        XCTAssertEqual(s[(row + 5) * 3], before[(row + 5) * 3]); XCTAssertEqual(s[(row + 25) * 3], before[(row + 25) * 3])
        XCTAssertLessThan(s[(row + 15) * 3], before[(row + 15) * 3]); XCTAssertGreaterThan(s[(row + 16) * 3], before[(row + 16) * 3])
    }
}
