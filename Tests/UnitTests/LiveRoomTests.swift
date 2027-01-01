import XCTest
@testable import Survey

/// La maquette en direct : murs, meubles, et ce qui manque encore.
final class LiveRoomTests: XCTestCase {
    private let room = ExampleRoom(), eye = V3(1, 1.3, 1.3)
    private func coverage(_ frames: Range<Int>) -> Coverage {
        let v = Volume(voxel: 0.04)
        for i in frames { v.add(room.frame(i)) }
        var c = Coverage()
        for u in v.updates() { c.set(u.region, u.skin) }
        return c
    }
    func testHolesCloseAsTheScanGoesOn() throws {
        let few = coverage(0..<5), all = coverage(0..<ExampleRoom.count)
        let a = try XCTUnwrap(LiveRoom(room.scan, few, map: few.map(eye: eye), eye: eye)), b = try XCTUnwrap(LiveRoom(room.scan, all, map: all.map(eye: eye), eye: eye))
        XCTAssertGreaterThan(a.holes.count, b.holes.count + 50); XCTAssertLessThan(try XCTUnwrap(a.share), 0.7)
        XCTAssertGreaterThan(try XCTUnwrap(b.share), try XCTUnwrap(a.share) + 0.15)
        // Un carreau orange est un vrai trou : presque aucune surface relevée ne s'y trouve.
        let v = Volume(voxel: 0.04)
        for i in 0..<ExampleRoom.count { v.add(room.frame(i)) }
        let skin = v.skin().positions
        for h in b.holes {
            let u = h[1] - h[0], w = h[3] - h[0], near = skin.filter { p in
                let e = V3(p) - h[0], x = dot(e, u) / dot(u, u), y = dot(e, w) / dot(w, w)
                guard x > 0, x < 1, y > 0, y < 1 else { return false }
                let off = e - u * x - w * y
                return norm(off) < 0.05
            }
            let full = norm(u) * norm(w) / (0.04 * 0.04)
            XCTAssertLessThan(Double(near.count), full * 0.6, "carreau déjà vu en \(h[0])")
        }
        XCTAssertEqual(b.items, [.chair]); XCTAssertEqual(b.inventory, "Chaise"); XCTAssertEqual(b.level, 0, accuracy: 0.01)
    }
    /// Rien vu du tout : chaque carreau manque, sauf dans les ouvertures et derrière le fauteuil.
    func testNothingSeenIsAllMissing() throws {
        let r = try XCTUnwrap(LiveRoom(room.scan, Coverage(), map: nil, eye: eye))
        XCTAssertEqual(r.share, 0)
        let area = Double(r.holes.count) * LiveRoom.tile * LiveRoom.tile
        // Murs moins porte et fenêtre, plus le sol.
        let walls: Double = 26.88, door: Double = 1.836, window: Double = 1.32, ground: Double = 7.8
        XCTAssertEqual(area, walls - door - window + ground, accuracy: 3)
        for h in r.holes { for p in h { for k in 0..<3 { XCTAssertGreaterThan(p[k], -0.05); XCTAssertLessThan(p[k], room.size[k] + 0.13) } } }
    }
    /// Meubles et murs restent où l'iPhone les a vus, même dans une pièce de travers.
    func testFurnitureStaysInPlaceWhenTheRoomIsTurned() throws {
        var n = Nudge()
        n.add(turn: V3(0, 0.4, 0), move: V3(2, -0.5, 1), around: .zero)
        let r = try XCTUnwrap(LiveRoom(room.scan.moved(n), Coverage(), map: nil, eye: n.applied(to: Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: eye)).center))
        let p = r.pieces.filter { $0.layer == .furniture }.flatMap(\.positions).map { n.undone(V3($0)) }
        XCTAssertFalse(p.isEmpty)
        for q in p { XCTAssertEqual(q.x, 2, accuracy: 0.47); XCTAssertEqual(q.y, 0.4, accuracy: 0.47); XCTAssertEqual(q.z, 1.3, accuracy: 0.47) }
        // Chaque face de mur regarde la pièce.
        let middle = n.applied(to: Pose(x: V3(1, 0, 0), y: V3(0, 1, 0), z: V3(0, 0, 1), center: V3(1.5, 1.2, 1.3))).center
        for w in r.pieces where w.matter == .paintWhite { for (p, k) in zip(w.positions, w.normals) { XCTAssertGreaterThan(dot(V3(k), middle - V3(p)), 0) } }
    }
    /// L'iPhone propose deux fois un mur et sa porte, un peu décalés : la maquette n'en montre qu'un.
    func testAWallSeenTwiceIsDrawnOnce() throws {
        var twice = room.scan
        for s in room.scan.surfaces {
            var o = s
            o.id = UUID(); o.pose.center += V3(0.1, 0, 0.12); o.width *= 0.9; o.parent = nil
            twice.surfaces.append(o)
        }
        XCTAssertEqual(twice.tidied.surfaces.count, room.scan.surfaces.count)
        XCTAssertEqual(room.scan.tidied.surfaces.count, room.scan.surfaces.count)
        let a = try XCTUnwrap(LiveRoom(room.scan, Coverage(), map: nil, eye: eye)), b = try XCTUnwrap(LiveRoom(twice, Coverage(), map: nil, eye: eye))
        func size(_ r: LiveRoom) -> [Int] { r.pieces.filter { $0.layer != .furniture }.map(\.triangles.count) }
        XCTAssertEqual(size(a), size(b)); XCTAssertEqual(a.holes.count, b.holes.count)
    }
    /// Contour encore ouvert : ni bloc blanc le long d'un mur déjà reconnu, ni mur oublié ailleurs.
    func testSeenBlocksDoNotDoubleAKnownWall() throws {
        let c = coverage(0..<ExampleRoom.count), map = c.map(eye: eye)
        var one = room.scan
        one.surfaces = [one.surfaces[0]]
        func blocks(_ r: LiveRoom, _ z: ClosedRange<Float>) -> Int { r.pieces.filter { $0.matter == .paintWhite }.flatMap(\.positions).count { z.contains($0.z) && abs($0.y - 1.2) < 0.15 } }
        let none = try XCTUnwrap(LiveRoom(nil, c, map: map, eye: eye)), some = try XCTUnwrap(LiveRoom(one, c, map: map, eye: eye))
        XCTAssertGreaterThan(blocks(none, -0.2...0.2), 0); XCTAssertEqual(blocks(some, -0.2...0.2), 0)
        XCTAssertGreaterThan(blocks(some, 2.3...2.9), 0)
    }
    func testBeforeAnyWallTheFloorIsDrawn() throws {
        let c = coverage(0..<ExampleRoom.count), r = try XCTUnwrap(LiveRoom(nil, c, map: c.map(eye: eye), eye: eye))
        XCTAssertNil(r.share); XCTAssertFalse(r.pieces.isEmpty); XCTAssertTrue(r.items.isEmpty)
        XCTAssertNil(LiveRoom(nil, Coverage(), map: nil, eye: eye))
        // Un seul mur : pas encore de contour, mais déjà une maquette.
        var one = room.scan
        one.surfaces = [one.surfaces[0]]
        XCTAssertFalse(try XCTUnwrap(LiveRoom(one, c, map: c.map(eye: eye), eye: eye)).pieces.isEmpty)
    }
}

