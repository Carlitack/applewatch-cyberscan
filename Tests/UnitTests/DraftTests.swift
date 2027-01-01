import Foundation
@testable import Survey
import XCTest

final class DraftTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    override func setUpWithError() throws { folder = URL.temporaryDirectory.appending(path: "brouillon-\(UUID())"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func gaps(_ s: Skin, _ b: ExampleRoom) -> [Double] {
        s.positions.map { p in
            let q = V3(Double(p.x), Double(p.y), Double(p.z)), walls = (0..<3).flatMap { [abs(q[$0]), abs(q[$0] - b.size[$0])] }.min()!
            return b.ball.map { min(walls, abs(norm(q - $0.0) - $0.1)) } ?? walls
        }.sorted()
    }

    /// Coupé au milieu, relu, continué : le résultat est celui d'un scan d'une traite.
    func testInterruptedScanContinuesAsIfNothingHappened() throws {
        let box = ExampleRoom(), whole = Volume(voxel: 0.03), half = Volume(voxel: 0.03), file = folder.appending(path: "volume.cwvol")
        for i in 0..<ExampleRoom.count { whole.add(box.frame(i)); if i < 18 { half.add(box.frame(i)) } }
        try half.write(to: file)
        let back = try Volume(contentsOf: file)
        XCTAssertEqual(back.voxel, half.voxel); XCTAssertEqual(back.reach, half.reach); XCTAssertEqual(back.frames, 18)
        XCTAssertEqual(back.skin().positions, half.skin().positions); XCTAssertEqual(back.skin().triangles, half.skin().triangles)
        XCTAssertEqual(back.updates().reduce(0) { $0 + $1.skin.triangles.count }, half.skin().triangles.count, "l'aperçu doit tout redessiner")
        for i in 18..<ExampleRoom.count { back.add(box.frame(i)) }
        let a = whole.skin(), b = back.skin()
        XCTAssertEqual(a.triangles.count, b.triangles.count); XCTAssertEqual(a.positions, b.positions)
        let far = zip(a.colours, b.colours).map { max(abs(Int($0.x) - Int($1.x)), abs(Int($0.y) - Int($1.y)), abs(Int($0.z) - Int($1.z))) }.max() ?? 99
        XCTAssertLessThan(far, 8)
        // Un second enregistrement remplace le premier, sans laisser de reste.
        try back.write(to: file)
        XCTAssertEqual(try Volume(contentsOf: file).frames, 36)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["volume.cwvol"])
    }

