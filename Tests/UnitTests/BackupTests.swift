@testable import Survey
import XCTest

final class BackupTests: XCTestCase {
    private var root = URL.temporaryDirectory
    override func setUpWithError() throws {
        root = URL.temporaryDirectory.appending(path: "sauvegarde-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func filled(_ name: String) throws -> (SurveyArchive, Building, Capture) {
        let a = SurveyArchive(directory: root.appending(path: name)), b = Building(name: "Maison", plan: .example)
        try a.save(b)
        let v = Volume(voxel: 0.05)
        ExampleRoom().scan(into: v)
        let s = v.skin(), c = Capture(name: "Pièce", skin: s, voxel: 0.05)
        try a.save(c, s); try a.save(thumbnail: Data([1, 2, 3]), for: c.id)
        return (a, b, c)
    }

    func testChecksumIsTheStandardOne() {
        XCTAssertEqual(Zip.checksum(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertEqual(Zip.checksum(Data()), 0)
    }

    /// Un nouvel iPhone retrouve tout, et restaurer deux fois ne double rien.
    func testLibraryComesBackWhole() throws {
        let (a, b, c) = try filled("ancien"), file = root.appending(path: "tout.zip"), new = SurveyArchive(directory: root.appending(path: "neuf"))
        try a.backup(to: file, others: ["atlas.json": Data("points".utf8)])
        let r = try new.restore(from: file)
        XCTAssertEqual(r, .init(plans: 1, captures: 1, measures: 0, present: 0, others: ["atlas.json": Data("points".utf8)]))
        XCTAssertEqual(try new.load(), [b]); XCTAssertEqual(try new.loadCaptures(), [c])
        XCTAssertEqual(try new.loadSkin(c.id), try a.loadSkin(c.id)); XCTAssertEqual(try Data(contentsOf: new.thumbnail(c.id)), Data([1, 2, 3]))

        // Renommé depuis : la sauvegarde ne revient pas en arrière.
        var mine = b
        mine.name = "Ma maison"
        try new.save(mine)
        let again = try new.restore(from: file)
        XCTAssertEqual(again.plans, 0); XCTAssertEqual(again.present, 2); XCTAssertEqual(try new.load().map(\.name), ["Ma maison"])
    }

    /// Photos, positions et habillage font partie du scan ; un nom inventé est ignoré.
    func testPhotosAreSavedAndRestored() throws {
        let (a, _, c) = try filled("ancien"), file = root.appending(path: "tout.zip"), new = SurveyArchive(directory: root.appending(path: "neuf"))
        let views = [ExampleRoom().photo(0, width: 32, height: 24).view, ExampleRoom().photo(5, width: 32, height: 24).view]
        let shots = try views.indices.map { i in let u = root.appending(path: "\(i).tmp"); try Data(repeating: UInt8(i + 1), count: 900).write(to: u); return u }
        try a.take(photos: shots, views, for: c.id)
        XCTAssertFalse(a.hasPainting(c.id)); XCTAssertThrowsError(try a.painting(c.id))
        var p = Painting()
        p.positions = [F3(0, 0, 0), F3(1, 0, 0), F3(0, 1, 0)]; p.normals = p.positions.map { _ in F3(0, 0, 1) }; p.spots = p.positions.map { SIMD2($0.x, $0.y) }; p.triangles = [0, 1, 2]; p.side = 64; p.pages = [0..<3]
        try a.save(p, pages: [Data([9, 9])], for: c.id)
        try a.backup(to: file)
        XCTAssertEqual(try new.restore(from: file).captures, 1)
        XCTAssertEqual(new.viewpoints(c.id), views); XCTAssertEqual(try Data(contentsOf: new.photo(c.id, 1)), Data(repeating: 2, count: 900))
        XCTAssertEqual(try new.painting(c.id).painting, p); XCTAssertEqual(try new.painting(c.id).pages, [Data([9, 9])])

        // Une copie retouchée emporte les photos et la surface d'avant.
        let s = try new.loadSkin(c.id), half = s.cropped(low: F3(repeating: -9), high: F3(9, 1, 9)), copy = Capture(name: "Copie", skin: half, voxel: 0.05)
        XCTAssertNil(new.decor(c.id))
        try new.save(copy, half); try new.copyPhotos(from: c.id, to: copy.id, before: s)
        XCTAssertEqual(new.viewpoints(copy.id), views); XCTAssertEqual(new.decor(copy.id)?.positions.count, s.positions.count)
        for f in PhotoFormat.allCases {
            let u = root.appending(path: "x" + f.ending)
            try new.export(c.id, f, to: u)
            let d = try Data(contentsOf: u)
            if f == .glb { XCTAssertEqual(d.prefix(4), Data("glTF".utf8)) } else { XCTAssertGreaterThan(try Zip.entries(d).count, 1) }
        }
        try Zip.write([("sauvegarde.json", { Data("{\"version\":1,\"date\":0}".utf8) })] + ["scan.json", "scan.ply", "photo-12.jpg", "page-x.jpg", "photo-00a1.jpg", "autre.jpg"].map { n in ("Scans/\(c.id.uuidString)/\(n)", { n == "scan.json" ? try JSONEncoder().encode(c) : Data([1]) }) }, to: file)
        let third = SurveyArchive(directory: root.appending(path: "trois"))
        XCTAssertEqual(try third.restore(from: file).captures, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "trois/Scans/\(c.id.uuidString)").path).sorted(), ["scan.json", "scan.ply"])
    }

    /// L'archive s'ouvre avec un outil ordinaire, pas seulement avec notre lecteur.
    func testOtherToolsReadTheArchive() throws {
        let (a, b, _) = try filled("a"), file = root.appending(path: "tout.zip")
        try a.backup(to: file)
        #if os(Linux) || os(macOS)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = ["python3", "-I", "-c", "import zipfile,sys;z=zipfile.ZipFile(sys.argv[1]);assert z.testzip() is None;print('\\n'.join(z.namelist()))", file.path]
        p.standardOutput = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0); XCTAssertTrue(text.contains("Plans/\(b.id.uuidString)/plan.json"), text)
        #endif
    }

