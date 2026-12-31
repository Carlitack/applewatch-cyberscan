@testable import Survey
import XCTest

final class PinTests: XCTestCase {
    private var root = URL.temporaryDirectory
    override func setUpWithError() throws {
        root = URL.temporaryDirectory.appending(path: "notes-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testPinsKeepTheirAttachmentsAndNothingElse() throws {
        let a = SurveyArchive(directory: root), b = Building(name: "Maison", plan: .example), photo = UUID(), memo = Pin.Memo(seconds: 4.2)
        try a.save(b)
        XCTAssertEqual(a.pins(on: .plan(b.id)), [])
        try a.save(photo: Data([1]), photo, on: .plan(b.id)); try Data([2]).write(to: a.attachment(memo.id, .memo, on: .plan(b.id)))
        var p = b.plan.pinned(at: V2(1, 1), storey: 0)
        p.photos = [photo]; p.memos = [memo]; p.note = "\n  \nFuite\nsous l'évier"
        XCTAssertEqual(p.name(1), "Fuite"); XCTAssertEqual(Pin(place: .zero).name(3), "Note 3")
        try a.save([p], on: .plan(b.id))
        XCTAssertEqual(try Data(contentsOf: a.attachment(photo, .photo, on: .plan(b.id))), Data([1]))
        XCTAssertEqual(b.plan.spot(of: p).x, 1, accuracy: 1e-9)

        // La sauvegarde emporte la note, sa photo et son mémo.
        let file = root.appending(path: "tout.zip"), new = SurveyArchive(directory: root.appending(path: "neuf"))
        try a.backup(to: file)
        XCTAssertEqual(try new.restore(from: file).plans, 1)
        XCTAssertEqual(new.pins(on: .plan(b.id)), [p]); XCTAssertEqual(try Data(contentsOf: new.attachment(memo.id, .memo, on: .plan(b.id))), Data([2]))

        p.photos = []
        try a.save([p], on: .plan(b.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.attachment(photo, .photo, on: .plan(b.id)).path), "une photo retirée ne reste pas sur l'iPhone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.attachment(memo.id, .memo, on: .plan(b.id)).path)); XCTAssertEqual(try a.load(), [b])
    }
    func testOnlyRealNamesAreAttachments() {
        let id = UUID()
        XCTAssertTrue(SurveyArchive.isAttachment("repere-\(id.uuidString).jpg")); XCTAssertTrue(SurveyArchive.isAttachment("repere-\(id.uuidString).m4a"))
        for n in ["repere-\(id.uuidString).png", "repere-\(id.uuidString.lowercased()).jpg", "repere-../../x.jpg", "repere-.jpg", "\(id.uuidString).jpg", "repere-\(id.uuidString)x.jpg"] { XCTAssertFalse(SurveyArchive.isAttachment(n), n) }
    }
    /// Une copie retouchée garde les notes de ce qu'elle montre encore.
    func testPinsFollowACopy() throws {
        let a = SurveyArchive(directory: root), v = Volume(voxel: 0.05)
        ExampleRoom().scan(into: v)
        let s = v.skin(), c = Capture(name: "Pièce", skin: s, voxel: 0.05), top = s.bounds.max.y, half = s.cropped(low: F3(repeating: -99), high: F3(99, (s.bounds.min.y + top) / 2, 99)), d = Capture(name: "Copie", skin: half, voxel: 0.05)
        try a.save(c, s); try a.save(d, half)
        let low = s.positions.min { $0.y < $1.y }!, high = s.positions.max { $0.y < $1.y }!, photo = UUID()
        try a.save(photo: Data([7]), photo, on: .scan(c.id))
        try a.save([Pin(title: "Bas", place: V3(Double(low.x), Double(low.y), Double(low.z)), photos: [photo]), Pin(title: "Haut", place: V3(Double(high.x), Double(high.y), Double(high.z)))], on: .scan(c.id))
        try a.copyPins(from: c.id, to: d.id) { half.isNear($0, within: 0.3) ? $0 : nil }
        XCTAssertEqual(a.pins(on: .scan(d.id)).map(\.title), ["Bas"]); XCTAssertEqual(a.pins(on: .scan(c.id)).count, 2)
        XCTAssertEqual(try Data(contentsOf: a.attachment(photo, .photo, on: .scan(d.id))), Data([7]))
    }
}

final class MosaicTests: XCTestCase {
    /// Un point marqué, l'image tournée, puis le cadre remis : il retombe sur le point.
    func testBoxesFollowTheImageBack() {
        let w = 40, h = 30, x = 31, y = 7
        // Tourner d'un quart de tour vers la droite : le coin en haut à gauche passe en haut à droite.
        var p = (Double(x) + 0.5, Double(y) + 0.5), size = (Double(w), Double(h))
        for q in 0..<4 {
            let b = Mosaic.Box(x: (p.0 - 0.5) / size.0, y: (p.1 - 0.5) / size.1, width: 1 / size.0, height: 1 / size.1).unturned(q)
            XCTAssertEqual(b.x * Double(w), Double(x), accuracy: 1e-9, "\(q)"); XCTAssertEqual(b.y * Double(h), Double(y), accuracy: 1e-9, "\(q)")
            XCTAssertEqual(b.width * Double(w), 1, accuracy: 1e-9); XCTAssertEqual(b.height * Double(h), 1, accuracy: 1e-9)
            p = (size.1 - p.1, p.0); size = (size.1, size.0)
        }
    }
    func testFaceIsHiddenAndTheRestIsUntouched() {
        let w = 200, h = 160
        for bytes in [3, 4] {
            let image = (0..<(w * h * bytes)).map { UInt8(truncatingIfNeeded: $0 &* 2_654_435_761 >> 7) }
            var out = image
            Mosaic.hide([.init(x: 0.4, y: 0.4, width: 0.2, height: 0.25), .init(x: 0.95, y: 0.9, width: 0.3, height: 0.3)], in: &out, width: w, height: h, bytes: bytes)
            func same(_ x: Int, _ y: Int) -> Bool { (0..<3).allSatisfy { out[(y * w + x) * bytes + $0] == image[(y * w + x) * bytes + $0] } }
            for (x, y) in [(0, 0), (60, 60), (199, 0), (0, 159), (100, 130)] { XCTAssertTrue(same(x, y)) }
            // Dans le visage, il ne reste qu'une poignée de couleurs.
            var colours: Set<[UInt8]> = []
            for y in 64..<104 { for x in 80..<120 { colours.insert((0..<3).map { out[(y * w + x) * bytes + $0] }) } }
            XCTAssertLessThan(colours.count, 40); XCTAssertGreaterThan(colours.count, 1)
            if bytes == 4 { XCTAssertTrue(stride(from: 3, to: out.count, by: 4).allSatisfy { out[$0] == image[$0] }) }
        }
        XCTAssertEqual(Mosaic.distinct([.init(x: 0, y: 0, width: 0.2, height: 0.2), .init(x: 0.02, y: 0.01, width: 0.19, height: 0.2), .init(x: 0.6, y: 0, width: 0.1, height: 0.1)]).count, 2)
    }
}