/// Le grain s'efface, les mesures restent.
final class SmoothTests: XCTestCase {
    /// Feuille de 1 m pliée à angle droit en son milieu, ou plate, avec un grain connu.
    private func sheet(folded: Bool, grain: Float) -> (skin: Skin, exact: [F3]) {
        var s = Skin(), exact: [F3] = [], seed: UInt64 = 7
        func noise() -> Float { var t: Float = 0; for _ in 0..<6 { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; t += Float(seed >> 40) / Float(1 << 24) - 0.5 }; return t * 1.414 * grain }
        let n = 101
        for j in 0..<n { for i in 0..<n {
            let x = Float(i) * 0.01, y = Float(j) * 0.01, isUp = folded && x > 0.505, p = folded ? F3(min(x, 0.5), y, max(x - 0.5, 0)) : F3(x, y, 0), k = isUp ? F3(-1, 0, 0) : F3(0, 0, 1)
            exact.append(p); s.positions.append(p + k * noise()); s.colours.append(SIMD4(9, 9, 9, 255))
        } }
        for j in 0..<(n - 1) { for i in 0..<(n - 1) { let a = UInt32(j * n + i), b = a + UInt32(n); s.triangles += [a, a + 1, b, a + 1, b + 1, b] } }
        s.normals = [F3](repeating: .zero, count: s.positions.count)
        for i in stride(from: 0, to: s.triangles.count, by: 3) {
            let t = (0..<3).map { Int(s.triangles[i + $0]) }, k = crossed(s.positions[t[1]] - s.positions[t[0]], s.positions[t[2]] - s.positions[t[0]])
            for v in t { s.normals[v] += k }
        }
        for i in s.normals.indices { s.normals[i] /= length(s.normals[i]) }
        return (s, exact)
    }
    private func spread(_ s: Skin, _ exact: [F3]) -> Float {
        var sum: Float = 0
        for (a, b) in zip(s.positions, exact) { let d = a - b; sum += dotted(d, d) }
        return (sum / Float(exact.count)).squareRoot()
    }

