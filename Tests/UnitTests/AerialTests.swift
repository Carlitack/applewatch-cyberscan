@testable import Atlas
import CyberCore
import Foundation
import SensorKit
import XCTest

final class AerialTests: XCTestCase {
    private let tower = GeoPoint(latitude: 48.85837, longitude: 2.294481)

    /// Répond selon l'hôte, et retient les hôtes demandés.
    private actor Fake: HTTPClient {
        let answers: [String: Result<Data, CyberError>]
        private(set) var asked: [String] = []
        init(_ a: [String: Result<Data, CyberError>]) { answers = a }
        func get(_ r: HTTPRequest) async throws -> Data { asked.append(r.url.host!); return try answers[r.url.host!]!.get() }
    }
    private func jpeg(_ n: Int) -> Data { Data([0xFF, 0xD8]) + Data(count: n) }
    private let ign = "data.geopf.fr", eox = "tiles.maps.eox.at"

    func testProjectionMatchesKnownPointAndComesBack() {
        let m = AerialView.project(tower)
        XCTAssertEqual(m.x, 255_420, accuracy: 5)
        XCTAssertEqual(m.y, 6_250_866, accuracy: 60)
        let back = AerialView.unproject(x: m.x, y: m.y)
        XCTAssertEqual(back.latitude, tower.latitude, accuracy: 1e-9)
        XCTAssertEqual(back.longitude, tower.longitude, accuracy: 1e-9)
    }
    func testOffsetsPointTheRightWay() {
        let v = AerialView(center: tower, zoom: 17)
        let north = v.offset(of: GeoPoint(latitude: 48.859, longitude: 2.294481)), east = v.offset(of: GeoPoint(latitude: 48.85837, longitude: 2.2955))
        XCTAssertLessThan(north.y, 0); XCTAssertEqual(north.x, 0, accuracy: 1e-6)
        XCTAssertGreaterThan(east.x, 0)
    }
    func testGroundFollowsTheFinger() {
        let v = AerialView(center: tower, zoom: 17), o = v.dragged(x: 30, y: -20).offset(of: tower)
        XCTAssertEqual(o.x, 30, accuracy: 1e-6); XCTAssertEqual(o.y, -20, accuracy: 1e-6)
    }
    func testDragAcrossTheDateLineStaysValid() {
        let p = AerialView(center: GeoPoint(latitude: 0, longitude: 179.99), zoom: 5).dragged(x: -200, y: 0).center
        XCTAssertTrue((-180...180).contains(p.longitude)); XCTAssertLessThan(p.longitude, 0)
    }
    func testAddress() {
        let u = AerialView(center: tower, zoom: 17).url(.ign, width: 211, height: 257, scale: 2).absoluteString
        XCTAssertTrue(u.contains("WIDTH=422&HEIGHT=514")); XCTAssertFalse(u.contains("e+"))
        XCTAssertEqual(AerialView(center: tower, zoom: 99).zoom, 19.5)
    }
    func testFranceUsesOnlyIGN() async throws {
        let f = Fake([ign: .success(jpeg(40_000))])
        let r = try await AerialView(center: tower, zoom: 17).photo(width: 211, height: 257, scale: 2, http: f)
        XCTAssertEqual(r.source, .ign)
        let asked = await f.asked; XCTAssertEqual(asked, [ign])
    }
    func testBlankFailedOrXMLAnswersFallBack() async throws {
        for bad: Result<Data, CyberError> in [.success(jpeg(4_189)), .success(Data("<ServiceException/>".utf8)), .failure(.unavailable("x"))] {
            let r = try await AerialView(center: tower, zoom: 13).photo(width: 211, height: 257, scale: 2, http: Fake([ign: bad, eox: .success(jpeg(5_000))]))
            XCTAssertEqual(r.source, .sentinel)
        }
    }
    func testNothingAnywhereIsAnError() async {
        let f = Fake([ign: .success(jpeg(10)), eox: .success(Data("<x/>".utf8))])
        do { _ = try await AerialView(center: tower, zoom: 13).photo(width: 211, height: 257, scale: 2, http: f); XCTFail() } catch {}
    }
}
