@testable import Survey
import XCTest

final class JoinTests: XCTestCase {
    /// Rectangle quadrillé, un point tous les 2,5 cm.
    private func sheet(_ s: inout Skin, _ o: V3, _ u: V3, _ v: V3, _ n: V3) {
        let c = Int(norm(u) / 0.025), r = Int(norm(v) / 0.025), first = UInt32(s.positions.count)
        for y in 0...r { for x in 0...c {
            let p = o + u * (Double(x) / Double(c)) + v * (Double(y) / Double(r)) + n * 0.002 * sin(Double(x * 13 + y * 7))
            s.positions.append(F3(Float(p.x), Float(p.y), Float(p.z))); s.normals.append(F3(Float(n.x), Float(n.y), Float(n.z))); s.colours.append(SIMD4(200, 180, 160, 255))
        } }
        for y in 0..<r { for x in 0..<c {
            let a = first + UInt32(y * (c + 1) + x), b = a + 1, d = a + UInt32(c + 1)
            s.triangles += [a, b, d, b, d + 1, d]
        } }
    }
    /// Couloir de 8 × 3 m avec un renfoncement : sol et murs.
    private func corridor() -> Skin {
        var s = Skin()
        sheet(&s, V3(0, 0, 0), V3(8, 0, 0), V3(0, 0, 3), V3(0, 1, 0))
        sheet(&s, V3(0, 0, 0), V3(8, 0, 0), V3(0, 2.4, 0), V3(0, 0, 1)); sheet(&s, V3(0, 0, 3), V3(8, 0, 0), V3(0, 2.4, 0), V3(0, 0, -1))
        sheet(&s, V3(0, 0, 0), V3(0, 0, 3), V3(0, 2.4, 0), V3(1, 0, 0)); sheet(&s, V3(8, 0, 0), V3(0, 0, 3), V3(0, 2.4, 0), V3(-1, 0, 0))
        // Un pilier au milieu : de quoi se caler dans tous les sens.
        sheet(&s, V3(4, 0, 0.6), V3(0.4, 0, 0), V3(0, 2.4, 0), V3(0, 0, 1)); sheet(&s, V3(4.4, 0, 0), V3(0, 0, 0.6), V3(0, 2.4, 0), V3(1, 0, 0)); sheet(&s, V3(4, 0, 0), V3(0, 0, 0.6), V3(0, 2.4, 0), V3(-1, 0, 0))
        return s
    }
    private let far = F3(repeating: 99)

