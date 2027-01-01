@testable import Survey
import XCTest

final class PainterTests: XCTestCase {
    private static let room = ExampleRoom()
    /// Surface scannée et photos, faites une seule fois.
    private static let skin: Skin = { let v = Volume(voxel: 0.02); room.scan(into: v, noise: 0); return v.skin().cleaned() }()
    private static let shots = room.photos()
    private static func photo(_ s: (view: Viewpoint, rgb: [UInt8]), camera: DepthCamera? = nil) -> Photo { s.rgb.withUnsafeBufferPointer { Photo(camera: camera ?? s.view.camera, width: s.view.width, height: s.view.height, rgb: $0) } }
    private static let painted: (painting: Painting, pages: [[UInt8]]) = {
        var pages: [[UInt8]] = []
        let p = Painter(skin, photos: shots.map { photo($0) }).paint(skin.lightened(tolerance: 0.008), side: 1024, most: 6, picture: { shots[$0].rgb }, page: { pages.append($1) })
        return (p, pages)
    }()

    /// Distance à la vraie pièce, en mètres.
    private func gap(_ p: F3) -> Double {
        let q = V3(Double(p.x), Double(p.y), Double(p.z)), s = Self.room.size
        return min((0..<3).map { min(abs(q[$0]), abs(q[$0] - s[$0])) }.min()!, abs(norm(q - Self.room.ball!.centre) - Self.room.ball!.radius))
    }
    private func area(_ s: Skin) -> Double {
        stride(from: 0, to: s.triangles.count, by: 3).reduce(0) { let a = s.positions[Int(s.triangles[$1])], b = s.positions[Int(s.triangles[$1 + 1])], c = s.positions[Int(s.triangles[$1 + 2])]; return $0 + Double(length(crossed(b - a, c - a))) / 2 }
    }

    // MARK: Allègement

    func testLighterSkinKeepsShapeAndSize() {
        let s = Self.skin, l = s.lightened(tolerance: 0.008)
        XCTAssertLessThan(l.triangles.count * 4, s.triangles.count)
        XCTAssertEqual(area(l), area(s), accuracy: area(s) * 0.01)
        let before = s.positions.map(gap).sorted(), after = l.positions.map(gap).sorted()
        XCTAssertLessThan(after[after.count * 95 / 100], before[before.count * 95 / 100] + 0.002)
        XCTAssertEqual(l.normals.count, l.positions.count); XCTAssertEqual(l.colours.count, l.positions.count)
        XCTAssertTrue(l.triangles.allSatisfy { $0 < l.positions.count })
        XCTAssertTrue(l.normals.allSatisfy { abs(length($0) - 1) < 0.01 })
    }
    func testEmptySkinStaysEmpty() { XCTAssertTrue(Skin().lightened().triangles.isEmpty) }

    // MARK: Recalage

    /// Des photos décalées de quelques millimètres retrouvent leur place.
    func testShiftedPhotosComeBack() {
        let shifts = Self.shots.indices.map { i in V3(sin(Double(i) * 2.1), sin(Double(i) * 1.3 + 1), cos(Double(i) * 1.7)) * 0.007 }
        let p = Painter(Self.skin, photos: zip(Self.shots, shifts).map { s, d in var c = s.view.camera; c.pose.center += d; return Self.photo(s, camera: c) })
        let r = p.align()
        XCTAssertLessThan(r.after, r.before * 0.75, "\(r)")
        // Ce qui compte : chaque point de la surface tombe sur le bon pixel. Un petit glissement et une petite rotation s'y confondent.
        let points = stride(from: 0, to: Self.skin.positions.count, by: 97).map { Self.skin.positions[$0] }
        func miss(_ v: [DepthCamera]) -> Double {
            var gaps: [Float] = []
            for (a, s) in zip(v, Self.shots) {
                let e = Painter.Eye(a), t = Painter.Eye(s.view.camera)
                for p in points { let q = t.see(p), r = e.see(p); if q.z > 0.3, q.x > 0, q.y > 0, q.x < Float(s.view.width), q.y < Float(s.view.height) { gaps.append(hypot(q.x - r.x, q.y - r.y)) } }
            }
            return Double(gaps.sorted()[gaps.count / 2])
        }
        let was = miss(zip(Self.shots, shifts).map { var c = $0.view.camera; c.pose.center += $1; return c }), now = miss(p.viewpoints(Self.shots.map(\.view)).map(\.camera))
        XCTAssertGreaterThan(was, 1.2); XCTAssertLessThan(now, was * 0.5, "\(was) -> \(now) pixels")
    }
    /// Bien placées au départ, elles ne bougent pas.
    func testGoodPhotosStay() {
        let p = Painter(Self.skin, photos: Self.shots.map { Self.photo($0) })
        p.align()
        XCTAssertTrue(p.viewpoints(Self.shots.map(\.view)).allSatisfy { abs($0.gain - 1) < 0.1 && abs($0.lift) < 12 })
        for (a, b) in zip(p.viewpoints(Self.shots.map(\.view)), Self.shots) { XCTAssertLessThan(norm(a.camera.pose.center - b.view.camera.pose.center), 0.004) }
    }

