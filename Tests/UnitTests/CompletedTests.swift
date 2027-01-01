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
    /// Un sol carrelé de 4 m, troué au milieu, avec ou sans meuble au-dessus.
    private func ground(hole: Float, table: Bool, tint: (F3) -> SIMD4<UInt8> = { _ in SIMD4(100, 80, 60, 200) }) -> Skin {
        var s = Skin()
        let n = 81
        func sheet(_ y: Float, _ keep: (F3) -> Bool) {
            let first = UInt32(s.positions.count)
            for j in 0..<n { for i in 0..<n { let p = F3(Float(i) * 0.05, y, Float(j) * 0.05); s.positions.append(p); s.normals.append(F3(0, 1, 0)); s.colours.append(tint(p)) } }
            for j in 0..<(n - 1) { for i in 0..<(n - 1) where keep(F3(Float(i) * 0.05 + 0.025, y, Float(j) * 0.05 + 0.025)) {
                let a = first + UInt32(j * n + i), w = UInt32(n)
                s.triangles += [a, a + w, a + 1, a + 1, a + w, a + w + 1]
            } }
        }
        func isIn(_ p: F3) -> Bool { abs(p.x - 2) < hole / 2 && abs(p.z - 2) < hole / 2 }
        sheet(0) { !isIn($0) }
        if table { sheet(0.7) { isIn($0) } }
        // Seuls les points utilisés restent.
        let used = Set<UInt32>(s.triangles)
        return s.kept { used.contains(UInt32($0)) }
    }
    private var floor: [RoomScan] { [RoomScan(name: nil, surfaces: [.init(kind: .floor, pose: Pose(x: V3(1, 0, 0), y: V3(0, 0, -1), z: V3(0, 1, 0), center: V3(3, 0, 2)), width: 6, height: 4)], objects: [])] }
    func testFloorContinuesUnderFurnitureOnly() {
        let eye = [DepthCamera(pose: Pose(x: V3(1, 0, 0), y: V3(0, 0, -1), z: V3(0, 1, 0), center: V3(2, 1.6, 2)), fx: 100, fy: 100, cx: 64, cy: 48)]
        func middle(_ s: Skin) -> [Int] { s.positions.indices.filter { abs(s.positions[$0].y) < 0.03 && abs(s.positions[$0].x - 2) < 0.4 && abs(s.positions[$0].z - 2) < 0.4 } }
        let s = ground(hole: 2, table: true) { p in p.x < 2 ? SIMD4(200, 40, 40, 200) : SIMD4(40, 40, 200, 200) }, r = s.completed(voxel: 0.02, scans: floor, eyes: eye)
        XCTAssertEqual(middle(s).count, 0); XCTAssertGreaterThan(middle(r).count, 100, "sous la table")
        XCTAssertEqual(Array(r.positions.prefix(s.positions.count)), s.positions)
        XCTAssertLessThan(r.bounds.max.x, 4.1, "rien au-delà de ce qui a été vu")
        for i in stride(from: s.triangles.count, to: r.triangles.count, by: 3) {
            let a = r.positions[Int(r.triangles[i])], b = r.positions[Int(r.triangles[i + 1])], c = r.positions[Int(r.triangles[i + 2])]
            XCTAssertGreaterThan(crossed(b - a, c - a).y, 0); XCTAssertEqual(r.colours[Int(r.triangles[i])].w, Skin.rebuiltMark)
        }
        // La teinte est celle du sol d'à côté.
        for i in s.positions.count..<r.positions.count { let p = r.positions[i], c = r.colours[i]; if p.x < 1.3 { XCTAssertGreaterThan(c.x, c.z) }; if p.x > 2.7 { XCTAssertGreaterThan(c.z, c.x) } }
        XCTAssertEqual(r.completed(voxel: 0.02, scans: floor, eyes: eye).triangles.count, r.triangles.count, "rien de plus la seconde fois")
        // Un grand vide sans meuble reste vide : personne ne l'a vu. Un petit trou se ferme.
        let bare = ground(hole: 2, table: false)
        XCTAssertEqual(middle(bare.completed(voxel: 0.02, scans: floor, eyes: eye)).count, 0)
        XCTAssertGreaterThan(middle(ground(hole: 0.5, table: false).completed(voxel: 0.02, scans: floor, eyes: eye)).count, 20)
    }
    func testJaggedEdgesAreEvened() {
        var s = Skin()
        // Une bande dont le bord avance et recule d'un centimètre.
        for i in 0..<100 { for (j, z) in [Float(0), 0.1, 0.2].enumerated() { s.positions.append(F3(Float(i) * 0.02, 0, j == 2 ? z + (i % 2 == 0 ? 0.01 : 0) : z)); s.normals.append(F3(0, 1, 0)); s.colours.append(SIMD4(1, 2, 3, 200)) } }
        for i in 0..<UInt32(99) { for j in 0..<UInt32(2) { let a = i * 3 + j, b = a + 3; s.triangles += [a, a + 1, b, b, a + 1, b + 1] } }
        let r = s.evened()
        func teeth(_ s: Skin) -> Float { (10..<90).map { abs(s.positions[$0 * 3 + 2].z - s.positions[$0 * 3 + 5].z) }.max() ?? 0 }
        XCTAssertGreaterThan(teeth(s), 0.009); XCTAssertLessThan(teeth(r), 0.002)
        XCTAssertEqual(r.triangles, s.triangles)
        for i in s.positions.indices { XCTAssertLessThan(length(r.positions[i] - s.positions[i]), 0.0151); if i % 3 == 1, i > 2, i < 297 { XCTAssertEqual(r.positions[i], s.positions[i], "l'intérieur ne bouge pas") } }
        XCTAssertEqual(Skin().evened(), Skin())
    }
    func testFurnitureShowsItsBackButWallsDoNot() {
        var p = Painting()
        // Un triangle dans le mur x = 3, un autre au milieu de la pièce, et un dernier au plafond.
        p.positions = [F3(3, 1, 1), F3(3, 2, 1), F3(3, 1, 2), F3(1, 1, 1), F3(1, 1.3, 1), F3(1, 1, 1.3), F3(1, 2.45, 1), F3(1.3, 2.45, 1), F3(1, 2.45, 1.3)]
        p.normals = .init(repeating: F3(0, 1, 0), count: 9); p.spots = .init(repeating: .zero, count: 9)
        p.triangles = [0, 2, 1, 3, 4, 5, 6, 7, 8]; p.pages = [0..<3, 3..<9]
        let wall = RoomScan.Surface(kind: .wall, pose: Pose(x: V3(0, 0, 1), y: V3(0, 1, 0), z: V3(-1, 0, 0), center: V3(3, 1.25, 1.5)), width: 3, height: 2.5)
        let low = crossed(p.positions[7] - p.positions[6], p.positions[8] - p.positions[6]).y
        if low > 0 { p.triangles[7] = 8; p.triangles[8] = 7 }
        let r = p.twoSided([RoomScan(name: nil, surfaces: [wall], objects: [])])
        XCTAssertEqual(r.pages, [0..<3, 3..<12]); XCTAssertEqual(Array(r.triangles[9..<12]), [3, 5, 4]); XCTAssertEqual(r.positions, p.positions)
        XCTAssertEqual(p.twoSided([]), p, "sans mur reconnu, rien ne change")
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
