import XCTest
@testable import Survey

/// Position sur la Terre. Les valeurs attendues viennent de PROJ, la référence des logiciels de cartographie.
final class GeoTests: XCTestCase {
    func testGridMatchesTheReference() throws {
        let known: [(Double, Double, Int, Double, Double, Double)] = [
            (48.8582, 2.2945, 32631, 448251.7952, 5411932.6777, -0.531312),
            (43.2965, 5.3698, 32631, 692230.4693, 4796468.5073, 1.625643),
            (-33.8568, 151.2153, 32756, 334900.5697, 6252288.7529, 0.994515),
            (60.39, 5.32, 32632, 297230.2202, 6700510.1753, -3.200503),
            (0.001, -78.5, 32617, 778276.3168, 110.6361, 0.000044),
            (48.5, -4.99, 32630, 352998.5872, 5373787.8965, -1.490687),
            (-22.27, 166.44, 32758, 648366.2155, 7536580.6679, -0.545819)]
        for (la, lo, code, e, n, c) in known {
            let g = try XCTUnwrap(GridPoint(latitude: la, longitude: lo))
            XCTAssertEqual(g.code, code); XCTAssertEqual(g.east, e, accuracy: 0.001); XCTAssertEqual(g.north, n, accuracy: 0.001); XCTAssertEqual(g.convergence, c, accuracy: 0.00001)
        }
        XCTAssertNil(GridPoint(latitude: 89, longitude: 0))
    }
    func testOffsetFollowsTheCompass() {
        // L'axe -z regarde l'est : avancer va vers l'est, aller à droite va vers le sud.
        let g = Georeference(latitude: 45, longitude: 3, altitude: 100, accuracy: 5, heading: 90, spot: V3(1, 1, 1)), a = g.offset(of: V3(1, 1.5, -2)), b = g.offset(of: V3(3, 1, 1))
        XCTAssertEqual(a.east, 3, accuracy: 1e-9); XCTAssertEqual(a.north, 0, accuracy: 1e-9); XCTAssertEqual(a.up, 0.5, accuracy: 1e-9)
        XCTAssertEqual(b.east, 0, accuracy: 1e-9); XCTAssertEqual(b.north, -2, accuracy: 1e-9)
        // Les deux chemins, par les degrés ou par la grille, mènent au même endroit.
        let p = V3(-40, 2, -70), q = g.position(of: p), away = GridPoint(latitude: q.latitude, longitude: q.longitude)!, home = GridPoint(latitude: 45, longitude: 3)!, o = home.local(g.offset(of: p))
        XCTAssertEqual(away.east - home.east, o.east * 0.9996, accuracy: 0.01); XCTAssertEqual(away.north - home.north, o.north * 0.9996, accuracy: 0.01); XCTAssertEqual(q.altitude, 101)
    }
    func testTurnedScanStaysInPlace() {
        let g = Georeference(latitude: 45, longitude: 3, accuracy: 5, heading: 350, spot: V3(0.3, 1.2, -0.7)), t = 0.4, c = cos(t), k = sin(t)
        let p = V3(2, 1, 5), x: Double = p.x * c - p.z * k, z: Double = p.x * k + p.z * c
        let a = g.offset(of: p), b = g.turned(t).offset(of: V3(x, p.y, z))
        XCTAssertEqual(a.east, b.east, accuracy: 1e-9); XCTAssertEqual(a.north, b.north, accuracy: 1e-9); XCTAssertEqual(a.up, b.up, accuracy: 1e-9)
    }
    func testNorthIgnoresWrongReadings() throws {
        // Autour de 358° : la moyenne simple donnerait n'importe quoi. Un relevé sur cinq est pris près d'un radiateur.
        var r: [Double] = []
        for i in 0..<100 { if i % 5 == 0 { r.append(120 + Double(i) / 3) } else { r.append(Georeference.wrapped(352 + Double(i * 7 % 13))) } }
        let n = try XCTUnwrap(Georeference.north(r))
        let gap = abs(n.heading - 358); XCTAssertLessThan(min(gap, 360 - gap), 1.5); XCTAssertLessThan(n.accuracy, 8); XCTAssertGreaterThanOrEqual(n.accuracy, 5)
        XCTAssertNil(Georeference.north([10, 11])); XCTAssertNil(Georeference.north((0..<60).map { Double($0) * 6 }), "des caps dans tous les sens ne donnent pas de nord")
    }

