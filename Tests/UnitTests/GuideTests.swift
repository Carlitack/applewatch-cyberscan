@testable import Survey
import XCTest

/// Ce que l'app dit pendant un scan : au bon moment, une seule fois.
final class GuideTests: XCTestCase {
    private func frame(_ depth: Float, sure: Double = 1) -> DepthFrame {
        let w = 64, h = 48, c = DepthCamera(fx: 50, fy: 50, cx: 32, cy: 24, pose: Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: V3(0, 1.5, 0)))
        return DepthFrame(camera: c, width: w, height: h, depth: [Float](repeating: depth, count: w * h), confidence: (0..<w * h).map { Double($0) < Double(w * h) * sure ? 2 : 0 })
    }
    func testSightAndAim() throws {
        XCTAssertEqual(frame(1.5).sight, Sight(distance: 1.5, clarity: 1)); XCTAssertEqual(frame(.nan).sight, Sight(distance: nil, clarity: 0))
        XCTAssertEqual(frame(6, sure: 0).sight, Sight(distance: 6, clarity: 0), "trop loin : la distance reste connue")
        XCTAssertLessThan(norm(try XCTUnwrap(frame(2).aimed) - V3(0, 1.5, -2)), 1e-9)
        XCTAssertNil(frame(2, sure: 0).aimed, "une vitre"); XCTAssertNil(frame(8).aimed)
    }
    func testAdviceWaitsThenStays() {
        var g = Guide(near: 0.5, far: 4, hasWalls: false)
        let far = Sight(distance: 5, clarity: 0.9), fine = Sight(distance: 2, clarity: 0.9)
        g.see(far, at: 0); XCTAssertNil(g.hint(at: 0.1), "un passage rapide ne compte pas")
        g.see(far, at: 0.9); XCTAssertEqual(g.hint(at: 1), .far)
        g.see(fine, at: 1.1); XCTAssertEqual(g.hint(at: 1.5), .far, "la consigne ne clignote pas"); XCTAssertNil(g.hint(at: 2.5))
        for (s, h) in [(Sight(distance: 0.3, clarity: 1), Guide.Hint.close), (Sight(distance: nil, clarity: 0), .blind), (Sight(distance: 1, clarity: 0.1), .blind)] {
            var g = Guide(near: 0.5, far: 4, hasWalls: false)
            g.see(s, at: 0); g.see(s, at: 1)
            XCTAssertEqual(g.hint(at: 1), h)
        }
    }
    private func room(walls: Int) -> CoverageMap? {
        var c = Coverage(), floor = Skin()
        floor.sheet(.zero, V3(4, 0, 0), V3(0, 0, 3), facing: V3(0, 1, 0), step: 0.05)
        c.set(SIMD3(0, 0, 0), floor)
        let all = [(V3.zero, V3(4, 0, 0), V3(0, 0, 1)), (V3.zero, V3(0, 0, 3), V3(1, 0, 0)), (V3(0, 0, 3), V3(4, 0, 0), V3(0, 0, -1)), (V3(4, 0, 0), V3(0, 0, 3), V3(-1, 0, 0))]
        for (i, w) in all.prefix(walls).enumerated() { var s = Skin(); s.sheet(w.0, w.1, V3(0, 2.4, 0), facing: w.2, step: 0.05); c.set(SIMD3(Int32(i) + 1, 0, 0), s) }
        return c.map(eye: V3(2, 1.5, 1.5))
    }
    func testMissingWallIsPointedAt() throws {
        let m = try XCTUnwrap(room(walls: 3)), eye = V2(2, 1.5)
        // Le mur de droite manque, 2 m plus loin vers x.
        XCTAssertEqual(m.gaps.count, 1); XCTAssertEqual(m.gaps[0].at.x, 3.95, accuracy: 0.2)
        let ahead = try XCTUnwrap(m.way(from: eye, aim: .pi / 2)), left = try XCTUnwrap(m.way(from: eye, aim: .pi)), right = try XCTUnwrap(m.way(from: eye, aim: 0)), behind = try XCTUnwrap(m.way(from: eye, aim: -.pi / 2))
        XCTAssertEqual(ahead.turn, 0, accuracy: 12); XCTAssertEqual(right.turn, 90, accuracy: 12); XCTAssertEqual(left.turn, -90, accuracy: 12); XCTAssertEqual(abs(behind.turn), 180, accuracy: 12)
        XCTAssertEqual(ahead.words, "devant vous, à 2 m"); XCTAssertEqual(right.words, "à droite, à 2 m"); XCTAssertEqual(left.words, "à gauche, à 2 m"); XCTAssertEqual(behind.words, "derrière vous, à 2 m")
    }
    func testGapIsSaidOnlyWhenNothingIsAddedAnymore() throws {
        var g = Guide(near: 0.5, far: 4, hasWalls: true)
        let open = try XCTUnwrap(room(walls: 3)), eye = V2(2, 1.5)
        for t in 0..<20 { g.grow(area: Double(t) * 2, map: open, eye: eye, aim: 0, at: Double(t)) }
        XCTAssertNil(g.hint(at: 20), "la personne avance encore")
        for t in 20..<30 { g.grow(area: 38.05, map: open, eye: eye, aim: 0, at: Double(t)) }
        guard case .gap(let w)? = g.hint(at: 29) else { return XCTFail("rien n'est dit") }
        XCTAssertEqual(w.turn, 90, accuracy: 12)
        g.rest(); XCTAssertNil(g.hint(at: 31))
        var done = Guide(near: 0.5, far: 4, hasWalls: true)
        done.grow(area: 40, map: room(walls: 4), eye: eye, aim: 0, at: 0)
        XCTAssertNil(done.hint(at: 5)); XCTAssertEqual(done.hint(at: 9), .complete)
        // Tous les murs sont vus, mais l'un d'eux sans photo : on le dit avant d'annoncer la fin.
        var bare = Guide(near: 0.5, far: 4, hasWalls: true)
        let lone = Viewpoint(camera: DepthCamera(fx: 1408, fy: 1408, cx: 959.5, cy: 719.5, pose: Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: V3(2, 1.5, 1.5))), width: 1920, height: 1440)
        var wall = Set<SIMD3<Int32>>()
        for i in Int32(0)..<30 { for y in Int32(0)..<24 { wall.insert(SIMD3(40, y, i)) } }
        bare.grow(area: 40, map: room(walls: 4), photos: Gallery([lone], cells: wall), eye: eye, aim: 0, at: 0)
        guard case .photos(let p)? = bare.hint(at: 9) else { return XCTFail("rien n'est dit") }
        XCTAssertEqual(p.turn, 90, accuracy: 15)
        // Autour d'un objet, il n'y a pas de mur à chercher.
        var item = Guide(near: 0.2, far: 2, hasWalls: false)
        item.grow(area: 40, map: open, eye: eye, aim: 0, at: 0)
        XCTAssertNil(item.hint(at: 60))
    }
    func testNotesOfAPausedScanAreKept() throws {
        var d = Draft(fineness: "room")
        d.pins = [Pin(title: "Fissure", place: V3(1, 1.2, -2))]
        XCTAssertEqual(try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(d)).pins, d.pins)
        // Le scan est tourné à la fin pour suivre ses murs : la note suit.
        let p = Pin(place: V3(1, 1.2, -2)).turned(0.8).place, q = V3({ var s = Skin(); s.positions = [F3(1, 1.2, -2)]; s.normals = [F3(0, 1, 0)]; s.colours = [[0, 0, 0, 0]]; return s }().turned(Float(0.8)).positions[0])
        XCTAssertLessThan(norm(p - q), 1e-5)
    }
}
