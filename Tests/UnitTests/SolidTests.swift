@testable import Survey
import XCTest

final class SolidTests: XCTestCase {
    func testObjectWithoutBottomBecomesASolid() throws {
        var s = Skin()
        s.crate(.zero, V3(0.4, 0.3, 0.2), step: 0.01, grain: 0)
        XCTAssertFalse(s.isClosed)
        let m = try Solid(s, .full, base: 0)
        XCTAssertTrue(m.isClosed); XCTAssertEqual(m.volume, 0.024, accuracy: 0.0012)
        let b = m.skin.bounds
        XCTAssertEqual(Double(b.max.y - b.min.y), 0.3, accuracy: 0.006); XCTAssertEqual(Double(b.max.x - b.min.x), 0.4, accuracy: 0.006)
        // À l'échelle 1/2 : la hauteur du scan devient la hauteur de la pièce, en millimètres.
        let p = m.printed(0.5)
        XCTAssertEqual(p.x, 200, accuracy: 3); XCTAssertEqual(p.y, 100, accuracy: 3); XCTAssertEqual(p.z, 150, accuracy: 3)
    }
    func testAHoleInTheSideIsClosed() throws {
        var s = Skin()
        s.crate(.zero, V3(0.4, 0.3, 0.2), step: 0.01, grain: 0)
        let whole = s
        s = s.kept { let p = whole.positions[$0]; return !(p.z < 0.001 && abs(p.x - 0.2) < 0.025 && abs(p.y - 0.15) < 0.025) }
        let m = try Solid(s, .full, base: 0)
        XCTAssertTrue(m.isClosed); XCTAssertGreaterThan(m.bridged, 0.04); XCTAssertEqual(m.volume, 0.024, accuracy: 0.002)
    }
    func testRoomBecomesAModelWithWalls() throws {
        let s = Skin.room(V3(4, 2.4, 3)), m = try Solid(s, .shell, thickness: 0.12)
        XCTAssertTrue(m.isClosed)
        XCTAssertEqual(m.volume, s.area * 0.12, accuracy: s.area * 0.12 * 0.15)
        // L'épaisseur part vers l'arrière : le dedans de la pièce garde sa taille.
        XCTAssertEqual(Double(m.skin.bounds.min.x), -0.12, accuracy: 0.03); XCTAssertEqual(Double(m.skin.bounds.max.x), 4.12, accuracy: 0.03)
    }
    func testOpenSheetIsNotAnObject() {
        var s = Skin()
        s.sheet(.zero, V3(1, 0, 0), V3(0, 1, 0), facing: V3(0, 0, 1))
        XCTAssertThrowsError(try Solid(s, .full)) { XCTAssertEqual($0 as? Solid.Problem, .open) }
        XCTAssertThrowsError(try Solid(s, .full, base: 5)) { XCTAssertEqual($0 as? Solid.Problem, .empty) }
        XCTAssertThrowsError(try Solid(Skin(), .shell)) { XCTAssertEqual($0 as? Solid.Problem, .empty) }
    }
    func testPrinterFilesAreInMillimetresOnThePlate() throws {
        var s = Skin()
        s.crate(V3(7, 2, -4), V3(0.1, 0.1, 0.1), bottom: true, step: 0.01, grain: 0)
        let m = try Solid(s, .full, base: 2), u = URL.temporaryDirectory.appending(path: "piece-\(UUID()).3mf")
        defer { try? FileManager.default.removeItem(at: u) }
        try m.write3MF(0.5, name: "Boîte <1> & \"2\"", to: u)
        let text = String(decoding: try Data(contentsOf: u), as: UTF8.self)
        XCTAssertTrue(text.contains("unit=\"millimeter\"")); XCTAssertTrue(text.contains("Boîte &lt;1&gt; &amp; &quot;2&quot;")); XCTAssertEqual(text.components(separatedBy: "<vertex ").count - 1, m.skin.positions.count)
        let numbers = text.components(separatedBy: "<vertex x=\"").dropFirst().compactMap { Double($0.prefix { $0 != "\"" }) }
        XCTAssertEqual(try XCTUnwrap(numbers.min()), 0, accuracy: 0.01); XCTAssertEqual(try XCTUnwrap(numbers.max()), 50, accuracy: 1.5)
        XCTAssertEqual(m.stl(0.5).count, 84 + m.skin.triangles.count / 3 * 50)
    }
}
