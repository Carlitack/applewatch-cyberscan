import Foundation
@testable import Survey
import XCTest

/// Boîte vue de l'intérieur, et une balle : tout est calculé, donc connu au millimètre.
private struct Box {
    var size = V3(3, 2.4, 2.6), ball: (V3, Double)? = (V3(2, 0.4, 1.3), 0.4)

    /// Distance le long du rayon, et couleur : sol rouge, plafond bleu, murs verts, balle blanche.
    func hit(_ o: V3, _ d: V3) -> (Double, [UInt8]) {
        var best = (Double.infinity, [UInt8](repeating: 0, count: 3))
        for k in 0..<3 where abs(d[k]) > 1e-9 {
            let t = ((d[k] > 0 ? size[k] : 0) - o[k]) / d[k]
            if t > 0, t < best.0 { best = (t, k == 1 ? (d[k] > 0 ? [20, 40, 220] : [220, 30, 20]) : [30, 200, 40]) }
        }
        if let (c, r) = ball {
            let q = o - c, a = dot(d, d), b = dot(q, d), e = b * b - a * (dot(q, q) - r * r)
            if e > 0 { let t = (-b - e.squareRoot()) / a; if t > 0, t < best.0 { best = (t, [240, 240, 240]) } }
        }
        return best
    }
    func frame(from o: V3, yaw: Double, pitch: Double, noise: Double = 0, seed: Int = 0) -> DepthFrame {
        let forward = V3(cos(yaw) * cos(pitch), sin(pitch), sin(yaw) * cos(pitch)), right = V3(-sin(yaw), 0, cos(yaw)), up = cross(right, forward), w = 128, h = 96
        let c = DepthCamera(fx: 105, fy: 105, cx: 63.5, cy: 47.5, pose: Pose(x: right, y: up, z: -forward, center: o))
        var depth: [Float] = [], colour: [UInt8] = []
        for v in 0..<h { for u in 0..<w {
            let ray = forward + right * ((Double(u) - c.cx) / c.fx) - up * ((Double(v) - c.cy) / c.fy), r = hit(o, ray), k = Double((u * 7919 + v * 104_729 + seed * 1299) % 1000) / 500 - 1
            depth.append(Float(r.0 + k * noise)); colour += r.1
        } }
        return DepthFrame(camera: c, width: w, height: h, depth: depth, confidence: [UInt8](repeating: 2, count: w * h), colour: colour, colourWidth: w, colourHeight: h)
    }
    func scan(into v: Volume, noise: Double = 0.006) {
        for i in 0..<36 { v.add(frame(from: V3(1 + 0.2 * sin(Double(i)), 1.3, 1.3), yaw: Double(i) / 36 * 4 * .pi, pitch: i % 3 == 0 ? -0.8 : i % 3 == 1 ? 0 : 0.7, noise: noise, seed: i)) }
    }
}

final class VolumeTests: XCTestCase {
    private func gap(_ p: F3, _ b: Box) -> Double {
        let q = V3(Double(p.x), Double(p.y), Double(p.z)), walls = (0..<3).flatMap { [abs(q[$0]), abs(q[$0] - b.size[$0])] }.min()!
        return b.ball.map { min(walls, abs(norm(q - $0.0) - $0.1)) } ?? walls
    }

    func testRoomIsRebuiltToTheMillimetreWithItsColours() throws {
        let box = Box(), v = Volume(voxel: 0.03)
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
        var box = Box()
        let v = Volume(voxel: 0.03)
        for i in 0..<4 { v.add(box.frame(from: V3(0.6, 1, 1.3), yaw: 0, pitch: -0.3, seed: i)) }
        func ball() -> Int { v.skin().positions.count { p in norm(V3(Double(p.x), Double(p.y), Double(p.z)) - V3(2, 0.4, 1.3)) < 0.45 && p.y > 0.1 } }
        XCTAssertGreaterThan(ball(), 50)
        box.ball = nil
        for i in 0..<30 { v.add(box.frame(from: V3(0.6, 1, 1.3), yaw: 0, pitch: -0.3, seed: i)) }
        XCTAssertLessThan(ball(), 10)
    }

    func testLivePreviewShowsOnlyWhatChangedAndMatchesTheWhole() {
        let box = Box(), v = Volume(voxel: 0.03)
        box.scan(into: v)
        let live = v.updates()
        XCTAssertEqual(live.reduce(0) { $0 + $1.skin.triangles.count }, v.skin().triangles.count)
        XCTAssertTrue(v.updates().isEmpty)
        v.add(box.frame(from: V3(1, 1.3, 1.3), yaw: 0, pitch: 0))
        let next = v.updates()
        XCTAssertFalse(next.isEmpty); XCTAssertLessThan(next.count, live.count)
    }

    func testVolumeStopsGrowingAtItsLimitAndIgnoresABrokenImage() {
        let box = Box(), v = Volume(voxel: 0.03, limit: 200)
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
        Box().scan(into: v)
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
