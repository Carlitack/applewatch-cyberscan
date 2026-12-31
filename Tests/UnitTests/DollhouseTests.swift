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

    // MARK: Cadrage

    @Test func everythingFitsBesideTheButtons() throws {
        let b = Dollhouse(plan, storey: nil).bounds, box = Framing.corners(b.min, b.max)
        for (w, h) in [(440.0, 956.0), (360, 330), (956, 440)] {
            let free = Framing.Free(width: w, height: h, left: 14, right: 72, top: h > 900 ? 176 : 12, bottom: h > 900 ? 190 : 12)
            let half = tan(Float(19) * .pi / 180), wide = half * Float(w / h)
            for away in [F3(0.34, 1.15, 0.8), F3(0.8, 0.4, -0.34), F3(-0.6, 0.9, 0.2), F3(0.001, 1, 0)] {
                let back = away / length(away), side = crossed(F3(0, 1, 0), back), right = side / length(side), up = crossed(back, right)
                let eye = try #require(Framing.eye(on: box, right: right, up: up, back: back, half: SIMD2(wide, half), free: free))
                var least = F3(repeating: .infinity), most = -least
                for p in box {
                    let d = p - eye, far = -dotted(d, back)
                    #expect(far > 0.2)
                    let q = F3(dotted(d, right) / far / wide, dotted(d, up) / far / half, 0)
                    least = pointwiseMin(least, q); most = pointwiseMax(most, q)
                }
                #expect(least.x > -free.left - 1e-3 && most.x < free.right + 1e-3 && least.y > -free.bottom - 1e-3 && most.y < free.top + 1e-3)
                // Au plus près : la boîte touche les deux bords d'un même sens.
                let isWide = abs(least.x + free.left) < 2e-3 && abs(most.x - free.right) < 2e-3, isTall = abs(least.y + free.bottom) < 2e-3 && abs(most.y - free.top) < 2e-3
                #expect(isWide || isTall)
            }
        }
        #expect(Framing.eye(on: box, right: F3(1, 0, 0), up: F3(0, 0, -1), back: F3(0, 1, 0), half: SIMD2(0.3, 0.3), free: .init(left: 0.1, right: 0.1)) == nil)
    }
    /// Un mur traversé par le regard vers un meuble doit s'effacer, cloison comprise.
    @Test func wallsInFrontOfFurnitureAreKnown() {
        let house = Dollhouse(plan, storey: nil), walls = house.pieces.filter { $0.layer == .walls }
        var crossings = 0, partitions = 0
        for i in plan.items {
            let target = F3(Float(i.center.x), Float(i.base + i.height / 2), Float(i.center.y))
            for k in 0..<12 {
                let a = Float(k) * .pi / 6, eye = target + F3(cos(a) * 6, 7, sin(a) * 6)
                for w in walls where hits(w, eye, target) {
                    crossings += 1; if w.outward == nil { partitions += 1 }
                    // La face extérieure dépasse de l'épaisseur du mur aux coins.
                    #expect(w.screen?.hides(target, from: eye, margin: 0.3) == true)
                }
            }
        }
        #expect(crossings > 50 && partitions > 10)
        // Vu à la verticale, rien ne gêne.
        for i in plan.items { let t = F3(Float(i.center.x), 1, Float(i.center.y)); #expect(!walls.contains { $0.screen?.hides(t, from: t + F3(0, 8, 0), margin: 0) == true }) }
    }
    private func hits(_ p: Dollhouse.Piece, _ a: F3, _ b: F3) -> Bool {
        let d = b - a
        return stride(from: 0, to: p.triangles.count, by: 3).contains { t in
            let q = (0..<3).map { p.positions[Int(p.triangles[t + $0])] }, e = q[1] - q[0], f = q[2] - q[0], h = crossed(d, f), k = dotted(e, h)
            // Une face vue de derrière ne se dessine pas.
            guard k > 1e-7 else { return false }
            let s = a - q[0], u = dotted(s, h) / k, g = crossed(s, e), v = dotted(d, g) / k, w = dotted(f, g) / k
            return u >= 0 && v >= 0 && u + v <= 1 && w > 0 && w < 1
        }
    }
    @Test func everyModelHasItsPicture() {
        for m in FloorPlan.Model.all {
            let b = Dollhouse(m).bounds, size = b.max - b.min
            #expect(abs(Double(size.x) - m.width) < 0.2 && abs(Double(size.z) - m.depth) < 0.25, "\(m.title) : \(size)")
            #expect(Double(b.max.y) < m.lift + m.height + 0.45 && Double(b.max.y) > (m.lift + m.height) * 0.8, "\(m.title) : \(b.max.y)")
        }
    }
}