    func testTwoHalvesAreJoinedToTheMillimetre() throws {
        let s = corridor(), a = s.cropped(low: -far, high: F3(5.2, 99, 99)), true_ = Joiner.Motion(yaw: 1.1, shift: V3(3, -0.4, 2))
        // Le second scan a son propre repère : on lui applique l'inverse du mouvement cherché.
        var b = s.cropped(low: F3(3.4, -99, -99), high: far)
        let back = Joiner.Motion(yaw: -true_.yaw)
        for i in b.positions.indices {
            let p = b.positions[i], n = b.normals[i], q = back.turned(V3(Double(p.x), Double(p.y), Double(p.z)) - true_.shift), m = back.turned(V3(Double(n.x), Double(n.y), Double(n.z)))
            b.positions[i] = F3(Float(q.x), Float(q.y), Float(q.z)); b.normals[i] = F3(Float(m.x), Float(m.y), Float(m.z))
        }
        // Montrés au doigt, à quelques centimètres près.
        let spots = [V3(3.6, 1.2, 0), V3(5, 1, 3)], taps = [V3(0.04, 0.02, 0), V3(-0.03, 0.05, 0.02)]
        let start = try Joiner.start(spots, zip(spots, taps).map { back.turned($0 + $1 - true_.shift) })
        XCTAssertGreaterThan(norm(start.applied(to: back.turned(V3(6, 0, 1) - true_.shift)) - V3(6, 0, 1)), 0.01, "le départ doit être imparfait")
        let j = Joiner(a, b), m = try j.refined(start)
        for p in [V3(3.5, 0, 0), V3(8, 2, 3), V3(5, 1, 1.5)] { XCTAssertLessThan(norm(m.motion.applied(to: back.turned(p - true_.shift)) - p), 0.004) }
        XCTAssertLessThan(m.gap, 0.004); XCTAssertFalse(m.isLoose); XCTAssertGreaterThan(m.common, 8)
        let whole = j.merged(m)
        XCTAssertEqual(whole.area, s.area, accuracy: s.area * 0.02, "rien en double, rien qui manque")
        XCTAssertEqual(whole.bounds.max.x, 8, accuracy: 0.01); XCTAssertEqual(whole.positions.count, whole.colours.count); XCTAssertLessThan(Int(whole.triangles.max()!), whole.positions.count)
        // Une photo du second scan suit sa surface.
        let v = ExampleRoom().photo(3, width: 32, height: 24).view, w = m.motion.applied(to: v)
        XCTAssertLessThan(norm(w.camera.pose.center - m.motion.applied(to: v.camera.pose.center)), 1e-5)
    }
    /// Le couloir sans son pilier ni ses bouts : rien n'empêche de glisser, l'app doit le dire.
    func testSlidingIsReported() throws {
        var s = Skin()
        sheet(&s, V3(0, 0, 0), V3(5, 0, 0), V3(0, 0, 2), V3(0, 1, 0)); sheet(&s, V3(0, 0, 0), V3(5, 0, 0), V3(0, 2, 0), V3(0, 0, 1))
        let m = try Joiner(s, s).refined(.init())
        XCTAssertTrue(m.isLoose)
        XCTAssertLessThan(norm(m.motion.shift), 0.01, "les points montrés le retiennent")
    }
    func testWrongPointsAreRefused() throws {
        XCTAssertThrowsError(try Joiner.start([.zero, V3(0.1, 0, 0)], [.zero, V3(0.1, 0, 0)])) { XCTAssertEqual($0 as? Joiner.Problem, .close) }
        XCTAssertThrowsError(try Joiner.start([.zero, V3(3, 0, 0)], [.zero, V3(2, 0, 0)])) { guard case .different? = $0 as? Joiner.Problem else { return XCTFail("\($0)") } }
        let s = corridor()
        XCTAssertThrowsError(try Joiner(s, s).refined(.init(yaw: 0, shift: V3(40, 0, 0)))) { XCTAssertEqual($0 as? Joiner.Problem, .apart) }
    }
    func testJoinedScanKeepsPhotosAndNotesOfBoth() throws {
        let root = URL.temporaryDirectory.appending(path: "reunis-\(UUID())"), archive = SurveyArchive(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let v = Volume(voxel: 0.05)
        ExampleRoom().scan(into: v)
        let s = v.skin()
        var a = Capture(name: "Un", skin: s, voxel: 0.05), b = Capture(name: "Deux", skin: s, voxel: 0.05)
        a.scale = 1.01; b.scale = 1.01
        for (c, n) in [(a, 3), (b, 4)] {
            try archive.save(c, s)
            let shots = try (0..<n).map { i in let u = root.appending(path: "\(i).tmp"); try Data([UInt8(n), UInt8(i)]).write(to: u); return u }
            try archive.take(photos: shots, (0..<n).map { ExampleRoom().photo($0, width: 32, height: 24).view }, for: c.id)
            try archive.save([Pin(title: c.name, place: V3(1, 1, 1))], on: .scan(c.id))
        }
        let both = Capture(name: "Un + Deux", skin: s, voxel: 0.05), m = Joiner.Motion(yaw: 0, shift: V3(1, 0, 0))
        try archive.save(both, s, joining: a, b, m)
        XCTAssertEqual(archive.viewpoints(both.id).count, 7); XCTAssertEqual(try Data(contentsOf: archive.photo(both.id, 4)), Data([4, 1]))
        XCTAssertEqual(archive.pins(on: .scan(both.id)).map(\.title).sorted(), ["Deux", "Un"])
        XCTAssertEqual(archive.pins(on: .scan(both.id)).map(\.place.x).sorted(), [1.01, 2.01], accuracy: 1e-9)
        let few = Capture(name: "Peu", skin: s, voxel: 0.05)
        try archive.save(few, s, joining: a, b, m, most: 3)
        XCTAssertLessThanOrEqual(archive.viewpoints(few.id).count, 3); XCTAssertGreaterThan(archive.viewpoints(few.id).count, 1)
    }
}
