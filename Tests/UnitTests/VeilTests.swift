@testable import Survey
import XCTest

/// Ce que la personne cache ne doit plus se voir nulle part.
final class VeilTests: XCTestCase {
    private let ball = Veil(centre: V3(2, 0.4, 1.3), radius: 0.45)
    private func room() -> Skin {
        let v = Volume(voxel: 0.04)
        for i in 0..<ExampleRoom.count { v.add(ExampleRoom().frame(i)) }
        return v.skin()
    }
    func testSurfaceLosesOnlyWhatIsHidden() {
        let s = room().kept { _ in true }, out = s.veiled([ball])
        XCTAssertLessThan(out.positions.count, s.positions.count); XCTAssertFalse(out.positions.contains { ball.holds(V3($0)) })
        // Un bord sans triangle part aussi ; plus loin, rien ne manque.
        let left = Set(out.positions)
        XCTAssertTrue(s.positions.allSatisfy { norm(V3($0) - ball.centre) < ball.radius + 0.1 || left.contains($0) }); XCTAssertEqual(s.veiled([]).positions.count, s.positions.count)
    }
    /// Chaque pixel de la photo est comparé à la vraie pièce : ce qui montre la partie cachée doit être gris.
    func testNoPhotoStillShowsIt() {
        let box = ExampleRoom(), skin = room().veiled([ball])
        var shown = 0
        for i in 0..<12 {
            let a = Double(i) / 12 * 2 * .pi, eye = V3(1 + 0.4 * cos(a), 1.4, 1.3 + 0.5 * sin(a)), (view, rgb) = box.photo(from: eye, yaw: a, pitch: -0.3, width: 320, height: 240)
            var out = rgb
            let isChanged = Veil.hide([ball], in: &out, view: view, behind: skin)
            if isChanged { XCTAssertTrue(Veil.mayShow([ball], view), "une photo à cacher serait passée sans être ouverte"); shown += 1 }
            let c = view.camera
            for v in stride(from: 0, to: 240, by: 3) { for u in stride(from: 0, to: 320, by: 3) {
                let d = c.pose.x * ((Double(u) - c.cx) / c.fx) - c.pose.y * ((Double(v) - c.cy) / c.fy) - c.pose.z, p = eye + d * box.hit(eye, d).0, k = (v * 320 + u) * 3
                if ball.holds(p) { XCTAssertEqual([out[k], out[k + 1], out[k + 2]], [48, 48, 48], "photo \(i), pixel \(u), \(v)") }
                // Loin de la boule, l'image reste intacte.
                else if norm(cross(ball.centre - eye, d)) / norm(d) > 0.75 { XCTAssertEqual(out[k], rgb[k]) }
            } }
        }
        XCTAssertGreaterThan(shown, 2)
    }
    func testPhotoOfAnotherPlaceIsLeftAlone() {
        let (view, rgb) = ExampleRoom().photo(from: V3(1.2, 1.3, 1.3), yaw: .pi, pitch: 0.2, width: 320, height: 240)
        var out = rgb
        XCTAssertFalse(Veil.mayShow([ball], view)); XCTAssertFalse(Veil.hide([ball], in: &out, view: view, behind: room())); XCTAssertEqual(out, rgb)
        XCTAssertFalse(Veil.mayShow([], view))
    }
}
