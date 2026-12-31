import Foundation
@testable import Survey
import XCTest

final class TracingTests: XCTestCase {
    private func wall(_ c: V3, along x: V3, _ w: Double, _ h: Double) -> Panel { Panel(.wall, center: c, x: x, z: V3(0, 1, 0), width: w, depth: h) }
    /// Pièce de 4 × 3 × 2,5 m : un sol et quatre murs, chacun vu à 20 cm près des coins.
    private var room: [Panel] {
        let x = V3(1, 0, 0), z = V3(0, 0, 1)
        return [Panel(.floor, center: .zero, x: x, z: z, width: 3.6, depth: 2.6),
                wall(V3(0, 1.25, -1.5), along: x, 3.6, 2.1), wall(V3(0, 1.25, 1.5), along: x, 3.6, 2.1),
                wall(V3(-2, 1.25, 0), along: z, 2.6, 2.1), wall(V3(2, 1.25, 0), along: z, 2.6, 2.1)]
    }
    func testRoomShowsItsEightEdges() {
        let e = Tracing.edges(room)
        XCTAssertEqual(e.count, 8)
        XCTAssertEqual(e.filter { abs($0.a.y) < 1e-9 && abs($0.b.y) < 1e-9 }.count, 4, "Le pied des murs est tracé au niveau du sol")
        let upright = e.filter { abs($0.a.x - $0.b.x) < 1e-9 && abs($0.a.z - $0.b.z) < 1e-9 }
        XCTAssertEqual(upright.count, 4)
        for u in upright { XCTAssertEqual(abs(u.a.x), 2, accuracy: 1e-9); XCTAssertEqual(abs(u.a.z), 1.5, accuracy: 1e-9) }
    }
    func testWallSeenInTwoPiecesGivesOneLine() {
        var p = room
        p[1].width = 1.7; p[1].center.x = -0.9
        p.append(wall(V3(0.9, 1.25, -1.48), along: V3(1, 0, 0), 1.7, 2.1))
        let foot = Tracing.edges(p).filter { abs($0.a.y) < 0.01 && abs($0.b.y) < 0.01 && $0.a.z < -1.3 && $0.b.z < -1.3 }
        XCTAssertEqual(foot.count, 1)
        XCTAssertGreaterThan(foot.first?.length ?? 0, 3.2)
    }
    func testFarWallsDoNotMeetAndTableIsOutlined() {
        let far = [wall(V3(0, 1, 0), along: V3(1, 0, 0), 1, 2), wall(V3(3, 1, 3), along: V3(0, 0, 1), 1, 2)]
        XCTAssertTrue(Tracing.edges(far).isEmpty)
        let table = Panel(.other, center: V3(0, 0.75, 0), x: V3(1, 0, 0), z: V3(0, 0, 1), width: 1.2, depth: 0.8)
        XCTAssertEqual(Tracing.edges([table]).reduce(0) { $0 + $1.length }, 4, accuracy: 1e-9)
    }
    func testGridIsSquareOnAFlatWallAndSkipsWhatIsUnsure() {
        var s = Skin()
        s.sheet(V3(0.05, 0.05, 1), V3(0.9, 0, 0), V3(0, 0.9, 0), facing: V3(0, 0, 1), grain: 0)
        let g = Tracing.grid(s), total = stride(from: 0, to: g.count, by: 2).reduce(Float(0)) { $0 + length(g[$1 + 1] - g[$1]) }
        // Neuf traits dans chaque sens, de 90 cm.
        XCTAssertEqual(total, 16.2, accuracy: 0.05)
        XCTAssertTrue(g.allSatisfy { abs($0.z - 1.003) < 1e-4 })
        s.colours = s.colours.map { SIMD4($0.x, $0.y, $0.z, 40) }
        XCTAssertTrue(Tracing.grid(s).isEmpty)
    }
}
