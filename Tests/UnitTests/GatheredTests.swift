import XCTest
@testable import Survey

/// Murs et meubles d'un scan libre, gardés pour son plan 3D.
final class GatheredTests: XCTestCase {
    private let room = ExampleRoom()
    private func aside(_ x: Double) -> RoomScan {
        var n = Nudge()
        n.add(turn: .zero, move: V3(x, 0, 0), around: .zero)
        return room.scan.moved(n)
    }
    func testTheFullestWinsAndAnotherRoomIsAdded() {
        var poor = room.scan
        poor.objects = []; poor.surfaces.removeLast()
        XCTAssertEqual(RoomScan.gathered([], poor).count, 1)
        XCTAssertEqual(RoomScan.gathered([poor], room.scan).map(\.objects.count), [1])
        XCTAssertEqual(RoomScan.gathered([room.scan], poor).map(\.objects.count), [1], "un début de relevé ne remplace pas un relevé complet")
        XCTAssertEqual(RoomScan.gathered([room.scan], aside(3.2)).count, 2, "la pièce d'à côté s'ajoute")
        XCTAssertEqual(RoomScan.gathered([room.scan], aside(0.05)).count, 1)
        XCTAssertEqual(RoomScan.gathered([room.scan], nil).count, 1)
        XCTAssertTrue(room.scan.isLaid)
    }
    /// Le plan a la taille de la pièce, et suit un réglage au mètre ruban.
    func testPlanHasTheSizeOfTheRoomAndFollowsItsScale() throws {
        let frames = (0..<ExampleRoom.count).map { Keyframe(room.frame($0), time: Double($0) * Footage.pace) }
        var p = Recording(scans: [room.scan], frames: frames).plan()
        XCTAssertEqual(p.furniture.count, 1)
        let before = p.walls.map(\.length)
        XCTAssertEqual(try XCTUnwrap(before.max()), 3, accuracy: 0.06)
        p.calibrate(1.02)
        for (a, b) in zip(before, p.walls.map(\.length)) { XCTAssertEqual(b / a, 1.02, accuracy: 0.002) }
        p.calibrate(nil)
        for (a, b) in zip(before, p.walls.map(\.length)) { XCTAssertEqual(b, a, accuracy: 0.002) }
    }
}