    // MARK: Placage

    /// Le pixel posé au milieu de chaque triangle est celui de la vraie pièce.
    func testEveryFaceShowsTheRealColour() {
        let (p, pages) = Self.painted
        XCTAssertGreaterThan(p.covered, 0.6); XCTAssertEqual(p.pages.count, pages.count); XCTAssertEqual(p.triangles.count % 3, 0)
        XCTAssertEqual(p.pages.reduce(0) { $0 + $1.count }, p.triangles.count)
        XCTAssertTrue(p.spots.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.x <= 1 && $0.y <= 1 })
        var gaps: [Double] = []
        for (k, r) in p.pages.enumerated() { for i in stride(from: r.lowerBound, to: r.upperBound, by: 3) {
            let t = (0..<3).map { Int(p.triangles[i + $0]) }, uv = (p.spots[t[0]] + p.spots[t[1]] + p.spots[t[2]]) / 3, c = (p.positions[t[0]] + p.positions[t[1]] + p.positions[t[2]]) / 3
            let o = (Int(uv.y * Float(p.side)) * p.side + Int(uv.x * Float(p.side))) * 3, w = V3(Double(c.x), Double(c.y), Double(c.z))
            guard gap(c) < 0.005 else { continue }
            let n = p.normals[t[0]], d = V3(Double(n.x), Double(n.y), Double(n.z)), hit = Self.room.hit(w + d * 0.05, -d), real = Self.room.paint(w, hit.1)
            gaps.append((0..<3).reduce(0.0) { $0 + abs(Double(pages[k][o + $1]) - Double(real[$1])) } / 3)
        } }
        gaps.sort()
        XCTAssertGreaterThan(gaps.count, 500); XCTAssertLessThan(gaps[gaps.count / 2], 8); XCTAssertLessThan(gaps[gaps.count * 8 / 10], 25)
    }
    /// Des photos qui se contredisent partout servent quand même : aucune n'est perdue en entier.
    func testPhotosThatDisagreeAreStillUsed() {
        for odd in stride(from: Float(0), to: 3000, by: 50) { XCTAssertGreaterThan(Painter.trust(odd), 0) }
        let photos = Self.shots.enumerated().map { i, s in var p = Self.photo(s); p.lift = i % 2 == 0 ? 400 : -400; return p }
        let p = Painter(Self.skin, photos: photos).paint(Self.skin.lightened(tolerance: 0.008), side: 1024, most: 6, picture: { Self.shots[$0].rgb }, page: { _, _ in })
        XCTAssertGreaterThan(p.covered, Self.painted.painting.covered - 0.02)
    }
    /// Plus d'images : des pixels plus fins.
    func testMorePagesKeepMoreDetail() {
        func grain(_ most: Int) -> Double { Painter(Self.skin, photos: Self.shots.map { Self.photo($0) }).paint(Self.skin.lightened(tolerance: 0.008), side: 512, most: most, picture: { Self.shots[$0].rgb }, page: { _, _ in }).grain }
        XCTAssertLessThan(grain(8), grain(2) * 0.8)
    }
    /// Sans aucune photo, la surface garde ses couleurs relevées.
    func testWithoutPhotosScanColoursRemain() {
        var pages = 0
        let p = Painter(Self.skin, photos: []).paint(Self.skin.lightened(tolerance: 0.008), side: 1024, picture: { _ in [] }, page: { _, _ in pages += 1 })
        XCTAssertEqual(p.covered, 0); XCTAssertEqual(p.side, 512); XCTAssertEqual(p.triangles.count, Self.skin.lightened(tolerance: 0.008).triangles.count); XCTAssertGreaterThan(pages, 0)
    }

    /// Vue de loin, l'image réduite ne doit pas ramener de gris entre deux morceaux.
    func testGapsTakeTheNearestColour() {
        let side = 16
        var sheet = [UInt8](repeating: 128, count: side * side * 3), marks = [Bool](repeating: false, count: side * side)
        for y in 2..<6 { for x in 2..<6 { let i = y * side + x; marks[i] = true; sheet[i * 3] = 200; sheet[i * 3 + 1] = 10; sheet[i * 3 + 2] = 30 } }
        Painter.spread(&sheet, marks, side)
        for i in 0..<(side * side) { XCTAssertEqual(Array(sheet[(i * 3)..<(i * 3 + 3)]), [200, 10, 30]) }
    }
    /// Une photo tous les pas, jamais pendant un geste brusque, et jamais plus que prévu.
    func testPhotosAreSpacedAndSharp() {
        func pose(_ x: Double, _ a: Double = 0) -> Pose { Pose(x: V3(cos(a), 0, -sin(a)), y: V3(0, 1, 0), z: V3(sin(a), 0, cos(a)), center: V3(x, 0, 0)) }
        var walk = PhotoPicker(), taken = 0
        for i in 0...100 where walk.wants(pose(Double(i) * 0.03), at: Double(i) * 0.1, exposure: 0.004, focal: 1400) { taken += 1 }
        XCTAssertTrue((18...26).contains(taken), "\(taken)")
        var still = PhotoPicker(), one = 0
        for i in 0...50 where still.wants(pose(0), at: Double(i) * 0.1, exposure: 0.01, focal: 1400) { one += 1 }
        XCTAssertEqual(one, 1)
        // 90 degrés par seconde, un trentième de pose : 70 pixels de flou.
        var spin = PhotoPicker()
        XCTAssertFalse((0...20).contains { spin.wants(pose(0, Double($0) * 0.157), at: Double($0) * 0.1, exposure: 0.033, focal: 1400) })
        var long = PhotoPicker(step: 0.01, most: 30), many = 0
        for i in 0...400 where long.wants(pose(Double(i) * 0.03), at: Double(i) * 0.1, exposure: 0.001, focal: 1400) { many += 1 }
        XCTAssertEqual(many, 30)
    }
    /// Le soir, en tournant sur place : avant, aucune photo n'était gardée.
    func testEveningScanStillGetsItsPhotos() {
        func look(_ a: Double) -> Pose { Pose(x: V3(cos(a), 0, -sin(a)), y: V3(0, 1, 0), z: V3(sin(a), 0, cos(a)), center: V3(0, 1.5, 0)) }
        func tour(_ degrees: Double, _ exposure: Double) -> (taken: Int, isHurried: Bool) {
            var p = PhotoPicker(), n = 0, hurried = false
            for i in 0...Int(360 / degrees * 30) { let t = Double(i) / 30; if p.wants(look(t * degrees * .pi / 180), at: t, exposure: exposure, focal: 1408) { n += 1 }; hurried = hurried || p.isHurried }
            return (n, hurried)
        }
        let slow = tour(15, 1.0 / 120), long = tour(15, 1.0 / 60), fast = tour(90, 1.0 / 60)
        XCTAssertGreaterThanOrEqual(slow.taken, 20); XCTAssertFalse(slow.isHurried)
        XCTAssertGreaterThanOrEqual(long.taken, 12); XCTAssertFalse(long.isHurried)
        XCTAssertLessThanOrEqual(fast.taken, 1, "floue : mieux vaut le dire que la garder"); XCTAssertTrue(fast.isHurried)
    }
    private func view(_ at: V3, _ a: Double) -> Viewpoint {
        Viewpoint(camera: DepthCamera(fx: 1408, fy: 1408, cx: 959.5, cy: 719.5, pose: Pose(x: V3(cos(a), 0, -sin(a)), y: V3(0, 1, 0), z: V3(sin(a), 0, cos(a)), center: at)), width: 1920, height: 1440)
    }
    func testPlacesWithoutEnoughPhotosAreFound() throws {
        // Quatre murs de 4 × 4 m autour de l'origine, de 1 à 2 m de haut.
        var cells = Set<SIMD3<Int32>>()
        for i in Int32(-20)..<20 { for y in Int32(10)..<20 { cells.insert(SIMD3(i, y, -20)); cells.insert(SIMD3(i, y, 19)); cells.insert(SIMD3(-20, y, i)); cells.insert(SIMD3(19, y, i)) } }
        let all = (0..<36).map { view(V3(0, 1.5, 0), Double($0) * .pi / 18) }
        let full = try XCTUnwrap(Gallery(all, cells: cells))
        XCTAssertGreaterThan(full.share, 0.99); XCTAssertTrue(full.spots.isEmpty)
        // Rien que le mur du fond, vers -z : il faut aller derrière, pas devant.
        let front = try XCTUnwrap(Gallery([-0.1, 0, 0.1].map { view(V3(0, 1.5, 0), $0) }, cells: cells))
        XCTAssertLessThan(front.share, 0.4)
        XCTAssertFalse(front.spots.contains { $0.at.y < -1.8 && abs($0.at.x) < 0.8 }); XCTAssertTrue(front.spots.contains { $0.at.y > 1.8 })
        let way = try XCTUnwrap(front.way(from: V2(0, 1), aim: 0))
        XCTAssertGreaterThan(abs(way.turn), 90)
        XCTAssertNil(Gallery([], cells: cells)); XCTAssertNil(Gallery(all, cells: []))
    }
    func testAWallHidesWhatIsBehind() throws {
        var near = Set<SIMD3<Int32>>(), far = near
        for i in Int32(-15)..<15 { for y in Int32(0)..<30 { near.insert(SIMD3(i, y, -10)); far.insert(SIMD3(i, y, -30)) } }
        let v = (0..<5).map { view(V3(Double($0) * 0.05, 1.5, 0), 0) }
        XCTAssertGreaterThan(try XCTUnwrap(Gallery(v, cells: far)).share, 0.7)
        let both = try XCTUnwrap(Gallery(v, cells: near.union(far)))
        XCTAssertTrue(both.spots.contains { $0.at.y < -2.8 && abs($0.at.x) < 0.6 }, "caché par le mur de devant")
    }

    // MARK: Fichiers

    func testPaintingIsKeptExactly() throws {
        let p = Self.painted.painting, d = p.data, q = try Painting(data: d)
        XCTAssertEqual(q.positions, p.positions); XCTAssertEqual(q.normals, p.normals); XCTAssertEqual(q.spots, p.spots); XCTAssertEqual(q.triangles, p.triangles)
        XCTAssertEqual(q.pages, p.pages); XCTAssertEqual(q.side, p.side); XCTAssertEqual(q.covered, p.covered, accuracy: 1e-6)
        XCTAssertThrowsError(try Painting(data: d.dropLast(4))); XCTAssertThrowsError(try Painting(data: Data([1, 2, 3])))
        var broken = d
        for k in 1...4 { broken[broken.count - k] = 255 }
        XCTAssertThrowsError(try Painting(data: broken))
    }
    func testTexturedModelIsWellFormed() throws {
        let (p, pages) = Self.painted, images = pages.indices.map { Data(repeating: UInt8($0), count: 101 + $0) }, d = p.glb(images)
        func whole(_ o: Int) -> Int { (0..<4).reduce(0) { $0 | Int(d[o + $1]) << ($1 * 8) } }
        XCTAssertEqual(String(decoding: d.prefix(4), as: UTF8.self), "glTF"); XCTAssertEqual(whole(8), d.count)
        let n = whole(12), json = try XCTUnwrap(try JSONSerialization.jsonObject(with: d[20..<(20 + n)]) as? [String: Any])
        XCTAssertEqual(whole(20 + n), d.count - 28 - n)
        let views = try XCTUnwrap(json["bufferViews"] as? [[String: Any]]), first = try XCTUnwrap(views[4]["byteOffset"] as? Int)
        XCTAssertEqual(views.count, 4 + images.count); XCTAssertEqual(views[4]["byteLength"] as? Int, images[0].count)
        XCTAssertEqual(d[(28 + n + first)..<(28 + n + first + images[0].count)], images[0])

        let o = p.obj(images), text = String(decoding: try o[0].data(), as: UTF8.self)
        XCTAssertEqual(o.map(\.name), ["scan.obj", "scan.mtl"] + images.indices.map { "page-\($0).jpg" })
        XCTAssertEqual(text.components(separatedBy: "\nf ").count - 1, p.triangles.count / 3)
        XCTAssertEqual(text.components(separatedBy: "\nvt ").count - 1, p.spots.count)
    }
    /// USDZ : chaque fichier commence sur un multiple de 64 octets.
    func testAugmentedRealityFileIsAligned() throws {
        let (p, pages) = Self.painted, url = URL.temporaryDirectory.appending(path: "\(UUID()).usdz")
        defer { try? FileManager.default.removeItem(at: url) }
        try Zip.write(p.usdz(pages.indices.map { Data(repeating: 7, count: 33 + $0) }), to: url, align: 64)
        let d = try Data(contentsOf: url), e = try Zip.entries(d)
        XCTAssertEqual(e.first?.name, "scan.usda"); XCTAssertEqual(e.count, 1 + pages.count)
        XCTAssertTrue(e.allSatisfy { $0.range.lowerBound % 64 == 0 })
        XCTAssertEqual(try Zip.content(e[1], in: d), Data(repeating: 7, count: 33))
    }
    /// Un point vu dans la photo tombe au même pixel en suivant les fichiers écrits pour les autres logiciels.
    func testOtherSoftwareFindsTheSamePixel() throws {
        let v = Self.shots.map { $0.view.turned(0.3) }, files = Viewpoint.bundle(v, cloud: Self.skin.turned(0.3), picture: { _ in Data([1]) })
        func text(_ n: String) throws -> String { String(decoding: try XCTUnwrap(files.first { $0.name == n }).data(), as: UTF8.self) }
        let cameras = try text("sparse/0/cameras.txt").split(separator: "\n").dropFirst().map { $0.split(separator: " ") }, images = try text("sparse/0/images.txt").split(separator: "\n").dropFirst().map { $0.split(separator: " ") }
        XCTAssertEqual(cameras.count, v.count); XCTAssertEqual(images.count, v.count); XCTAssertEqual(files.count, 4 + v.count)
        for (i, view) in v.enumerated() {
            let c = view.camera, p = c.point(u: 100, v: 300, depth: 1.7), q = images[i][1...4].map { Double($0)! }, t = images[i][5...7].map { Double($0)! }, k = cameras[i][4...7].map { Double($0)! }
            let (w, x, y, z) = (q[0], q[1], q[2], q[3])
            XCTAssertEqual(w * w + x * x + y * y + z * z, 1, accuracy: 1e-9)
            let r = [V3(1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)), V3(2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)), V3(2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y))]
            let s = (0..<3).map { dot(r[$0], p) + t[$0] }
            XCTAssertEqual(s[2], 1.7, accuracy: 1e-6); XCTAssertEqual(s[0] / s[2] * k[0] + k[2], 100.5, accuracy: 1e-6); XCTAssertEqual(s[1] / s[2] * k[1] + k[3], 300.5, accuracy: 1e-6)
        }
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(try text("transforms.json").utf8)) as? [String: Any])
    }

    /// Une archive de plus de 4 Go écrit ses positions autrement : mêmes octets, limite abaissée.
    func testVeryLargeArchiveIsReadBack() throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let files = (0..<6).map { i in ("f\(i)", { Data(repeating: UInt8(i), count: 400) }) as (name: String, data: () throws -> Data) }
        // La limite est aussi celle qu'annonce un lecteur : la valeur « voir ailleurs » reste la même.
        try Zip.write(files, to: url, most: 1000)
        let d = try Data(contentsOf: url), e = try Zip.entries(d)
        XCTAssertEqual(e.map(\.name), files.map(\.name))
        for (i, x) in e.enumerated() { XCTAssertEqual(try Zip.content(x, in: d), Data(repeating: UInt8(i), count: 400)) }
        #if os(Linux) || os(macOS)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = ["python3", "-I", "-c", "import zipfile,sys;z=zipfile.ZipFile(sys.argv[1]);assert z.testzip() is None;assert len(z.namelist())==6 and z.read('f5')==bytes([5]*400)", url.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        #endif
        XCTAssertThrowsError(try Zip.write([("gros", { Data(count: 2000) })], to: url, most: 1000))
    }
}
