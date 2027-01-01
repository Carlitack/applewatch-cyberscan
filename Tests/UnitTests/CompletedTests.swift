import Foundation
@testable import Survey
import XCTest

/// Vitres, miroirs et surfaces à peine vues : complétés là où c'est sûr, sans toucher au reste.
final class CompletedTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    override func setUpWithError() throws { folder = URL.temporaryDirectory.appending(path: "suite-\(UUID())"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private let voxel: Float = 0.04
    private var room: ExampleRoom { var r = ExampleRoom(); r.ball = nil; return r }
    private func isInPatch(_ p: V3) -> Bool { abs(p.x - 3) < 0.05 && abs(p.y - 1.2) < 0.4 && abs(p.z - 1.3) < 0.4 }
    /// Points dans le carré de 80 cm du mur du fond, sans son bord.
    private func inside(_ s: Skin) -> Int { s.positions.filter { abs($0.x - 3) < 0.05 && abs($0.y - 1.2) < 0.3 && abs($0.z - 1.3) < 0.3 }.count }
    private func isNear(_ p: F3) -> Bool { abs(p.x - 3) < 0.1 && abs(p.y - 1.2) < 0.3 && abs(p.z - 1.3) < 0.3 }
    private func changed(_ raw: DepthFrame, _ change: (Int, inout DepthFrame, Bool) -> Void) -> DepthFrame {
        var f = raw
        for y in 0..<f.height { for x in 0..<f.width { let k = y * f.width + x; change(k, &f, isInPatch(raw.camera.point(u: Double(x), v: Double(y), depth: Double(raw.depth[k])))) } }
        return f
    }
    private var frames: [DepthFrame] { (0..<ExampleRoom.count).map { room.frame($0) } }
    /// La pièce, avec un carré du mur où la distance devient autre chose.
    /// `gaze` : images de plus, qui fixent le carré.
    private func volume(gaze: Int = 0, _ depth: @escaping (Float) -> Float) -> Volume {
        let v = Volume(voxel: voxel)
        var more: [DepthFrame] = []
        for i in 0..<gaze {
            let x: Double = 0.9 + Double(i % 3) * 0.1, y: Double = 1.2 + Double(i % 2) * 0.1, z: Double = 1.2 + Double(i % 4) * 0.07
            more.append(room.frame(from: V3(x, y, z), yaw: 0, pitch: 0))
        }
        for f in frames + more { v.add(changed(f) { k, f, isIn in if isIn { f.depth[k] = depth(f.depth[k]) } }) }
        return v
    }
    private var eyes: [DepthCamera] { frames.map(\.camera) }
    private func scan(_ more: [RoomScan.Surface] = []) -> [RoomScan] { var r = room.scan; r.surfaces += more; return [r] }
    private func opening(_ k: FloorPlan.Opening.Kind) -> RoomScan.Surface { .init(kind: .opening(k), pose: Pose(x: V3(0, 0, 1), y: V3(0, 1, 0), z: V3(-1, 0, 0), center: V3(3, 1.2, 1.3)), width: 0.9, height: 0.9) }

    func testAMirrorAndAPaneAreClosed() {
        let s = volume { _ in 0 }.skin().finished(voxel: voxel)
        XCTAssertEqual(inside(s), 0)
        for (name, more) in [("miroir", []), ("vitre", [opening(.window)]), ("baie vitrée", [opening(.door)])] {
            let r = s.completed(voxel: voxel, scans: scan(more), eyes: eyes)
            XCTAssertGreaterThan(inside(r), 40, name)
            // Ce qui était là ne bouge pas.
            XCTAssertEqual(Array(r.positions.prefix(s.positions.count)), s.positions); XCTAssertEqual(Array(r.triangles.prefix(s.triangles.count)), s.triangles)
            // Le plan ajouté est dans le mur, regarde la pièce, et se dit reconstitué.
            for i in stride(from: s.triangles.count, to: r.triangles.count, by: 3) where isNear(r.positions[Int(r.triangles[i])]) {
                let a = r.positions[Int(r.triangles[i])], n = crossed(r.positions[Int(r.triangles[i + 1])] - a, r.positions[Int(r.triangles[i + 2])] - a)
                XCTAssertLessThan(n.x, 0, name); XCTAssertEqual(a.x, 3, accuracy: 0.03, name); XCTAssertEqual(r.colours[Int(r.triangles[i])].w, Skin.rebuiltMark)
            }
            XCTAssertEqual(r.completed(voxel: voxel, scans: scan(more), eyes: eyes).triangles.count, r.triangles.count, "\(name) : rien de plus la seconde fois")
        }
        XCTAssertEqual(s.completed(voxel: voxel, scans: [], eyes: eyes), s); XCTAssertEqual(Skin().completed(voxel: voxel, scans: scan(), eyes: eyes), Skin())
    }
    func testARealOpeningStaysOpen() {
        let s = volume(gaze: 12) { $0 + 1.2 }.skin().finished(voxel: voxel), lost = volume { _ in 0 }.skin().finished(voxel: voxel)
        XCTAssertGreaterThan(s.positions.filter { $0.x > 3.3 }.count, 50)
        for more in [[], [opening(.door)], [opening(.opening)]] { XCTAssertLessThan(inside(s.completed(voxel: voxel, scans: scan(more), eyes: eyes)), 25) }
        XCTAssertLessThan(inside(lost.completed(voxel: voxel, scans: scan([opening(.opening)]), eyes: eyes)), 5, "un passage reconnu n'est jamais fermé")
    }
    /// Un endroit sombre, vu quatre fois sans certitude.
    private var dim: Volume {
        let v = volume { _ in 0 }
        for i in 0..<4 { v.add(changed(room.frame(from: V3(0.9, 1.2, 1.2 + Double(i) * 0.05), yaw: 0, pitch: 0)) { k, f, isIn in f.confidence[k] = 1; if !isIn { f.depth[k] = 0 } }) }
        return v
    }
    func testBarelySeenSurfaceIsKept() {
        let v = dim, s = v.skin().finished(voxel: voxel)
        XCTAssertEqual(inside(s), 0)
        let r = s.completed(voxel: voxel, volume: v, scans: [], eyes: eyes)
        XCTAssertGreaterThan(inside(r), 100)
        XCTAssertEqual(Array(r.positions.prefix(s.positions.count)), s.positions)
        XCTAssertEqual(s.completed(voxel: voxel, volume: v, scans: [], eyes: []), s, "sans photo, rien ne le confirme")
        // Tout ce qui s'ajoute à une pièce sans défaut est sur ses murs, son sol ou son plafond.
        let whole = volume { $0 }, w = whole.skin().finished(voxel: voxel)
        let size = room.size, more = w.completed(voxel: voxel, volume: whole, scans: scan(), eyes: eyes)
        for p in more.positions.dropFirst(w.positions.count) {
            let q = V3(p)
            var d = Double.infinity
            for k in 0..<3 { d = min(d, abs(q[k]), abs(q[k] - size[k])); XCTAssertGreaterThan(q[k], -0.1); XCTAssertLessThan(q[k], size[k] + 0.1) }
            XCTAssertLessThan(d, 0.05, "\(p)")
        }
    }
    func testKeptScanIsCompletedOnce() throws {
        let a = SurveyArchive(directory: folder), v = dim, s = v.skin().finished(voxel: voxel), turn: Float = 0.4, n = eyes.count
        try a.startDraft()
        try v.write(to: a.draftVolume); try a.save(draftMap: Data([1])); try a.save(draftRooms: scan())
        let views = eyes.map { Viewpoint(camera: $0, width: 128, height: 96) }
        for i in 0..<n { try Data([1]).write(to: a.draftPhoto(i)) }
        try a.save(Draft(fineness: "room", views: views))
        let c = Capture(name: "Pièce", skin: s.turned(turn), voxel: Double(voxel), turn: turn)
        try a.save(c, s.turned(turn)); try a.take(photos: (0..<n).map { a.draftPhoto($0) }, views.map { $0.turned(turn) }, for: c.id); try a.closeDraft(into: c.id)
        let old = try a.loadSkin(c.id)
        XCTAssertTrue(a.awaitsCraft(c))
        try a.note(craft: c, isDone: false); XCTAssertTrue(a.awaitsCraft(c), "un essai interrompu se reprend")
        let card = try XCTUnwrap(a.complete(c)), new = try a.loadSkin(c.id)
        XCTAssertEqual(card.points, new.positions.count); XCTAssertEqual(card.id, c.id)
        XCTAssertGreaterThan(inside(new.turned(-turn)), 100); XCTAssertEqual(Array(new.positions.prefix(old.positions.count)), old.positions)
        XCTAssertNil(try a.complete(c), "rien de plus la seconde fois")
        try a.note(craft: c, isDone: false); XCTAssertFalse(a.awaitsCraft(c), "deux essais, pas trois")
        a.forgetCraft(c); XCTAssertTrue(a.awaitsCraft(c))
        try a.note(craft: c, isDone: true); XCTAssertFalse(a.awaitsCraft(c))
        try FileManager.default.removeItem(at: a.photo(c.id, 0)); a.forgetCraft(c); XCTAssertFalse(a.awaitsCraft(c), "sans toutes ses photos, rien à refaire")
    }
}
