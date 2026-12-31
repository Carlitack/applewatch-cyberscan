import Foundation
import Testing
@testable import Survey

@Suite struct DollhouseTests {
    private let plan = FloorPlan.home

    @Test func everyFurnitureKindIsDrawnInItsBox() throws {
        let house = Dollhouse(plan, storey: nil), drawn = Dictionary(grouping: house.pieces.filter { $0.layer == .furniture && $0.matter != .shade }, by: \.owner)
        for i in plan.items {
            // L'évier encastré est dessiné par le meuble qui le porte.
            if i.kind == .sink, drawn[i.id] == nil { continue }
            let p = try #require(drawn[i.id], "\(i.kind) n'est pas dessiné").flatMap(\.positions)
            let reach = Double(p.map { hypot(Double($0.x) - i.center.x, Double($0.z) - i.center.y) }.max() ?? 0), high = Double(p.map(\.y).max() ?? 0)
            #expect(reach < hypot(i.size.x, i.size.y) / 2 + 0.2, "\(i.kind) déborde")
            // Le robinet dépasse du plan de travail.
            let isTapped = p.count > 0 && plan.items.contains { $0.kind == .sink && Polygon.contains(i.corners, $0.center) }
            #expect(high < i.base + i.height + (isTapped ? 0.45 : 0.16), "\(i.kind) est trop haut")
            #expect(high > i.base + i.height * 0.8, "\(i.kind) est trop bas")
        }
    }
    @Test func piecesAreSound() {
        for p in Dollhouse(plan, storey: nil).pieces {
            #expect(p.normals.count == p.positions.count && p.uvs.count == p.positions.count && p.triangles.count % 3 == 0)
            #expect(p.triangles.allSatisfy { Int($0) < p.positions.count })
            #expect(p.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        }
    }
    @Test func floorsCoverTheRooms() {
        let house = Dollhouse(plan, storey: nil), floors = house.pieces.filter { $0.layer == .floors }
        var area = 0.0
        for p in floors { for i in stride(from: 0, to: p.triangles.count, by: 3) {
            let a = p.positions[Int(p.triangles[i])], b = p.positions[Int(p.triangles[i + 1])], c = p.positions[Int(p.triangles[i + 2])]
            area += abs(Double((b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x))) / 2
        } }
        // Le sol passe aussi sous les portes : un peu plus que la surface des pièces.
        #expect(area > plan.area * 0.99 && area < plan.area * 1.15)
        #expect(Set(floors.map(\.matter)).isSuperset(of: [.planks, .tiles]))
    }
    /// Les ombres se posent sur le sol et les murs, sans passer dans la pièce d'à côté, et les fichiers partagés n'en ont pas.
    @Test func shadesStayInTheirRoom() throws {
        let house = Dollhouse(plan, storey: nil), shades = house.pieces.filter { $0.matter == .shade }
        #expect(shades.contains { $0.layer == .shades && $0.outward == nil } && shades.contains { $0.layer == .shades && $0.outward != nil } && shades.contains { $0.layer == .furniture })
        for p in shades {
            #expect(p.uvs.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 })
            #expect(p.positions.allSatisfy { q in
                let v = V2(Double(q.x), Double(q.z))
                return plan.rooms.contains { r in r.contains(v) || r.outline.indices.contains { k in
                    let a = r.outline[k], b = r.outline[(k + 1) % r.outline.count], t = max(0, min(1, dotted(v - a, b - a) / max(1e-9, dotted(b - a, b - a))))
                    return norm(v - a - (b - a) * t) < 0.05
                } }
            }, "une ombre traverse un mur")
        }
        let g = Grain.shade(side: 16)
        #expect(g.count == 16 * 16 * 4 && g[3] > 90 && g[15 * 4 + 3] == 0 && g[15 * 16 * 4 + 3] == 0)
        #expect(!house.obj([:]).contains { $0.name.contains("shade") })
    }
    @Test func texturesRepeatWithoutSeam() throws {
        #expect(Grain.pixels(.metal) == nil)
        let n = 128, p = try #require(Grain.pixels(.stone, side: n))
        #expect(p.count == n * n * 4)
        // D'un bord à l'autre, pas de saut plus fort qu'entre deux colonnes voisines.
        func jump(_ a: Int, _ b: Int) -> Int { (0..<n).reduce(0) { $0 + abs(Int(p[($1 * n + a) * 4]) - Int(p[($1 * n + b) * 4])) } / n }
        #expect(jump(0, n - 1) <= (0..<n - 1).map { jump($0, $0 + 1) }.max()! + 2)
    }
    @Test func filesHoldEverything() throws {
        let house = Dollhouse(plan, storey: nil), jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9]), images: [Dollhouse.Matter: Data] = [.planks: jpeg, .oak: jpeg]
        let count = house.pieces.filter { $0.layer != .ceilings && $0.matter != .shade }.reduce(0) { $0 + $1.triangles.count / 3 }
        let obj = house.obj(images), text = try String(decoding: obj[0].data(), as: UTF8.self), notes = try String(decoding: obj[1].data(), as: UTF8.self)
        #expect(obj.map(\.name) == ["maquette.obj", "maquette.mtl", "planks.jpg", "oak.jpg"])
        #expect(text.split(separator: "\n").count { $0.hasPrefix("f ") } == count)
        #expect(notes.contains("newmtl planks\nKd 1.0 1.0 1.0") && notes.contains("map_Kd planks.jpg"))
        let usd = try String(decoding: house.usdz(images)[0].data(), as: UTF8.self)
        #expect(usd.count { $0 == "{" } == usd.count { $0 == "}" } && usd.count { $0 == "[" } == usd.count { $0 == "]" })
        #expect(usd.contains("@planks.jpg@") && usd.contains("def Material \"glass\""))
    }
}