    func testCompassAndCameraGiveTheNorth() throws {
        // Un iPhone debout, incliné de 25 degrés, visant à 110 degrés du nord, alors que le scan le voit viser à 40 degrés à droite de -z.
        let a = 110 * Double.pi / 180, t = 25 * Double.pi / 180
        let aim = V3(cos(a) * cos(t), -sin(a) * cos(t), -sin(t)), right = V3(-sin(a), -cos(a), 0), z = aim * -1, top = V3(z.y * right.z - z.z * right.y, z.z * right.x - z.x * right.z, z.x * right.y - z.y * right.x)
        let rows = (right, top, z), gravity = V3(-right.z, -top.z, -z.z), b = 40 * Double.pi / 180, seen = V3(sin(b) * cos(t), -sin(t), -cos(b) * cos(t))
        XCTAssertEqual(try XCTUnwrap(Georeference.heading(rows: rows, gravity: gravity, aim: seen)), 70, accuracy: 1e-6)
        let flipped = (V3(right.x, top.x, z.x), V3(right.y, top.y, z.y), V3(right.z, top.z, z.z))
        XCTAssertEqual(try XCTUnwrap(Georeference.heading(rows: flipped, gravity: gravity, aim: seen)), 70, accuracy: 1e-6, "l'autre convention de matrice")
        XCTAssertNil(Georeference.heading(rows: (V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)), gravity: V3(0, 0, -1), aim: V3(0, -1, 0)), "posé à plat, l'iPhone ne vise aucun cap")
    }
    func testPlaceCanBeReadFromAnotherPoint() {
        let g = Georeference(latitude: 48.8582, longitude: 2.2945, altitude: 35, accuracy: 6, heading: 30), h = g.anchored(at: V3(12, 1, -7)), p = V3(3, 2, 8), a = g.position(of: p), b = h.position(of: p)
        XCTAssertEqual(a.latitude, b.latitude, accuracy: 1e-9); XCTAssertEqual(a.longitude, b.longitude, accuracy: 1e-9); XCTAssertEqual(a.altitude ?? 0, b.altitude ?? 1, accuracy: 1e-9)
    }
    func testBestPlaceWins() {
        let far = Georeference(latitude: 1, longitude: 1, accuracy: 30, heading: 80, headingAccuracy: 9), near = Georeference(latitude: 2, longitude: 2, accuracy: 5), hand = Georeference(latitude: 3, longitude: 3, accuracy: nil, heading: 7)
        let b = Georeference.best(far, near)
        XCTAssertEqual(b?.latitude, 2); XCTAssertEqual(b?.heading, 80, "le nord connu n'est pas perdu"); XCTAssertEqual(Georeference.best(near, hand), hand); XCTAssertEqual(Georeference.best(nil, far), far); XCTAssertNil(Georeference.best(nil, nil))
    }
    func testScanKeepsItsPlaceAndOldScansStillOpen() throws {
        var c = Capture(name: "Salon", skin: Skin(), voxel: 0.02, turn: 0.3)
        let old = try JSONEncoder().encode(c)
        XCTAssertNil(try JSONDecoder().decode(Capture.self, from: old).place)
        c.place = Georeference(latitude: 45, longitude: 3, accuracy: nil, heading: 12)
        XCTAssertEqual(try JSONDecoder().decode(Capture.self, from: JSONEncoder().encode(c)), c)
    }

    private func number<T: FixedWidthInteger>(_ d: Data, _ at: Int, _: T.Type) -> T { d.withUnsafeBytes { (r: UnsafeRawBufferPointer) in T(littleEndian: r.loadUnaligned(fromByteOffset: at, as: T.self)) } }
    private func real(_ d: Data, _ at: Int) -> Double { Double(bitPattern: number(d, at, UInt64.self)) }
    func testPointCloudCarriesThePlace() {
        var s = Skin()
        s.positions = [F3(0, 0, 0), F3(10, 2, 0), F3(0, 0, -20)]; s.normals = [F3](repeating: F3(0, 1, 0), count: 3); s.colours = [SIMD4<UInt8>](repeating: SIMD4(9, 9, 9, 9), count: 3); s.triangles = [0, 1, 2]
        let g = Georeference(latitude: 48.8582, longitude: 2.2945, altitude: 35.4, accuracy: 5, heading: 0), d = s.data(.las, at: g), z = s.data(.laz, at: g), bare = s.data(.las)
        XCTAssertEqual(number(bare, 96, UInt32.self), 227); XCTAssertEqual(real(bare, 155), 0)
        let start = Int(number(d, 96, UInt32.self))
        XCTAssertEqual(start, 321); XCTAssertEqual(number(d, 100, UInt32.self), 1); XCTAssertEqual(number(z, 100, UInt32.self), 2); XCTAssertEqual(number(d, 227 + 54 + 22, UInt16.self), 32631); XCTAssertEqual(d.count, 321 + 3 * 26)
        func point(_ i: Int) -> [Double] { (0..<3).map { Double(number(d, start + i * 26 + $0 * 4, Int32.self)) * 0.001 + real(d, 155 + $0 * 8) } }
        let home = GridPoint(latitude: 48.8582, longitude: 2.2945)!, turn = home.convergence * .pi / 180
        XCTAssertEqual(point(0)[0], home.east, accuracy: 0.001); XCTAssertEqual(point(0)[1], home.north, accuracy: 0.001); XCTAssertEqual(point(0)[2], 35.4, accuracy: 0.001)
        XCTAssertEqual(point(1)[0] - point(0)[0], 10 * cos(turn), accuracy: 0.002); XCTAssertEqual(point(1)[2], 37.4, accuracy: 0.001)
        XCTAssertEqual(point(2)[1] - point(0)[1], 20 * cos(turn), accuracy: 0.002); XCTAssertEqual(point(2)[0] - point(0)[0], -20 * sin(turn), accuracy: 0.002)
    }

    func testPlanGoesOnTheMap() throws {
        let g = Georeference(latitude: 48.8582, longitude: 2.2945, altitude: 35, accuracy: 6, heading: 30, headingAccuracy: 12), (placed, scans) = FloorPlan.example(at: g)
        XCTAssertNil(FloorPlan(scans: scans).geojson(name: "A")); XCTAssertNil(FloorPlan(scans: scans).kml(name: "A"))
        let p = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(placed))
        XCTAssertEqual(try XCTUnwrap(p.place).heading ?? -1, 50, accuracy: 1, "le plan est redressé de 20 degrés")
        // Un coin de mur du scan et le même coin sur le plan tombent au même endroit de la Terre.
        let wall = try XCTUnwrap(scans[0].surfaces.first { $0.isWall }), end = wall.pose.center - wall.pose.x * (wall.width / 2), there = g.position(of: end)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(p.geojson(name: "Maison"))) as? [String: Any]), all = try XCTUnwrap(json["features"] as? [[String: Any]])
        XCTAssertEqual(all.count, p.rooms.count + p.walls.count + p.openings.count)
        var best = Double.infinity
        for f in all { guard let s = f["geometry"] as? [String: Any], let line = s["coordinates"] as? [[Double]] else { continue }; for c in line { best = min(best, hypot((c[0] - there.longitude) * 73_200, (c[1] - there.latitude) * 111_200)) } }
        XCTAssertLessThan(best, 0.1)
        for f in all { guard let s = f["geometry"] as? [String: Any], s["type"] as? String == "Polygon", let r = (s["coordinates"] as? [[[Double]]])?.first else { continue }
            XCTAssertEqual(r.first, r.last)
            var twice = 0.0
            for (u, v) in zip(r, r.dropFirst()) { let ux = u[0] - 2.2945, uy = u[1] - 48.8582, vx = v[0] - 2.2945, vy = v[1] - 48.8582; twice += ux * vy - vx * uy }
            XCTAssertGreaterThan(twice, 0, "contour dans le mauvais sens")
        }
        let k = String(decoding: try XCTUnwrap(p.kml(name: "Maison & jardin")), as: UTF8.self)
        XCTAssertTrue(k.contains("Maison &amp; jardin")); XCTAssertEqual(k.components(separatedBy: "<Placemark>").count - 1, p.rooms.count + p.walls.count)
        let id = UUID(), day = Date(timeIntervalSince1970: 0), ifc = String(decoding: Ifc.data(p, name: "A", id: id, date: day), as: UTF8.self), home = try XCTUnwrap(p.place).position(of: .zero)
        XCTAssertTrue(ifc.contains("(48,51,\(Int(home.latitude * 3600) % 60),")); XCTAssertTrue(ifc.contains("IFCDIRECTION((-0.766"), "le nord du plan"); XCTAssertFalse(String(decoding: Ifc.data(FloorPlan(scans: scans), name: "A", id: id, date: day), as: UTF8.self).contains("(48,51,"))
        var forgotten = p; forgotten.forgetPlace(); XCTAssertNil(forgotten.geojson(name: "A"))
    }
}
