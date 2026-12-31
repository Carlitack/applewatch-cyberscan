import Foundation
import Testing
@testable import Survey

@Suite struct PlacingTests {
    private func model(_ t: String) throws -> FloorPlan.Model { try #require(FloorPlan.Model.all.first { $0.title == t }) }

    @Test func addedSofaStandsAgainstTheWall() throws {
        var p = FloorPlan.home
        let room = try #require(p.rooms.first { $0.name == "Chambre" }), count = p.items.count, before = p
        let c = room.center, sofa = try model("Canapé"), made = p.add(sofa, at: c + V2(-1.2, 0), storey: 0), id = try #require(made), i = try #require(p.items.first { $0.id == id })
        #expect(p.items.count == count + 1 && i.room == room.id)
        #expect(i.corners.allSatisfy { q in Polygon.contains(room.outline, q + (c - q) * 0.02) })
        // Le dos touche un mur.
        let back = i.center - V2(-sin(i.angle), cos(i.angle)) * (i.size.y / 2)
        #expect(p.walls(of: room.id).contains { FloorPlan.gap(back, $0) < 0.001 })
        let outside = p.add(sofa, at: V2(-5, -5), storey: 0)
        #expect(outside == nil)
        // Tout s'enregistre et se relit, puis s'annule.
        let copy = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(p))
        #expect(copy.items == p.items)
        p.restore(before.edits)
        #expect(p.items == before.items)
    }
    @Test func scannedFurnitureMovesTurnsAndResizes() throws {
        var p = FloorPlan.home
        let bed = try #require(p.items.first { $0.kind == .bed }), room = try #require(p.rooms.first { $0.id == bed.room })
        p.move(item: bed.id, to: room.center)
        var i = try #require(p.items.first { $0.id == bed.id })
        #expect(norm(i.center - room.center) < 0.15 && p.isPlaced(bed.id))
        #expect(abs(i.size.x * i.size.y - bed.size.x * bed.size.y) < 1e-9)
        let a = i.angle
        p.turn(item: bed.id, by: .pi / 2)
        i = try #require(p.items.first { $0.id == bed.id })
        #expect(abs(abs(remainder(i.angle - a, 2 * .pi)) - .pi / 2) < 1e-9)
        try p.resize(item: bed.id, width: 1.4)
        #expect(p.items.first { $0.id == bed.id }?.size.x == 1.4)
        var q = p
        #expect(throws: FloorPlan.EditError.doesNotFit) { try q.resize(item: bed.id, width: 0.001) }
        p.replace(item: bed.id, with: try model("Table"))
        #expect(p.items.first { $0.id == bed.id }?.kind == .table)
        p.remove(bed.id)
        #expect(!p.items.contains { $0.id == bed.id })
    }
    @Test func rulerGivesLengthAndArea() {
        var r = Ruler()
        for p in [V3(0, 0, 0), V3(3, 0, 0), V3(3, 4, 0)] { r.add(p) }
        #expect(abs(r.length - 7) < 1e-9 && r.area == nil)
        r.add(V3(0, 4, 0)); r.add(V3(0.01, 0, 0))
        #expect(r.isClosed && abs((r.area ?? 0) - 12) < 1e-9 && abs(r.length - 14) < 1e-9)
        r.undo(); r.undo()
        #expect(!r.isClosed && r.points.count == 3)
    }
    @Test func symbolsStayInTheirBox() {
        let p = FloorPlan.home
        for i in p.items {
            let l = Symbols.lines(of: i, on: p)
            #expect(!l.isEmpty)
            let s = Furniture.settled(i, p)
            for q in l.flatMap(\.points) { #expect(norm(q - s.center) < norm(s.size) / 2 + 1e-6) }
        }
    }
}