    func testGrainGoesAndTheWallStays() {
        let (s, exact) = sheet(folded: false, grain: 0.002), t = s.smoothed(most: 0.006)
        XCTAssertLessThan(spread(t, exact), spread(s, exact) * 0.4)
        func mean(_ s: Skin) -> Float { s.positions.reduce(0) { $0 + $1.z } / Float(s.positions.count) }
        XCTAssertEqual(mean(t), mean(s), accuracy: 0.000_05)
        for (a, b) in zip(s.positions, t.positions) { XCTAssertLessThan(length(a - b), 0.0061) }
        XCTAssertEqual(t.triangles, s.triangles); XCTAssertEqual(t.colours, s.colours)
    }
    func testACornerStaysSharp() {
        let (s, exact) = sheet(folded: true, grain: 0.0015), t = s.smoothed(most: 0.006)
        XCTAssertLessThan(spread(t, exact), spread(s, exact) * 0.5)
        for i in exact.indices where exact[i].x > 0.499 && exact[i].z < 0.001 { XCTAssertLessThan(length(t.positions[i] - exact[i]), 0.008) }
    }
    func testARealSurfaceKeepsItsSize() {
        let v = Volume(voxel: 0.03)
        for i in 0..<ExampleRoom.count { v.add(ExampleRoom().frame(i)) }
        let raw = v.skin().cleaned(), s = v.skin().finished(voxel: 0.03), a = raw.bounds, b = s.bounds
        for k in 0..<3 { XCTAssertEqual(b.max[k] - b.min[k], a.max[k] - a.min[k], accuracy: 0.02) }
        XCTAssertGreaterThan(Double(s.triangles.count), Double(raw.triangles.count) * 0.98)
    }
    func testFaintCrumbsGoButSureOnesStay() {
        func crumb(_ q: UInt8) -> Skin {
            var s = Skin()
            func patch(_ o: F3, _ side: Float, _ w: UInt8) {
                let f = UInt32(s.positions.count)
                s.positions += [o, o + F3(side, 0, 0), o + F3(0, side, 0)]; s.normals += [F3](repeating: F3(0, 0, 1), count: 3)
                s.colours += [SIMD4<UInt8>](repeating: SIMD4(9, 9, 9, w), count: 3); s.triangles += [f, f + 1, f + 2]
            }
            for i in 0..<3 { patch(F3(0, 0, Float(i)), 2, 10) }
            // Le plus grand morceau, quelle que soit sa qualité, reste.
            let base = UInt32(s.positions.count)
            s.positions += [.zero, F3(3, 0, 0), F3(3, 3, 0), F3(0, 3, 0)]; s.normals += [F3](repeating: F3(0, 0, 1), count: 4); s.colours += [SIMD4<UInt8>](repeating: SIMD4(9, 9, 9, 10), count: 4)
            s.triangles += [base, base + 1, base + 2, base, base + 2, base + 3]
            patch(F3(5, 0, 0), 0.3, q)
            return s
        }
        XCTAssertEqual(crumb(5).cleaned(faint: 24).triangles.count / 3, 5); XCTAssertEqual(crumb(200).cleaned(faint: 24).triangles.count / 3, 6)
        XCTAssertEqual(crumb(5).cleaned().triangles.count / 3, 6)
    }
}
