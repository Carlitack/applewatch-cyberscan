import Foundation
@testable import Survey
import XCTest

/// Longueur au mètre ruban, images gardées et trajet redressé.
final class FootageTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    override func setUpWithError() throws { folder = URL.temporaryDirectory.appending(path: "trajet-\(UUID())"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    /// Deux tours de la pièce, en regardant les murs. `drift` : l'erreur de position de l'iPhone, qui grandit en marchant.
    private func walk(_ count: Int = 140, drift: Double) -> [(frame: DepthFrame, truth: Pose)] {
        let box = ExampleRoom()
        return (0..<count).map { i in
            let t = Double(i) / Double(count - 1), a = t * 4 * .pi, o = V3(1.5 + 0.55 * cos(a), 1.3 + 0.15 * sin(a * 3), 1.3 + 0.45 * sin(a))
            var f = box.frame(from: o, yaw: a + 0.4, pitch: -0.25 + 0.5 * sin(a * 1.5), noise: 0.002, seed: i)
            let truth = f.camera.pose
            var n = Nudge()
            n.add(turn: V3(0, 0.012, 0) * (t * drift), move: V3(0.035, 0.012, -0.03) * (t * drift), around: V3(1.5, 1.2, 1.3))
            f.camera.pose = n.applied(to: truth)
            return (f, truth)
        }
    }
    private func gap(_ s: Skin) -> Double {
        let size = ExampleRoom().size, ball = ExampleRoom().ball!
        let d = s.positions.map { p -> Double in
            let q = V3(Double(p.x), Double(p.y), Double(p.z))
            return min((0..<3).flatMap { [abs(q[$0]), abs(q[$0] - size[$0])] }.min()!, abs(norm(q - ball.centre) - ball.radius))
        }.sorted()
        return d[d.count * 9 / 10]
    }
    private func file(_ frames: [DepthFrame], fresh: Set<Int> = []) throws -> URL {
        let u = folder.appending(path: "images-\(UUID()).cwim"), w = FootageWriter(u)
        for (i, f) in frames.enumerated() { XCTAssertTrue(try w.append(f, isFresh: fresh.contains(i))) }
        return u
    }

    func testImagesAreReadBackAndContinuedAfterACut() throws {
        let box = ExampleRoom(), u = try file((0..<5).map { box.frame($0) }, fresh: [3])
        let whole = try Data(contentsOf: u)
        let f = try XCTUnwrap(Footage(contentsOf: u)), a = box.frame(2), b = f.frame(2)
        XCTAssertEqual(f.count, 5); XCTAssertEqual((0..<5).map { f.isFresh($0) }, [false, false, false, true, false])
        XCTAssertEqual(b.width, a.width); XCTAssertEqual(b.confidence, a.confidence); XCTAssertEqual(b.colour, a.colour)
        XCTAssertLessThan(zip(a.depth, b.depth).map { abs($0 - $1) }.max()!, 0.00051)
        XCTAssertLessThan(norm(a.camera.pose.center - b.camera.pose.center), 1e-6); XCTAssertEqual(a.camera.fx, b.camera.fx, accuracy: 1e-4)
        // L'app a été fermée au milieu d'une écriture : l'image coupée disparaît, la suite s'ajoute au bon endroit.
        try whole.dropLast(1000).write(to: u)
        let w = FootageWriter(u)
        XCTAssertEqual(w.count, 4)
        XCTAssertTrue(try w.append(box.frame(4), isFresh: false))
        XCTAssertEqual(try Data(contentsOf: u), whole)
        // Un autre format n'est pas mélangé.
        var other = box.frame(5); other.colour = []; other.colourWidth = 0; other.colourHeight = 0
        XCTAssertFalse(try w.append(other, isFresh: false)); XCTAssertEqual(w.count, 5)
        w.discard(); XCTAssertNil(Footage(contentsOf: u))
        try Data("autre chose".utf8).write(to: u); XCTAssertNil(Footage(contentsOf: u))
    }

    func testColoursAreAveragedDownToTheDepthSize() throws {
        var f = ExampleRoom().frame(0)
        let w = f.width, h = f.height
        f.colourWidth = w * 2; f.colourHeight = h * 2
        var colour: [UInt8] = []
        for i in 0..<(w * h * 4) {
            let red: UInt8 = i % 2 == 0 ? 10 : 30, row = i / (w * 2), blue: UInt8 = row % 2 == 0 ? 0 : 200
            colour += [red, 100, blue]
        }
        f.colour = colour
        let b = try XCTUnwrap(Footage(contentsOf: file([f]))).frame(0)
        XCTAssertEqual(b.colourWidth, w); XCTAssertEqual(Array(b.colour.prefix(6)), [20, 100, 100, 20, 100, 100]); XCTAssertEqual(b.colour.count, w * h * 3)
    }

    func testDriftIsCorrected() throws {
        let path = walk(drift: 1), v = Volume(voxel: 0.03, reach: 4.5)
        for p in path { v.add(p.frame) }
        let r = try XCTUnwrap(Footage(contentsOf: file(path.map(\.frame)))?.straightened(voxel: 0.03, reach: 4.5))
        let before = gap(v.skin().cleaned()), after = gap(r.skin)
        XCTAssertGreaterThan(before, 0.014); XCTAssertLessThan(after, before * 0.6)
        // Chaque image revient vers sa vraie place.
        func away(_ i: Int, _ p: Pose) -> Double { norm(p.center - path[i].truth.center) }
        let was = path.indices.map { away($0, path[$0].frame.camera.pose) }.max()!, now = path.indices.map { away($0, r.nudges[$0].applied(to: path[$0].frame.camera.pose)) }.max()!
        XCTAssertLessThan(now, was * 0.5)
    }

    /// Un appel coupe le scan : la suite repart 2 cm à côté. Le raccord n'est cherché qu'à cet endroit.
    func testAJumpAfterACutIsClosed() throws {
        var path = walk(drift: 0)
        for i in 70..<140 { path[i].frame.camera.pose.center += V3(0.02, 0, -0.015) }
        let r = try XCTUnwrap(Footage(contentsOf: file(path.map(\.frame), fresh: [70]))?.straightened(voxel: 0.03, reach: 4.5))
        let off = path.indices.map { norm(r.nudges[$0].applied(to: path[$0].frame.camera.pose).center - path[$0].truth.center) }
        XCTAssertLessThan(off.max()!, 0.008)
    }

    func testTooShortAPathIsLeftAlone() throws {
        XCTAssertNil(try Footage(contentsOf: file((0..<12).map { ExampleRoom().frame($0) }))?.straightened(voxel: 0.05, reach: 4.5))
    }

    // MARK: Mètre ruban

    private func room(_ k: Double = 1) -> Skin {
        let box = ExampleRoom(), v = Volume(voxel: 0.04)
        for i in 0..<ExampleRoom.count { v.add(box.frame(i)) }
        return v.skin().cleaned().scaled(k)
    }

    func testSpanIsStraightAcrossEvenWhenThePointsAreNot() throws {
        let s = room(), a = V3(0, 1.2, 1.3), b = V3(3, 1.35, 1.1)
        XCTAssertEqual(try XCTUnwrap(s.span(a, b)), 3, accuracy: 0.012)
        XCTAssertEqual(try XCTUnwrap(s.span(b, a)), 3, accuracy: 0.012)
        XCTAssertEqual(try XCTUnwrap(s.span(V3(1.2, 0, 0.7), V3(1.2, 2.4, 0.7))), 2.4, accuracy: 0.012)
        XCTAssertNil(s.span(a, V3(1.5, 1.2, 0)), "deux murs d'angle ne se font pas face")
        XCTAssertNil(s.span(a, V3(3, 2.3, 2.5)), "trop en biais")
        XCTAssertNil(s.span(V3(0, 0.02, 1.3), b), "au pied du mur, deux directions se mélangent")
        XCTAssertNil(s.span(V3(1.5, 1.2, 1.3), b), "rien à cet endroit")
    }

    func testTapeSetsTheSizeWithoutTouchingTheScan() throws {
        let a = SurveyArchive(directory: folder), raw = room(0.995), c = Capture(name: "Pièce", skin: raw, voxel: 0.04)
        try a.save(c, raw)
        let file = try Data(contentsOf: a.skin(c.id)), points = [V3(0, 1.2, 1.3), V3(2.985, 1.2, 1.2)]
        let r = try a.ruled(c, measured: 3, points, .distance)
        XCTAssertEqual(r.factor, 1 / 0.995, accuracy: 0.0025); XCTAssertEqual(r.shape, .scanned)
        XCTAssertEqual(r.realSize.x, c.size.x * r.factor, accuracy: 1e-9); XCTAssertEqual(r.realArea, c.area * r.factor * r.factor, accuracy: 1e-9)
        try a.save(r)
        XCTAssertEqual(try a.loadCaptures().first?.scale, r.scale); XCTAssertEqual(try Data(contentsOf: a.skin(c.id)), file)
        // Une seconde mesure part de la taille déjà réglée.
        let again = try a.ruled(r, measured: 3, points.map { $0 * r.factor }, .distance)
        XCTAssertEqual(again.factor, r.factor, accuracy: 1e-4)
        let back = try a.unruled(r)
        XCTAssertNil(back.scale); XCTAssertEqual(back.size, c.size)
        // Refus : trop court, ou écart impossible pour un LiDAR.
        XCTAssertThrowsError(try a.ruled(c, measured: 0.5, [V3(0, 1, 1), V3(0.5, 0.6, 1)], .distance)) { XCTAssertEqual($0 as? Capture.RulerError, .short) }
        XCTAssertThrowsError(try a.ruled(c, measured: 3.4, points, .distance)) { guard case .far = $0 as? Capture.RulerError else { return XCTFail("\($0)") } }
        XCTAssertThrowsError(try a.ruled(c, measured: 3, [points[0]], .distance))
        // Une fiche d'avant cette version se lit toujours.
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as? [String: Any]); old["scale"] = nil; old["isStraight"] = nil
        XCTAssertEqual(try JSONDecoder().decode(Capture.self, from: JSONSerialization.data(withJSONObject: old)).factor, 1)
    }

