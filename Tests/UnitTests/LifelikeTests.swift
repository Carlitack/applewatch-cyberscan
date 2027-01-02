import Foundation
@testable import Survey
import XCTest

final class LifelikeTests: XCTestCase {
    private let id = UUID()
    private var blots: [Lifelike.Blot] {
        (0..<500).map { (i: Int) -> Lifelike.Blot in
            let x = Float(i % 7), y = Float(i % 5) * 0.3, far = (i * 37) % 101, z = Float(far) * 0.1
            return Lifelike.Blot(F3(x, y, z), radius: 0.02, colour: SIMD3<UInt8>(UInt8(i % 256), 10, 20))
        }
    }

    func testReadsWhatItWritesAndRefusesTheRest() throws {
        let d = Lifelike.data(scan: id, blots), v = try Lifelike(data: d)
        XCTAssertEqual(v.scan, id); XCTAssertEqual(v.centres, blots.map(\.centre)); XCTAssertEqual(v.blots.count, 500 * 32)
        XCTAssertEqual(Array(v.blots[24..<32]), [0, 10, 20, 255, 255, 128, 128, 128])
        func problem(_ d: Data) -> Lifelike.Problem? { do { _ = try Lifelike(data: d); return nil } catch { return error as? Lifelike.Problem } }
        XCTAssertEqual(problem(Data()), .unreadable); XCTAssertEqual(problem(d.dropLast()), .unreadable); XCTAssertEqual(problem(d + [0]), .unreadable)
        XCTAssertEqual(problem(Data("PK".utf8) + d), .unreadable)
        var newer = d; newer[4] = 2
        XCTAssertEqual(problem(newer), .newer)
        // Un nombre annoncé énorme ne réserve pas de mémoire ; une position folle est refusée.
        var huge = d; for i in 8..<12 { huge[i] = 255 }
        XCTAssertEqual(problem(huge), .unreadable)
        XCTAssertEqual(problem(Lifelike.data(scan: id, [.init(F3(.nan, 0, 0), radius: 1, colour: .zero)])), .unreadable)
    }
    func testDrawsFromTheFarthest() throws {
        let v = try Lifelike(data: Lifelike.data(scan: id, blots))
        for eye in [F3(3, 1, 5), F3(-20, 0, 0)] {
            let o = v.order(from: eye), far = o.map { length(v.centres[Int($0)] - eye) }
            XCTAssertEqual(Set(o).count, 500)
            for (a, b) in zip(far, far.dropFirst()) { XCTAssertGreaterThan(a, b - 0.001) }
        }
        let one = try Lifelike(data: Lifelike.data(scan: id, [.init(.zero, radius: 1, colour: .zero)]))
        XCTAssertEqual(one.order(from: .zero), [0])
    }
    func testIsKeptWithItsScanOnly() throws {
        let m = FileManager.default, folder = m.temporaryDirectory.appending(path: UUID().uuidString), a = SurveyArchive(directory: folder), file = folder.appending(path: "recu.cwvisite")
        try m.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? m.removeItem(at: folder) }
        try Lifelike.data(scan: id, blots).write(to: file)
        XCTAssertThrowsError(try a.take(lifelike: file)) { XCTAssertEqual($0 as? Lifelike.Problem, .missing) }
        let v = Volume(voxel: 0.1)
        ExampleRoom().scan(into: v)
        let s = v.skin()
        let c = Capture(name: "Pièce", skin: s, voxel: 0.1)
        try a.save(c, s)
        try Lifelike.data(scan: c.id, blots).write(to: file)
        XCTAssertFalse(a.hasLifelike(c.id))
        XCTAssertEqual(try a.take(lifelike: file), c.id); XCTAssertTrue(a.hasLifelike(c.id))
        // Un fichier abîmé ne remplace pas une bonne visite.
        try Data("rien".utf8).write(to: file)
        XCTAssertThrowsError(try a.take(lifelike: file))
        XCTAssertEqual(try Lifelike(data: Data(contentsOf: a.lifelike(c.id))).count, 500)
    }
}
