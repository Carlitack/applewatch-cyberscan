@testable import Survey
import XCTest

final class SliceTests: XCTestCase {
    private func room() -> Skin {
        let v = Volume(voxel: 0.04)
        for i in 0..<ExampleRoom.count { v.add(ExampleRoom().frame(i)) }
        return v.skin().cleaned()
    }
    /// Pièce de 3 × 2,60 m, coupée à 1,20 m : un seul trait fermé, à la taille des murs.
    func testLevelCutOfARoomIsItsPlan() throws {
        let c = Slice(Skin.room(V3(3, 2.4, 2.6)), .level(1.21), grain: 0.02), l = try XCTUnwrap(c.lines.max { $0.length < $1.length }), b = try XCTUnwrap(c.bounds)
        XCTAssertTrue(l.isClosed); XCTAssertEqual(l.length, 11.2, accuracy: 0.25)
        XCTAssertEqual(b.high.x - b.low.x, 3, accuracy: 0.03); XCTAssertEqual(b.high.y - b.low.y, 2.6, accuracy: 0.03)
        XCTAssertLessThan(l.points.count, 120, "les murs droits n'ont pas besoin de centaines de points")
        // Plus bas, la coupe traverse aussi la caisse posée au milieu.
        var s = Skin.room(V3(3, 2.4, 2.6))
        s.crate(V3(1, 0, 1), V3(0.5, 0.7, 0.4))
        let cut = Slice(s, .level(0.41), grain: 0.02).lines.map(\.length).sorted()
        XCTAssertEqual(cut.count, 2); XCTAssertEqual(cut[0], 1.8, accuracy: 0.05)
    }
    func testUprightCutsShowTheHeight() throws {
        for p in [Slice.Plane.front(1.3), .side(1.2)] {
            let b = try XCTUnwrap(Slice(room(), p, grain: 0.02).bounds)
            XCTAssertEqual(b.high.y - b.low.y, 2.4, accuracy: 0.03, "le bas de la feuille est le sol"); XCTAssertEqual(b.low.y, -2.4, accuracy: 0.03)
        }
        XCTAssertTrue(Slice(room(), .level(9)).lines.isEmpty); XCTAssertNil(Slice(Skin(), .front(0)).bounds)
    }
    func testDrawingIsInMetres() {
        let d = Slice(room(), .level(1.2), grain: 0.02).dxf
        XCTAssertTrue(d.hasSuffix("0\nEOF\n")); XCTAssertTrue(d.contains("AC1009")); XCTAssertFalse(d.contains("nan"))
        XCTAssertEqual(Slice.straight([V2(0, 0), V2(1, 0.001), V2(2, 0), V2(2, 1)], 0.01), [V2(0, 0), V2(2, 0), V2(2, 1)])
    }
    func testPaperFitsTheDrawing() throws {
        let p = try XCTUnwrap(Paper.best(V2(4, 3)))
        XCTAssertEqual(p.scale, 20); XCTAssertEqual(p.name, "A4"); XCTAssertGreaterThan(p.width, p.height)
        XCTAssertEqual(Paper(V2(4, 3), scale: 10)?.name, "A2"); XCTAssertEqual(Paper(V2(3, 9), scale: 50).map { $0.height > $0.width }, true)
        XCTAssertNil(Paper(V2(90, 60), scale: 5)); XCTAssertNotNil(Paper.best(V2(90, 60)))
        for w in stride(from: 0.2, to: 80, by: 1.7) { let s = V2(w, w * 0.7), p = try XCTUnwrap(Paper.best(s)); XCTAssertLessThanOrEqual(s.x * 1000 / p.scale + 20, p.width); XCTAssertLessThanOrEqual(s.y * 1000 / p.scale + 42, p.height) }
    }
}
