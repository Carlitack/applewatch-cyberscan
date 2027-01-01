import Foundation
@testable import Survey
import XCTest

/// Murs en double retirés, trous sûrs complétés, ouvertures laissées ouvertes.
final class RebuildTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    override func setUpWithError() throws { folder = URL.temporaryDirectory.appending(path: "suite-\(UUID())"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private let voxel: Float = 0.04
    private var room: ExampleRoom { var r = ExampleRoom(); r.ball = nil; return r }
    /// Carré de 80 cm au milieu du mur du fond, en x = 3.
    private func isInPatch(_ y: Double, _ z: Double) -> Bool { abs(y - 1.2) < 0.4 && abs(z - 1.3) < 0.4 }
    private func isInPatch(_ p: F3) -> Bool { abs(p.x - 3) < 0.1 && isInPatch(Double(p.y), Double(p.z)) }

    /// La pièce scannée. `change` : ce que devient la profondeur d'un rayon qui touche le carré.
    /// `gaze` : images de plus, qui fixent le carré.
    private func scanned(gaze: Int = 0, _ change: ((Float) -> Float)? = nil) throws -> (skin: Skin, footage: Footage) {
        let v = Volume(voxel: voxel), u = folder.appending(path: "\(UUID()).cwim"), w = FootageWriter(u)
        let more = (0..<gaze).map { i in room.frame(from: V3(0.9 + Double(i % 3) * 0.1, 1.2 + Double(i % 2) * 0.1, 1.2 + Double(i % 4) * 0.07), yaw: 0, pitch: 0, noise: 0.006, seed: 100 + i) }
        for raw in (0..<ExampleRoom.count).map({ room.frame($0) }) + more {
            var f = raw
            if let change {
                for y in 0..<f.height { for x in 0..<f.width {
                    let k = y * f.width + x, p = f.camera.point(u: Double(x), v: Double(y), depth: Double(f.depth[k]))
                    if abs(p.x - 3) < 0.05, isInPatch(p.y, p.z) { f.depth[k] = change(f.depth[k]) }
                } }
            }
            v.add(f)
            XCTAssertTrue(try w.append(f, isFresh: false))
        }
        return (v.skin().finished(voxel: voxel), try XCTUnwrap(Footage(contentsOf: u)))
    }
    private func added(_ s: Skin) -> [F3] { s.positions.indices.filter { s.colours[$0].w == Skin.rebuiltMark }.map { s.positions[$0] } }
    /// Points ajoutés bien à l'intérieur du carré.
    private func inside(_ s: Skin, _ r: Float = 0.3) -> Int { added(s).filter { isNear($0, r) }.count }
    private func isNear(_ p: F3, _ r: Float) -> Bool { let x = abs(p.x - 3), y = abs(p.y - 1.2), z = abs(p.z - 1.3); return x < 0.1 && y < r && z < r }

    func testAHiddenPieceOfWallIsRebuiltInPlace() throws {
        let (whole, footage) = try scanned(), cut = whole.kept { !self.isInPatch(whole.positions[$0]) }
        let r = cut.rebuilt(voxel: voxel, footage: footage)
        XCTAssertGreaterThan(inside(r), 20)
        // Tout ce qui est ajouté est sur un mur, au sol ou au plafond.
        let size = room.size
        for p in added(r) {
            let q = V3(p)
            var d = Double.infinity
            for k in 0..<3 { d = min(d, abs(q[k]), abs(q[k] - size[k])) }
            XCTAssertLessThan(d, 0.02, "\(p)")
            for k in 0..<3 { XCTAssertGreaterThan(q[k], -0.12); XCTAssertLessThan(q[k], size[k] + 0.12) }
        }
        // Ce qui a été vu ne bouge pas, et les faces ajoutées regardent la pièce.
        XCTAssertEqual(Array(r.positions.prefix(cut.positions.count)), cut.positions); XCTAssertEqual(Array(r.triangles.prefix(cut.triangles.count)), cut.triangles)
        let middle = F3(1.5, 1.2, 1.3)
        for i in stride(from: cut.triangles.count, to: r.triangles.count, by: 3) {
            let a = r.positions[Int(r.triangles[i])], b = r.positions[Int(r.triangles[i + 1])], c = r.positions[Int(r.triangles[i + 2])]
            XCTAssertGreaterThan(dotted(crossed(b - a, c - a), middle - a), 0)
        }
        XCTAssertGreaterThan(r.rebuiltArea, 0.6); XCTAssertEqual(cut.rebuiltArea, 0); XCTAssertEqual(r.area, cut.area + r.rebuiltArea, accuracy: 0.001)
        XCTAssertEqual(r, cut.rebuilt(voxel: voxel, footage: footage), "deux fois le même résultat")
        // Une porte reconnue à cet endroit, ou aucune image pour le prouver : le trou reste.
        let door = RoomScan.Surface(kind: .opening(.door), pose: Pose(x: V3(0, 0, 1), y: V3(0, 1, 0), z: V3(-1, 0, 0), center: V3(3, 1.2, 1.3)), width: 0.8, height: 0.8)
        XCTAssertEqual(inside(cut.rebuilt(voxel: voxel, scan: RoomScan(name: nil, surfaces: [door], objects: []), footage: footage)), 0)
        XCTAssertEqual(inside(cut.rebuilt(voxel: voxel)), 0)
    }
    /// La même chose dans une pièce de travers.
    func testATurnedRoomIsRebuiltToo() throws {
        let (whole, _) = try scanned(), cut = whole.kept { !self.isNear(whole.positions[$0], 0.2) }
        let r = cut.turned(0.5).rebuilt(voxel: voxel).turned(-0.5)
        XCTAssertGreaterThan(added(r).filter { isNear($0, 0.15) && abs($0.x - 3) < 0.02 }.count, 4)
    }
    /// Une ouverture laisse passer le LiDAR ; une vitre l'égare. Ni l'une ni l'autre n'est bouchée.
    func testAnOpeningStaysOpen() throws {
        let through: (Float) -> Float = { $0 + 2 }, lost: (Float) -> Float = { _ in 0 }
        for (name, change) in [("passage", through), ("vitre", lost)] {
            let (s, footage) = try scanned(change)
            XCTAssertEqual(inside(s), 0, name)
            XCTAssertEqual(inside(s.rebuilt(voxel: voxel, footage: footage)), 0, name)
        }
    }
    /// Un miroir ou une vitre montre une fausse pièce derrière le mur. Une porte ouverte en montre une vraie, et une niche aussi.
    func testWhatIsSeenThroughAWallIsRemoved() throws {
        func opening(_ k: FloorPlan.Opening.Kind) -> RoomScan.Surface { .init(kind: .opening(k), pose: Pose(x: V3(0, 0, 1), y: V3(0, 1, 0), z: V3(-1, 0, 0), center: V3(3, 1.2, 1.3)), width: 0.9, height: 0.9) }
        func beyond(_ s: Skin) -> Int { s.positions.filter { $0.x > 3.3 }.count }
        func with(_ o: [RoomScan.Surface]) -> [RoomScan] { var r = room.scan; r.surfaces += o; return [r] }
        let (far, footage) = try scanned(gaze: 12) { $0 + 1.3 }, seen = beyond(far)
        XCTAssertGreaterThan(seen, 50)
        for (name, o) in [("miroir", []), ("vitre", [opening(.window)])] {
            let r = far.cleared(with(o), footage: footage)
            XCTAssertLessThan(beyond(r) * 5, seen, name)
            XCTAssertEqual(r.positions.filter { $0.x < 3.05 }.count, far.positions.filter { $0.x < 3.05 }.count, "\(name) : la pièce reste entière")
        }
        XCTAssertEqual(far.cleared(with([opening(.door)]), footage: footage), far); XCTAssertEqual(far.cleared(with([]), footage: nil), far); XCTAssertEqual(far.cleared([], footage: footage), far)
        let (niche, film) = try scanned(gaze: 12) { $0 + 0.5 }
        XCTAssertGreaterThan(beyond(niche), 50)
        XCTAssertEqual(niche.cleared(with([]), footage: film), niche)
        // Une pièce sans reflet n'y perd rien.
        let (whole, clean) = try scanned()
        XCTAssertEqual(whole.cleared(with([]), footage: clean), whole)
    }
    func testNothingIsInventedFromAlmostNothing() {
        XCTAssertEqual(Skin().rebuilt(voxel: 0.01), Skin()); XCTAssertEqual(Skin().single(voxel: 0.01), Skin())
    }

    /// Feuille verticale au centimètre, en x donné.
    private func sheet(_ x: Float, _ quality: UInt8, z: ClosedRange<Int>, facing: Float = 1) -> Skin {
        var s = Skin()
        let wide = z.count, tall = 100
        for j in 0..<tall { for i in z { let y = Float(j) * 0.01, w = Float(i) * 0.01; s.positions.append(F3(x, y, w)); s.normals.append(F3(facing, 0, 0)); s.colours.append(SIMD4(200, 200, 200, quality)) } }
        for j in 0..<(tall - 1) { for i in 0..<(wide - 1) {
            let a = UInt32(j * wide + i), b = a + 1, c = a + UInt32(wide)
            s.triangles += facing > 0 ? [a, c, b, b, c, c + 1] : [a, b, c, b, c + 1, c]
        } }
        return s
    }
    private func both(_ a: Skin, _ b: Skin) -> Skin {
        var s = a
        s.positions += b.positions; s.normals += b.normals; s.colours += b.colours; s.triangles += b.triangles.map { $0 + UInt32(a.positions.count) }
        return s
    }
    func testTheWorseOfTwoLayersGoes() {
        let good = sheet(0, 255, z: 0...150)
        for gap in [Float(-0.09), -0.05, 0.05, 0.09] {
            let r = both(good, sheet(gap, 50, z: 40...110)).single(voxel: 0.01)
            XCTAssertEqual(r.positions.count, good.positions.count, "\(gap)"); XCTAssertTrue(r.positions.allSatisfy { $0.x == 0 }); XCTAssertEqual(r.triangles.count, good.triangles.count)
        }
        // Aussi bien vues l'une que l'autre, dos à dos comme une cloison, ou plus écartées : rien n'est retiré.
        for other in [sheet(0.06, 240, z: 40...110), sheet(-0.07, 50, z: 40...110, facing: -1), sheet(0.2, 50, z: 40...110)] {
            let s = both(good, other)
            XCTAssertEqual(s.single(voxel: 0.01), s)
        }
    }
}