    func testDamagedDraftIsRefused() throws {
        let box = ExampleRoom(), v = Volume(voxel: 0.05), file = folder.appending(path: "volume.cwvol")
        for i in 0..<6 { v.add(box.frame(i)) }
        try v.write(to: file)
        let good = try Data(contentsOf: file)
        func check(_ d: Data, line: UInt = #line) throws { try d.write(to: file); XCTAssertThrowsError(try Volume(contentsOf: file), line: line) }
        try check(Data()); try check(good.prefix(good.count / 2)); try check(good.dropLast()); try check(good + Data([0]))
        var bad = good; bad[21] = 0xFF; try check(bad)
        bad = good; bad[0] = 0; try check(bad)
        bad = good; bad[24 + 12] ^= 0xFF; try check(bad)
        // Un bloc présent deux fois.
        bad = good.prefix(20); withUnsafeBytes(of: UInt32(2).littleEndian) { bad.append(contentsOf: $0) }
        let empty = Data(count: 12 + 128); try check(bad + empty + empty + Data("FIN\n".utf8))
        try good.write(to: file); XCTAssertNoThrow(try Volume(contentsOf: file))
    }

    /// À la reprise, le téléphone se repère à quelques centimètres près : les nouvelles images reviennent sur la surface.
    func testNewImagesAreBroughtBackOntoTheScan() throws {
        let box = ExampleRoom(), v = Volume(voxel: 0.01)
        for i in 0..<18 { v.add(box.frame(i)) }
        var wrong = Nudge(); wrong.add(turn: V3(0.006, 0.02, -0.004), move: V3(0.05, -0.02, -0.04), around: V3(1, 1, 1))
        let late = (18..<26).map { i -> DepthFrame in var f = box.frame(i); f.camera.pose = wrong.applied(to: f.camera.pose); return f }
        let r = try XCTUnwrap(v.settle(late))
        XCTAssertLessThan(r.gap, 0.004); XCTAssertGreaterThan(r.share, 0.35)
        for (i, f) in late.enumerated() { XCTAssertLessThan(norm(r.nudge.applied(to: f.camera.pose).center - box.frame(18 + i).camera.pose.center), 0.003) }
        // Une autre pièce n'est jamais prise pour celle-ci.
        var other = ExampleRoom(); other.size = V3(4.1, 2.9, 3.7); other.ball = nil
        XCTAssertNil(v.settle((18..<26).map { other.frame($0) }))
        XCTAssertNil(v.settle([]))
    }

    /// Le brouillon survit à une coupure, se termine en scan, et le scan se complète un autre jour sans être touché.
    func testDraftBecomesAScanThatCanBeCompleted() throws {
        let box = ExampleRoom(), v = Volume(voxel: 0.05), a = SurveyArchive(directory: folder)
        XCTAssertNil(a.draft())
        try a.startDraft()
        XCTAssertNil(a.draft(), "un dossier vide n'est pas un brouillon")
        for i in 0..<ExampleRoom.count { v.add(box.frame(i)) }
        var d = Draft(fineness: "room", elapsed: 12, area: 30, views: (0..<4).map { box.photo($0).view })
        for i in 0..<3 { try Data([UInt8(i)]).write(to: a.draftPhoto(i)) }
        try v.write(to: a.draftVolume); try Data([7]).write(to: a.draftMap); try a.save(d); try a.save(draftRooms: [box.scan])
        XCTAssertEqual(a.draft()?.views.count, 3, "la quatrième photo n'a pas eu le temps d'être écrite")
        XCTAssertEqual(try a.load().count, 0); XCTAssertEqual(try a.loadCaptures().count, 0)
        // Terminé.
        d = try XCTUnwrap(a.draft())
        let s = v.skin().cleaned(), angle = s.wallAngle, c = Capture(name: "Pièce", skin: s.turned(-angle), voxel: 0.05, turn: -angle)
        try a.save(c, s.turned(-angle))
        try a.take(photos: (0..<3).map { a.draftPhoto($0) }, d.views.map { $0.turned(-angle) }, for: c.id)
        XCTAssertFalse(a.canExtend(c.id))
        try a.closeDraft(into: c.id)
        XCTAssertNil(a.draft()); XCTAssertTrue(a.canExtend(c.id)); XCTAssertFalse(FileManager.default.fileExists(atPath: a.draftFolder.path))
        // Complété plus tard : les positions reviennent dans le repère du volume.
        let e = try a.extend(c, fineness: "room")
        XCTAssertEqual(e.source, c.id); XCTAssertEqual(a.draft()?.views.count, 3)
        for (x, y) in zip(e.views, d.views) { XCTAssertLessThan(norm(x.camera.pose.center - y.camera.pose.center), 1e-5); XCTAssertLessThan(norm(x.camera.pose.x - y.camera.pose.x), 1e-5) }
        XCTAssertEqual(try Volume(contentsOf: a.draftVolume).frames, 36); XCTAssertEqual(try Data(contentsOf: a.draftPhoto(2)), Data([2]))
        XCTAssertEqual(a.loadDraftRooms().first?.surfaces.count, box.scan.surfaces.count, "les murs reviennent avec le volume")
        try a.deleteDraft()
        XCTAssertTrue(a.canExtend(c.id)); XCTAssertEqual(try a.loadSkin(c.id).positions.count, c.points); XCTAssertEqual(a.viewpoints(c.id).count, 3)
    }
}
