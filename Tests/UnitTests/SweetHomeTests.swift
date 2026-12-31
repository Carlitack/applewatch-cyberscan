@testable import Survey
import XCTest
#if canImport(FoundationXML)
import FoundationXML
#endif

final class SweetHomeTests: XCTestCase {
    private final class Reader: NSObject, XMLParserDelegate {
        var tags: [(name: String, attributes: [String: String])] = []
        func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) { tags.append((n, a)) }
        func all(_ n: String) -> [[String: String]] { tags.filter { $0.name == n }.map(\.attributes) }
    }
    private func read(_ p: FloorPlan, _ name: String = "Maison <d'essai> & \"co\"") throws -> Reader {
        let r = Reader(), x = XMLParser(data: Data(SweetHome.xml(p, name: name).utf8))
        x.delegate = r
        XCTAssertTrue(x.parse(), "\(String(describing: x.parserError))")
        return r
    }

    func testPlanIsWrittenOnceInCentimetres() throws {
        let plan = FloorPlan.example, r = try read(plan)
        XCTAssertEqual(r.all("home").first?["name"], "Maison <d'essai> & \"co\"")
        XCTAssertEqual(r.all("level").count, 2); XCTAssertEqual(r.all("room").count, 3); XCTAssertEqual(r.all("pieceOfFurniture").count, plan.items.count)
        // Salon et Chambre : trois murs dehors chacun, et un seul entre les deux. En haut : quatre.
        let walls = r.all("wall")
        XCTAssertEqual(walls.count, 3 + 3 + 1 + 4)
        let shared = walls.filter { abs((Double($0["thickness"] ?? "") ?? 0) - 10) < 0.6 }
        XCTAssertEqual(shared.count, 1)
        // La porte entre deux pièces n'existe qu'une fois, sur l'axe du mur.
        let door = try XCTUnwrap(r.all("doorOrWindow").first { $0["name"] == "Porte" })
        XCTAssertEqual(r.all("doorOrWindow").filter { $0["name"] == "Porte" }.count, 1)
        XCTAssertEqual(Double(door["width"] ?? "") ?? 0, 90, accuracy: 1); XCTAssertEqual(Double(door["x"] ?? "") ?? 0, ((Double(shared[0]["xStart"] ?? "") ?? 0) + (Double(shared[0]["xEnd"] ?? "") ?? 0)) / 2, accuracy: 1)
        XCTAssertEqual(Set(walls.compactMap { $0["id"] }).count, walls.count)
        let levels = Set(r.all("level").compactMap { $0["id"] })
        for t in r.tags { if let l = t.attributes["level"] { XCTAssertTrue(levels.contains(l)) } }
    }
    func testPartitionsRoutesAndFixturesAreIncluded() throws {
        var p = FloorPlan.example
        let o = p.rooms[0].outline.reduce(p.rooms[0].outline[0], pointwiseMin), before = try read(p).all("wall").count
        try p.build([o + V2(2.4, 0), o + V2(2.4, 4)], storey: 0)
        p.add(.socket, at: o + V2(3, 0), storey: 0)
        p.lay(.cold, along: [o + V2(2, 1), o + V2(3, 1)], storey: 0)
        let r = try read(p)
        // Le mur du haut et celui du bas sont coupés en deux.
        XCTAssertEqual(r.all("wall").count, before + 3); XCTAssertEqual(r.all("room").count, 4); XCTAssertEqual(r.all("polyline").count, 1); XCTAssertEqual(r.all("label").count, 1)
        XCTAssertEqual(r.all("wall").filter { $0["thickness"] == "7.20" }.count, 1)
    }
    /// Une archive avec la fiche et mes propres formes : rien ne dépend du catalogue du logiciel.
    func testArchiveHoldsEveryModel() throws {
        let u = URL.temporaryDirectory.appending(path: "maison-\(UUID()).sh3d")
        defer { try? FileManager.default.removeItem(at: u) }
        try Building(name: "Maison", plan: .example).writeSweetHome(to: u)
        let d = try Data(contentsOf: u), e = try Zip.entries(d), names = Set(e.map(\.name))
        XCTAssertEqual(names, ["Home.xml", "0", "1", "2", "3", "4"])
        let r = try read(.example)
        for t in r.tags { for k in ["model", "icon"] { if let m = t.attributes[k] { XCTAssertTrue(names.contains(m)) } } }
        XCTAssertEqual(try Zip.content(XCTUnwrap(e.first { $0.name == "0" }), in: d).prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        for m in ["1", "2", "3", "4"] {
            let s = String(decoding: try Zip.content(XCTUnwrap(e.first { $0.name == m }), in: d), as: UTF8.self), v = s.split(separator: "\n").filter { $0.hasPrefix("v ") }.map { $0.split(separator: " ").dropFirst().compactMap { Double($0) } }
            // Le logiciel étire la forme à la taille demandée : elle doit remplir son cube.
            for k in 0..<3 { XCTAssertEqual(v.map { $0[k] }.min(), 0); XCTAssertEqual(v.map { $0[k] }.max(), 1) }
            // Faces tournées vers l'extérieur : le volume est positif.
            var volume = 0.0
            for f in s.split(separator: "\n") where f.hasPrefix("f ") {
                let i = f.split(separator: " ").dropFirst().compactMap { Int($0) }.map { V3(v[$0 - 1][0], v[$0 - 1][1], v[$0 - 1][2]) }
                volume += dot(i[0], cross(i[1], i[2])) + dot(i[0], cross(i[2], i[3]))
            }
            XCTAssertGreaterThan(volume, 0, m)
        }
    }
}
