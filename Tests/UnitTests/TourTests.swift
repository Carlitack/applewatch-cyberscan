@testable import Survey
import XCTest

final class TourTests: XCTestCase {
    private static let room = ExampleRoom(), eye = V3(1, 1.3, 1.3)
    private static let skin: Skin = { let v = Volume(voxel: 0.04); room.scan(into: v, noise: 0); return v.skin().cleaned() }()
    /// Un tour complet depuis un seul endroit : à plat, vers le haut et vers le bas.
    private static let shots: [(view: Viewpoint, rgb: [UInt8])] = [-1.1, -0.55, 0, 0.55, 1.1].flatMap { tilt in
        (0..<9).map { room.photo(from: eye + V3(0.04 * Double($0 % 3), 0, 0), yaw: Double($0) * 2 * .pi / 9, pitch: tilt, width: 240, height: 180) }
    }
    private static func picture(_ i: Int) -> (rgb: [UInt8], width: Int, height: Int)? { (shots[i].rgb, shots[i].view.width, shots[i].view.height) }

    func testOneTurnMakesOneFullStation() throws {
        let views = Self.shots.map(\.view), all = Panorama.stations(Panorama.Sights(views, skin: Self.skin))
        XCTAssertEqual(all.count, 1, "des endroits trop proches restent séparés")
        let s = try XCTUnwrap(all.first)
        XCTAssertGreaterThan(s.share, 0.9); XCTAssertLessThan(s.photos.count, views.count, "toutes les photos servent, même inutiles")
        XCTAssertEqual(Panorama.floor(Self.skin), 0, accuracy: 0.06)
        XCTAssertTrue(Panorama.stations(Panorama.Sights([], skin: Skin())).isEmpty)
    }

    /// Chaque direction de l'image montre ce qu'un rayon tiré de l'endroit rencontre vraiment.
    func testPanoramaShowsWhatIsThere() throws {
        let views = Self.shots.map(\.view), s = try XCTUnwrap(Panorama.stations(Panorama.Sights(views, skin: Self.skin)).first), w = 512, h = 256
        let rgb = try XCTUnwrap(Panorama.assemble(s, Panorama.Sights(views, skin: Self.skin), width: w, picture: Self.picture))
        XCTAssertEqual(rgb.count, w * h * 3)
        var wrong = 0, seen = 0
        for y in stride(from: 4, to: h, by: 8) { for x in stride(from: 4, to: w, by: 8) {
            let u: Double = (Double(x) + 0.5) / Double(w) - 0.5, v: Double = 0.5 - (Double(y) + 0.5) / Double(h)
            let lo: Double = u * 2 * Double.pi, la: Double = v * Double.pi
            let way = V3(sin(lo) * cos(la), sin(la), -cos(lo) * cos(la)), met = Self.room.hit(s.center, way), want: [UInt8] = Self.room.paint(s.center + way * met.0, met.1), k = (y * w + x) * 3
            seen += 1
            var off = 0
            for c in 0..<3 { off = max(off, abs(Int(want[c]) - Int(rgb[k + c]))) }
            if off > 50 { wrong += 1 }
        } }
        XCTAssertLessThan(Double(wrong) / Double(seen), 0.04, "\(wrong) directions fausses sur \(seen)")
    }

    /// Une seule photo : le reste prend des couleurs plausibles, jamais du noir.
    func testHolesAreFilled() throws {
        let views = [Self.shots[18].view], s = Station(center: views[0].camera.pose.center, photos: [0], share: 0.1, yaw: 0)
        let rgb = try XCTUnwrap(Panorama.assemble(s, Panorama.Sights(views, skin: Self.skin), width: 256) { _ in (Self.shots[18].rgb, 240, 180) })
        var dark = 0
        for k in stride(from: 0, to: rgb.count, by: 3) {
            let sum: Int = Int(rgb[k]) + Int(rgb[k + 1]) + Int(rgb[k + 2])
            if sum < 60 { dark += 1 }
        }
        XCTAssertLessThan(dark, rgb.count / 3 / 50)
        XCTAssertNil(Panorama.assemble(s, Panorama.Sights(views, skin: Self.skin), width: 256) { _ in nil })
    }

    func testRingWaitsForStillnessAndPlace() throws {
        func pose(_ look: V3, _ c: V3 = .zero) -> Pose {
            let side = abs(look.y) > 0.99 ? V3(1, 0, 0) : cross(look, V3(0, 1, 0)), x = side * (1 / norm(side))
            return Pose(x: x, y: cross(x, look), z: -look, center: c)
        }
        let start = pose(V3(0, 0, -1))
        var r = Ring(at: start), t = 0.0
        XCTAssertEqual(r.next(from: start), 0)
        XCTAssertFalse(r.wants(start, at: t), "première image : on ne sait pas encore si le téléphone est immobile")
        XCTAssertFalse(r.wants(pose(V3(0, 0, -1), V3(0.5, 0, 0)), at: 0.03)); XCTAssertEqual(r.advice, .back)
        r = Ring(at: start)
        let fast = pose(V3(sin(0.05), 0, -cos(0.05)))
        _ = r.wants(start, at: 0)
        XCTAssertFalse(r.wants(fast, at: 0.03)); XCTAssertEqual(r.advice, .steady); XCTAssertTrue(r.done.isEmpty)
        t = 1
        for _ in r.targets {
            let i = try XCTUnwrap(r.next(from: pose(V3(0, 0, -1))))
            let p = pose(r.targets[i])
            XCTAssertFalse(r.wants(p, at: t)); XCTAssertTrue(r.wants(p, at: t + 0.03), "point \(i)")
            t += 1
        }
        XCTAssertTrue(r.isComplete); XCTAssertNil(r.next(from: start))
    }

    func testNextStationFollowsTheLook() {
        let p = [V3(0, 1, 0), V3(0, 1, -2), V3(3, 1, 0)], t = Tour(floor: 0, mark: 0, stations: p.map { Station(center: $0, photos: [0], share: 1, yaw: 0) })
        XCTAssertEqual(t.next(from: 0, towards: V3(0, 0, -1)), 1); XCTAssertEqual(t.next(from: 0, towards: V3(1, 0, 0)), 2)
        XCTAssertNil(t.next(from: 0, towards: V3(-1, 0, 0.5))); XCTAssertEqual(t.next(from: 1, towards: V3(0, 0, 1)), 0)
    }
}