    func testDamagedOrForeignFilesAreRefused() throws {
        let (a, _, _) = try filled("a"), file = root.appending(path: "tout.zip"), new = SurveyArchive(directory: root.appending(path: "neuf"))
        try a.backup(to: file)
        let whole = try Data(contentsOf: file)
        for bytes in [Data(), Data("bonjour".utf8), whole.prefix(whole.count / 2)] {
            try Data(bytes).write(to: file)
            XCTAssertThrowsError(try new.restore(from: file))
        }
        // Un octet changé dans un scan : le contrôle le voit, et rien n'est gardé à moitié.
        let e = try XCTUnwrap(Zip.entries(whole).first { $0.name.hasSuffix("scan.ply") })
        var bad = whole
        bad[e.range.lowerBound + e.range.count / 2] ^= 1
        try bad.write(to: file)
        XCTAssertThrowsError(try new.restore(from: file)) { XCTAssertEqual($0 as? Zip.Problem, .damaged(e.name)) }
        XCTAssertEqual(try new.loadCaptures(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.skin(try XCTUnwrap(a.loadCaptures().first).id).path))
    }

    /// Une archive piégée ne peut pas écrire hors de la bibliothèque.
    func testTrappedNamesAreIgnored() throws {
        let file = root.appending(path: "piege.zip"), new = SurveyArchive(directory: root.appending(path: "neuf")), id = UUID().uuidString
        let names = ["Plans/../../dehors.json", "../dehors.json", "/tmp/dehors.json", "Plans/\(id)/../../dehors.json", "Plans/\(id)/autre.sh", "Scans/x/scan.ply"]
        try Zip.write([("sauvegarde.json", { Data(#"{"version":1,"date":0}"#.utf8) })] + names.map { n in (n, { Data("x".utf8) }) }, to: file)
        let r = try new.restore(from: file)
        XCTAssertEqual(r, .init())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["piege.zip"])
    }

    func testMeasuresAreMerged() throws {
        let a = SurveyArchive(directory: root.appending(path: "a")), b = SurveyArchive(directory: root.appending(path: "b")), file = root.appending(path: "m.zip")
        func measure(_ n: String, _ t: Double) -> KeptMeasure { KeptMeasure(name: n, date: Date(timeIntervalSince1970: t), measure: Measure(kind: .distance, value: t, margin: 0.01)) }
        let x = measure("x", 1), y = measure("y", 2)
        try a.save([x, y]); try b.save([x])
        try a.backup(to: file)
        XCTAssertEqual(try b.restore(from: file).measures, 1)
        XCTAssertEqual(try b.measures().map(\.name), ["y", "x"])
    }
}
