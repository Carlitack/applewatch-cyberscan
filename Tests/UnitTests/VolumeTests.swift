import Foundation
@testable import Survey
import XCTest

final class VolumeTests: XCTestCase {
    private func gap(_ p: F3, _ b: ExampleRoom) -> Double {
        let q = V3(Double(p.x), Double(p.y), Double(p.z)), walls = (0..<3).flatMap { [abs(q[$0]), abs(q[$0] - b.size[$0])] }.min()!
        return b.ball.map { min(walls, abs(norm(q - $0.0) - $0.1)) } ?? walls
    }

    /// L'ombrage perd le grain du LiDAR, garde les angles, et ne touche à aucun point.
    func testShadingIsCalmButEdgesStay() {
        let v = Volume(voxel: 0.03)
        ExampleRoom().scan(into: v)
        let s = v.skin(), calm = s.calmed()
        XCTAssertEqual(calm.count, s.positions.count)
        /// Écart moyen, en degrés, avec la vraie direction du sol, à plus de 15 cm des murs et de la balle.
        func error(_ n: [SIMD3<Float>]) -> Float {
            let spots = s.positions.indices.filter { i in let p = s.positions[i]; return p.y < 0.05 && p.x > 0.15 && p.x < 1.4 && p.z > 0.15 && p.z < 2.4 }
            XCTAssertGreaterThan(spots.count, 200)
            return spots.reduce(Float(0)) { $0 + acosf(min(1, max(-1, n[$1].y))) } / Float(spots.count) * 180 / .pi
        }
        let before = error(s.normals), after = error(calm)
        XCTAssertLessThan(after, before * 0.5, "\(before)° puis \(after)°")
        // Un angle droit entre deux plans : chacun garde sa direction.
        var fold = Skin()
        for (k, n) in [(0, SIMD3<Float>(0, 1, 0)), (1, SIMD3<Float>(1, 0, 0))] {
            for i in 0..<3 { fold.positions.append(k == 0 ? SIMD3(Float(i), 0, Float(i % 2)) : SIMD3(0, Float(i), Float(i % 2))); fold.normals.append(n) }
        }
        fold.triangles = [0, 1, 2, 3, 4, 5, 2, 3, 4]
        XCTAssertEqual(fold.calmed(), fold.normals)
    }
    func testRoomIsRebuiltToTheMillimetreWithItsColours() throws {
        let box = ExampleRoom(), v = Volume(voxel: 0.03)
        box.scan(into: v)
        let s = v.skin().cleaned(), gaps = s.positions.map { gap($0, box) }.sorted()
        XCTAssertGreaterThan(s.triangles.count / 3, 10_000)
        XCTAssertLessThan(gaps[gaps.count / 2], 0.002); XCTAssertLessThan(gaps[gaps.count * 95 / 100], 0.012)
        // La face visible regarde l'intérieur de la pièce, et chaque chose garde sa couleur.
        var good = 0, floor = 0, inward = 0
        for (i, p) in s.positions.enumerated() where abs(p.y) < 0.01 && p.x > 0.3 && p.x < 1.4 && p.z > 0.3 && p.z < 2.3 {
            floor += 1
            if s.normals[i].y > 0.95 { inward += 1 }
            if s.colours[i].x > 180, s.colours[i].z < 80 { good += 1 }
        }
        XCTAssertGreaterThan(floor, 300); XCTAssertGreaterThan(Double(inward), 0.97 * Double(floor)); XCTAssertGreaterThan(Double(good), 0.97 * Double(floor))
        // Les triangles tournent dans le même sens que les normales.
        var agree = 0
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let t = (0..<3).map { Int(s.triangles[i + $0]) }
            if dotted(crossed(s.positions[t[1]] - s.positions[t[0]], s.positions[t[2]] - s.positions[t[0]]), s.normals[t[0]]) > 0 { agree += 1 }
        }
        XCTAssertGreaterThan(Double(agree), 0.99 * Double(s.triangles.count / 3))
    }

    func testAnObjectTakenAwayDisappears() {
        var box = ExampleRoom()
        let v = Volume(voxel: 0.03)
        for i in 0..<4 { v.add(box.frame(from: V3(0.6, 1, 1.3), yaw: 0, pitch: -0.3, seed: i)) }
        func ball() -> Int { v.skin().positions.count { p in norm(V3(Double(p.x), Double(p.y), Double(p.z)) - V3(2, 0.4, 1.3)) < 0.45 && p.y > 0.1 } }
        XCTAssertGreaterThan(ball(), 50)
        box.ball = nil
        for i in 0..<30 { v.add(box.frame(from: V3(0.6, 1, 1.3), yaw: 0, pitch: -0.3, seed: i)) }
        XCTAssertLessThan(ball(), 10)
    }

    func testLivePreviewShowsOnlyWhatChangedAndMatchesTheWhole() {
        let box = ExampleRoom(), v = Volume(voxel: 0.03)
        box.scan(into: v)
        let live = v.updates()
        XCTAssertEqual(live.reduce(0) { $0 + $1.skin.triangles.count }, v.skin().triangles.count)
        XCTAssertTrue(v.updates().isEmpty)
        v.add(box.frame(from: V3(1, 1.3, 1.3), yaw: 0, pitch: 0))
        let next = v.updates()
        XCTAssertFalse(next.isEmpty); XCTAssertLessThan(next.count, live.count)
    }

    func testVolumeStopsGrowingAtItsLimitAndIgnoresABrokenImage() {
        let box = ExampleRoom(), v = Volume(voxel: 0.03, limit: 200)
        box.scan(into: v)
        XCTAssertTrue(v.isFull); XCTAssertEqual(v.footprint, 200 * 512 * 12)
        var f = box.frame(from: V3(1, 1, 1), yaw: 0, pitch: 0)
        let n = v.frames
        f.depth.removeLast(); v.add(f)
        XCTAssertEqual(v.frames, n)
        for i in f.depth.indices { f.depth[i] = .nan }
        f.depth.append(.infinity); v.add(f)
        XCTAssertFalse(v.skin().positions.contains { !$0.x.isFinite })
    }

    /// Une plaque de 2 cm d'épaisseur, vue des deux côtés de près : elle garde ses deux faces en réglage fin.
    func testThinBoardKeepsBothSidesWhenScannedFinely() {
        func frame(from z: Double) -> DepthFrame {
            let w = 128, h = 96, s = z > 0 ? 1.0 : -1.0, c = DepthCamera(fx: 105, fy: 105, cx: 63.5, cy: 47.5, pose: Pose(x: V3(s, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, s), center: V3(0, 0, z)))
            return DepthFrame(camera: c, width: w, height: h, depth: [Float](repeating: Float(abs(z) - 0.01), count: w * h), confidence: [UInt8](repeating: 2, count: w * h))
        }
        let v = Volume(voxel: 0.005, reach: 2)
        for _ in 0..<10 { v.add(frame(from: 0.4)); v.add(frame(from: -0.4)) }
        let z = v.skin().positions.filter { abs($0.x) < 0.1 && abs($0.y) < 0.1 }.map(\.z), front = z.filter { $0 > 0 }, back = z.filter { $0 < 0 }
        XCTAssertGreaterThan(front.count, 500); XCTAssertGreaterThan(back.count, 500)
        XCTAssertEqual(front.reduce(0, +) / Float(front.count), 0.01, accuracy: 0.002); XCTAssertEqual(back.reduce(0, +) / Float(back.count), -0.01, accuracy: 0.002)
    }

    func testTouchingTheSurfaceGivesTheRightPoint() throws {
        let box = ExampleRoom(), v = Volume(voxel: 0.03)
        box.scan(into: v)
        let s = v.skin().cleaned()
        let floor = try XCTUnwrap(s.hit(from: F3(1, 1.2, 0.45), towards: F3(0, -1, 0)))
        XCTAssertEqual(floor.y, 0, accuracy: 0.006); XCTAssertEqual(floor.x, 1, accuracy: 1e-4)
        // Juste sous l'appareil, le sol n'a jamais été dans l'image : rien n'est inventé.
        XCTAssertNil(s.hit(from: F3(1, 1.2, 1.3), towards: F3(0, -1, 0)))
        // D'au-dessus, le plafond vu de dos ne gêne pas : on touche la balle, à 15 cm de son sommet, du côté vu.
        let ball = try XCTUnwrap(s.hit(from: F3(1.85, 6, 1.3), towards: F3(0, -2, 0)))
        XCTAssertEqual(ball.y, 0.4 + (0.16 as Float - 0.0225).squareRoot(), accuracy: 0.01)
        // Coupé à 70 cm, le haut de la balle ne compte plus.
        XCTAssertLessThan(s.hit(from: F3(1.85, 6, 1.3), towards: F3(0, -1, 0), high: F3(9, 0.7, 9))?.y ?? 0, 0.7)
        XCTAssertNil(s.hit(from: F3(10, 1, 1), towards: F3(1, 0, 0)))
    }

    /// Le scan commence dans n'importe quelle direction : il est redressé sur les murs, et ses dimensions sont celles de la pièce.
    func testScanIsSquaredOnTheWalls() {
        let box = ExampleRoom(), v = Volume(voxel: 0.03)
        box.scan(into: v)
        let s = v.skin().cleaned()
        XCTAssertEqual(s.wallAngle, 0, accuracy: 0.004)
        for degrees in [Float(-40), -12, 7, 33] {
            let a = degrees * .pi / 180, t = s.turned(a), back = t.turned(-t.wallAngle), size = back.bounds.max - back.bounds.min
            XCTAssertEqual(t.wallAngle, a, accuracy: 0.004, "\(degrees)°")
            XCTAssertEqual(size.x, 3, accuracy: 0.05); XCTAssertEqual(size.z, 2.6, accuracy: 0.05); XCTAssertEqual(size.y, 2.4, accuracy: 0.05)
        }
        XCTAssertEqual(Skin().wallAngle, 0)
    }

    /// À 1 cm de détail, le bruit du LiDAR fait pencher chaque triangle de plusieurs degrés. La pièce, elle, doit rester droite :
    /// un demi-degré de travers ajoute 2 cm aux dimensions affichées.
    func testNoisyWallsAreStillSquaredUp() {
        var s = Skin(), seed: UInt32 = 7
        func noise() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(seed >> 16) / 65_536 * 0.006 - 0.003 }
        let size = F3(3, 1.2, 2.6)
        for (origin, along, inward) in [(F3(0, 0, 0), F3(1, 0, 0), F3(0, 0, 1)), (F3(3, 0, 0), F3(0, 0, 1), F3(-1, 0, 0)), (F3(3, 0, 2.6), F3(-1, 0, 0), F3(0, 0, -1)), (F3(0, 0, 2.6), F3(0, 0, -1), F3(1, 0, 0))] {
            let w = Int((abs(along.x) > 0 ? size.x : size.z) * 100), h = Int(size.y * 100), first = UInt32(s.positions.count)
            for v in 0...h { for u in 0...w { s.positions.append(origin + along * (Float(u) / 100) + F3(0, Float(v) / 100, 0) + inward * noise()) } }
            for v in 0..<h { for u in 0..<w { let a = first + UInt32(v * (w + 1) + u), b = a + UInt32(w + 1); s.triangles += [a, a + 1, b, a + 1, b + 1, b] } }
        }
        s.normals = [F3](repeating: F3(0, 1, 0), count: s.positions.count); s.colours = [SIMD4<UInt8>](repeating: .zero, count: s.positions.count)
        for degrees in [Float(0), 0.4, 12.5, -31.2, 44.5] {
            let t = s.turned(degrees * .pi / 180), back = t.turned(-t.wallAngle).bounds, d = back.max - back.min
            XCTAssertEqual(t.wallAngle * 180 / .pi, degrees, accuracy: 0.05)
            XCTAssertEqual(d.x, 3, accuracy: 0.02); XCTAssertEqual(d.z, 2.6, accuracy: 0.02)
        }
    }

    func testCropAndEraserKeepOnlyWhatIsAsked() {
        let v = Volume(voxel: 0.03)
        ExampleRoom().scan(into: v)
        let s = v.skin().cleaned(), half = s.cropped(low: F3(-1, 0.1, -1), high: F3(4, 1, 4))
        XCTAssertGreaterThan(half.positions.count, 1000)
        XCTAssertFalse(half.positions.contains { $0.y < 0.1 || $0.y > 1 }, "le sol et le plafond sont partis")
        XCTAssertFalse(half.triangles.contains { $0 >= half.positions.count })
        let c = F3(1.6, 0.4, 1.3), hole = s.erased(around: c, radius: 0.2)
        XCTAssertLessThan(hole.positions.count, s.positions.count)
        XCTAssertFalse(hole.positions.contains { length($0 - c) <= 0.2 })
        XCTAssertEqual(s.positions.count { length($0 - c) > 0.25 }, hole.positions.count { length($0 - c) > 0.25 }, "le reste est intact")
    }

    func testFloatingCrumbsAreRemoved() {
        var s = Skin()
        func sheet(_ n: Int, at o: F3) {
            let first = UInt32(s.positions.count)
            for y in 0...n { for x in 0...n { s.positions.append(o + F3(Float(x), 0, Float(y)) * 0.02); s.normals.append(F3(0, 1, 0)); s.colours.append(SIMD4(1, 2, 3, 255)) } }
            for y in 0..<n { for x in 0..<n { let a = first + UInt32(y * (n + 1) + x), b = a + UInt32(n + 1); s.triangles += [a, b, a + 1, a + 1, b, b + 1] } }
        }
        sheet(50, at: .zero); sheet(2, at: F3(3, 1, 0))
        let c = s.cleaned()
        XCTAssertEqual(c.triangles.count / 3, 5000); XCTAssertEqual(c.positions.count, 51 * 51); XCTAssertEqual(c.area, 1, accuracy: 1e-3)
    }

    func testFilesAreReadableAndDamageIsRefused() throws {
        var s = Skin()
        s.positions = [F3(0, 0, 0), F3(1, 0, 0), F3(0, 2, -0.5)]; s.normals = [F3](repeating: F3(0, 0, 1), count: 3)
        s.colours = [SIMD4(255, 0, 0, 255), SIMD4(0, 128, 0, 100), SIMD4(0, 0, 255, 0)]; s.triangles = [0, 1, 2]
        let ply = s.data(.ply)
        XCTAssertEqual(try Skin(ply: ply), s)
        XCTAssertThrowsError(try Skin(ply: ply.dropLast())); XCTAssertThrowsError(try Skin(ply: Data("ply\n".utf8))); XCTAssertThrowsError(try Skin(ply: Data()))
        var wrong = ply
        wrong[wrong.count - 1] = 9 // sommet qui n'existe pas
        XCTAssertThrowsError(try Skin(ply: wrong))

        let obj = String(decoding: s.data(.obj), as: UTF8.self)
        XCTAssertTrue(obj.contains("v 0.0000 2.0000 -0.5000 0.000 0.000 1.000\n"), obj); XCTAssertTrue(obj.hasSuffix("f 1//1 2//2 3//3\n"), obj)
        XCTAssertEqual(String(decoding: s.data(.xyz), as: UTF8.self), "0.0000 0.0000 0.0000 255 0 0\n1.0000 0.0000 0.0000 0 128 0\n0.0000 0.5000 2.0000 0 0 255\n")

        let stl = s.data(.stl)
        XCTAssertEqual(stl.count, 84 + 50)
        XCTAssertEqual(stl.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 84 + 24, as: Float.self) }, 1000, "en millimètres")

        let glb = s.data(.glb)
        func word(_ o: Int) -> Int { Int(glb.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) }) }
        XCTAssertEqual(word(8), glb.count); XCTAssertEqual(glb.count % 4, 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: glb[20..<(20 + word(12))]) as? [String: Any]), views = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
        XCTAssertEqual(views.reduce(0) { $0 + ($1["byteLength"] as! Int) }, 3 * 32 + 12)

        let las = s.data(.las)
        XCTAssertEqual(las.count, 227 + 3 * 26); XCTAssertEqual(String(decoding: las[0..<4], as: UTF8.self), "LASF")
        XCTAssertEqual(las.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 107, as: UInt32.self) }, 3)
        XCTAssertEqual(las.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 227 + 26, as: Int32.self) }, 1000, "au millimètre")
    }

    func testCapturesAreKeptBesideThePlans() throws {
        let a = SurveyArchive(directory: FileManager.default.temporaryDirectory.appending(path: "scans-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: a.directory) }
        XCTAssertEqual(try a.loadCaptures(), [])
        let v = Volume(voxel: 0.05)
        ExampleRoom().scan(into: v)
        let s = v.skin(), old = Capture(name: "Cave", createdAt: Date(timeIntervalSince1970: 1000), skin: s, voxel: 0.05)
        var new = Capture(name: "Salon", createdAt: Date(timeIntervalSince1970: 2000), skin: s, voxel: 0.05)
        try a.save(old, s); try a.save(new, s); try a.save(Building(name: "Maison", plan: .example))
        XCTAssertEqual(try a.loadCaptures(), [new, old]); XCTAssertEqual(try a.load().count, 1, "les plans ne voient pas les scans")
        XCTAssertEqual(new.size.x, 3, accuracy: 0.1); XCTAssertEqual(try a.loadSkin(new.id), s)
        new.name = "Séjour"; try a.save(new)
        XCTAssertEqual(try a.loadCaptures().first?.name, "Séjour")
        try a.deleteCapture(old.id); try a.deleteCapture(old.id)
        XCTAssertEqual(try a.loadCaptures(), [new])
    }
}