    /// De la fin du scan au réglage : la version redressée se prépare à côté, sert avec le mètre ruban, et se retire.
    func testStraightVersionIsUsedOnlyWithTheTape() throws {
        let a = SurveyArchive(directory: folder), path = walk(drift: 1), v = Volume(voxel: 0.04, reach: 4.5)
        try a.startDraft()
        let w = FootageWriter(a.draftFootage)
        for p in path { v.add(p.frame); XCTAssertTrue(try w.append(p.frame, isFresh: false)) }
        try v.write(to: a.draftVolume)
        let views = [0, 70, 139].map { i in var x = Viewpoint(camera: path[i].frame.camera, width: 128, height: 96); x.moment = i; return x }
        for i in views.indices { try Data([UInt8(i)]).write(to: a.draftPhoto(i)) }
        try a.save(Draft(fineness: "room", views: views))
        let s = v.skin().cleaned(), angle = -s.wallAngle, c = Capture(name: "Pièce", skin: s.turned(angle), voxel: 0.04, turn: angle)
        try a.save(c, s.turned(angle))
        try a.take(photos: views.indices.map { a.draftPhoto($0) }, views.map { $0.turned(angle) }, for: c.id)
        try a.closeDraft(into: c.id)
        XCTAssertTrue(a.awaitsStraight(c.id)); XCTAssertFalse(a.hasStraight(c.id)); XCTAssertFalse(a.awaitsStraight(UUID()))
        XCTAssertTrue(try a.straighten(c, reach: 4.5))
        XCTAssertFalse(a.awaitsStraight(c.id)); XCTAssertTrue(a.hasStraight(c.id))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: a.home(c.id, .straight).path)), ["scan.ply", "photos.json"], "les images sont effacées")
        XCTAssertEqual(try a.loadCaptures().first?.shape, .scanned)
        // Chaque photo suit la correction de son moment.
        for (i, x) in [0, 70, 139].enumerated() { XCTAssertLessThan(norm(a.viewpoints(c.id, .straight)[i].turned(-angle).camera.pose.center - path[x].truth.center), 0.02) }
        // Les deux versions se superposent : les points touchés sur l'une se retrouvent sur l'autre.
        let shown = try a.loadSkin(c.id), turned = { (p: V3) in Viewpoint(camera: DepthCamera(fx: 1, fy: 1, cx: 0, cy: 0, pose: Pose(x: .zero, y: .zero, z: .zero, center: p)), width: 1, height: 1).turned(angle).camera.pose.center }
        let ends = [V3(0, 1.2, 1.3), V3(3, 1.2, 1.3)].map(turned), r = try a.ruled(c, measured: 3, ends, .distance)
        XCTAssertEqual(r.shape, .straight); XCTAssertEqual(r.points, try a.loadSkin(c.id, .straight).positions.count); XCTAssertNotEqual(r.points, shown.positions.count)
        XCTAssertEqual(try XCTUnwrap(a.loadSkin(c.id, .straight).scaled(r.factor).span(ends[0], ends[1])), 3, accuracy: 0.002)
        try a.save(r)
        // La sauvegarde emporte les deux.
        let zip = folder.appending(path: "tout.zip"), other = SurveyArchive(directory: folder.appending(path: "ailleurs"))
        try a.backup(to: zip)
        XCTAssertEqual(try other.restore(from: zip).captures, 1)
        XCTAssertEqual(try other.loadCaptures().first, r); XCTAssertEqual(try other.loadSkin(c.id, .straight).positions, try a.loadSkin(c.id, .straight).positions); XCTAssertEqual(other.viewpoints(c.id, .straight).count, 3)
        let back = try a.unruled(r)
        XCTAssertEqual(back.shape, .scanned); XCTAssertEqual(back.points, c.points); XCTAssertNil(back.scale)
    }

    /// Un calcul arrêté par l'iPhone est repris une fois, puis abandonné ; un calcul suspendu garde ses images.
    func testStraighteningNeverLoops() async throws {
        let a = SurveyArchive(directory: folder), box = ExampleRoom(), skin = room()
        func prepared() throws -> Capture {
            try a.startDraft()
            let w = FootageWriter(a.draftFootage), c = Capture(name: "Pièce", skin: skin, voxel: 0.04)
            for i in 0..<ExampleRoom.count { _ = try w.append(box.frame(i), isFresh: false) }
            try a.save(c, skin); try a.save(Draft(fineness: "room")); try Volume(voxel: 0.04).write(to: a.draftVolume); try a.closeDraft(into: c.id)
            return c
        }
        let c = try prepared(), t = Task { while !Task.isCancelled { await Task.yield() }; return try a.straighten(c, reach: 4.5) }
        t.cancel()
        do { _ = try await t.value; XCTFail("suspendu") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(a.awaitsStraight(c.id))
        // Deux arrêts brutaux ont laissé leur trace.
        try Data(count: 2).write(to: a.home(c.id, .straight).appending(path: "essais"))
        XCTAssertFalse(try a.straighten(c, reach: 4.5)); XCTAssertFalse(a.awaitsStraight(c.id)); XCTAssertFalse(FileManager.default.fileExists(atPath: a.home(c.id, .straight).path))
        XCTAssertEqual(try a.loadSkin(c.id).positions.count, skin.positions.count)
    }
}
