import Foundation

extension Dollhouse {
    /// Tout ce qui partage une matière, réuni : les logiciels de rendu s'ouvrent plus vite avec vingt objets qu'avec cent.
    struct Bundle { var matter: Matter, layer: Layer, positions: [F3] = [], normals: [F3] = [], spots: [SIMD2<Float>] = [], triangles: [UInt32] = [] }
    func bundles(_ layers: Set<Layer>) -> [Bundle] {
        var out: [Bundle] = []
        for l in Layer.allCases where layers.contains(l) {
            for m in Matter.allCases where m != .shade {
                var b = Bundle(matter: m, layer: l)
                let span = Float(Grain(m).span > 0 ? Grain(m).span : 1)
                for p in pieces where p.layer == l && p.matter == m {
                    let n = UInt32(b.positions.count)
                    b.positions += p.positions; b.normals += p.normals; b.spots += p.uvs.map { $0 / span }; b.triangles += p.triangles.map { $0 + n }
                }
                if !b.triangles.isEmpty { out.append(b) }
            }
        }
        return out
    }
    /// Sans le plafond : on voit l'intérieur dès l'ouverture du fichier.
    public static let shown: Set<Layer> = [.floors, .walls, .frames, .leaves, .furniture]

    /// OBJ, matières et images, à réunir dans une archive. `images` : un JPEG par matière qui a un motif.
    public func obj(_ images: [Matter: Data], layers: Set<Layer> = Dollhouse.shown) -> [(name: String, data: () throws -> Data)] {
        let all = bundles(layers)
        var t = TextBytes(capacity: all.reduce(0) { $0 + $1.positions.count * 80 + $1.triangles.count * 20 }), first = 1
        t.add("# CYBER WATCH, metres, y vers le haut\nmtllib maquette.mtl\n")
        for b in all {
            t.add("o "); t.add(text: "\(b.layer.rawValue)-\(b.matter.rawValue)"); t.line()
            for p in b.positions { t.add("v "); t.add(p, 4); t.line() }
            for s in b.spots { t.add("vt "); t.add(Double(s.x), 4); t.space(); t.add(Double(s.y), 4); t.line() }
            for n in b.normals { t.add("vn "); t.add(n, 3); t.line() }
            t.add("usemtl "); t.add(text: b.matter.rawValue); t.line()
            for i in stride(from: 0, to: b.triangles.count, by: 3) {
                t.add("f")
                for c in 0..<3 { let v = Int(b.triangles[i + c]) + first; t.space(); t.add(v); t.add("/"); t.add(v); t.add("/"); t.add(v) }
                t.line()
            }
            first += b.positions.count
        }
        let used = Matter.allCases.filter { m in all.contains { $0.matter == m } }
        let notes = used.map { m -> String in
            let g = Grain(m), c = images[m] == nil ? g.colour : SIMD3(repeating: 1)
            let shine = Int((1 - g.roughness) * 200)
            return "newmtl \(m.rawValue)\nKd \(c.x) \(c.y) \(c.z)\nKs 0.1 0.1 0.1\nNs \(shine)\nd \(g.opacity)\nillum 2\n" + (images[m] == nil ? "" : "map_Kd \(m.rawValue).jpg\n")
        }.joined()
        let text = t.data
        return [("maquette.obj", { text }), ("maquette.mtl", { Data(notes.utf8) })] + used.compactMap { m in images[m].map { d in ("\(m.rawValue).jpg", { d }) } }
    }

    /// Contenu d'un USDZ, pour la réalité augmentée. À écrire calé sur 64 octets.
    public func usdz(_ images: [Matter: Data], layers: Set<Layer> = Dollhouse.shown) -> [(name: String, data: () throws -> Data)] {
        let all = bundles(layers), used = Matter.allCases.filter { m in all.contains { $0.matter == m } }
        var t = TextBytes(capacity: all.reduce(0) { $0 + $1.positions.count * 90 + $1.triangles.count * 9 })
        // Posée au milieu : en réalité augmentée, la maquette apparaît devant soi.
        let b = bounds, middle = F3((b.min.x + b.max.x) / 2, b.min.y, (b.min.z + b.max.z) / 2)
        t.add("#usda 1.0\n(\n    defaultPrim = \"Maquette\"\n    metersPerUnit = 1\n    upAxis = \"Y\"\n)\n\ndef Xform \"Maquette\" (\n    kind = \"component\"\n)\n{\n")
        for (k, o) in all.enumerated() {
            func list(_ n: Int, _ body: (inout TextBytes, Int) -> Void) { for i in 0..<n { if i > 0 { t.add(",") }; body(&t, i) }; t.add("]") }
            func triple(_ t: inout TextBytes, _ v: F3, _ digits: Int) { t.add("("); t.add(Double(v.x), digits); t.add(","); t.add(Double(v.y), digits); t.add(","); t.add(Double(v.z), digits); t.add(")") }
            let low = o.positions.reduce(o.positions[0], pointwiseMin) - middle, high = o.positions.reduce(o.positions[0], pointwiseMax) - middle
            t.add("    def Mesh \"Objet"); t.add(k); t.add("\" (\n        prepend apiSchemas = [\"MaterialBindingAPI\"]\n    )\n    {\n        uniform bool doubleSided = 1\n        uniform token subdivisionScheme = \"none\"\n        float3[] extent = [")
            triple(&t, low, 4); t.add(","); triple(&t, high, 4)
            t.add("]\n        rel material:binding = </Maquette/"); t.add(text: o.matter.rawValue); t.add(">\n        int[] faceVertexCounts = [")
            list(o.triangles.count / 3) { t, _ in t.add(3) }
            t.add("\n        int[] faceVertexIndices = [")
            list(o.triangles.count) { t, i in t.add(Int(o.triangles[i])) }
            t.add("\n        point3f[] points = [")
            list(o.positions.count) { t, i in triple(&t, o.positions[i] - middle, 4) }
            t.add("\n        normal3f[] normals = [")
            list(o.normals.count) { t, i in triple(&t, o.normals[i], 3) }
            t.add(" (\n            interpolation = \"vertex\"\n        )\n        texCoord2f[] primvars:st = [")
            list(o.spots.count) { t, i in t.add("("); t.add(Double(o.spots[i].x), 4); t.add(","); t.add(Double(o.spots[i].y), 4); t.add(")") }
            t.add(" (\n            interpolation = \"vertex\"\n        )\n    }\n")
        }
        for m in used {
            let g = Grain(m), n = m.rawValue, path = "/Maquette/\(n)"
            // Une couleur de fichier 3D est linéaire, la nôtre est celle de l'écran.
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            let c = [g.colour.x, g.colour.y, g.colour.z].map { String(format: "%.4f", linear($0)) }.joined(separator: ", ")
            var s = "    def Material \"\(n)\"\n    {\n        token outputs:surface.connect = <\(path)/Surface.outputs:surface>\n        def Shader \"Surface\"\n        {\n            uniform token info:id = \"UsdPreviewSurface\"\n"
            s += images[m] == nil ? "            color3f inputs:diffuseColor = (\(c))\n" : "            color3f inputs:diffuseColor.connect = <\(path)/Image.outputs:rgb>\n"
            s += "            float inputs:roughness = \(g.roughness)\n            float inputs:metallic = \(g.metalness)\n            float inputs:opacity = \(g.opacity)\n            token outputs:surface\n        }\n"
            if images[m] != nil {
                s += "        def Shader \"Image\"\n        {\n            uniform token info:id = \"UsdUVTexture\"\n            asset inputs:file = @\(n).jpg@\n            float2 inputs:st.connect = <\(path)/Place.outputs:result>\n"
                s += "            token inputs:sourceColorSpace = \"sRGB\"\n            token inputs:wrapS = \"repeat\"\n            token inputs:wrapT = \"repeat\"\n            float3 outputs:rgb\n        }\n"
                s += "        def Shader \"Place\"\n        {\n            uniform token info:id = \"UsdPrimvarReader_float2\"\n            string inputs:varname = \"st\"\n            float2 outputs:result\n        }\n"
            }
            t.add(text: s + "    }\n")
        }
        t.add("}\n")
        let text = t.data
        return [("maquette.usda", { text })] + used.compactMap { m in images[m].map { d in ("\(m.rawValue).jpg", { d }) } }
    }
}

extension FloorPlan {
    /// Mur le plus proche d'un point touché sur la maquette.
    public func wall(near p: V3, storey: Int? = nil) -> Wall? {
        let q = V2(p.x, p.z)
        return walls.filter { (storey == nil || $0.storey == storey) && $0.length > 0.05 && p.y > $0.base - 0.3 && p.y < $0.base + $0.height + 0.3 }.min { Self.gap(q, $0) < Self.gap(q, $1) }
    }
    /// Coins utiles à une mesure : pieds et têtes des murs, bords des ouvertures, coins des meubles.
    public func corners(storey: Int? = nil) -> [V3] {
        var out: [V3] = []
        for r in rooms where storey == nil || r.storey == storey { for c in r.outline { out += [V3(c.x, r.base, c.y), V3(c.x, r.base + r.height, c.y)] } }
        for o in openings where storey == nil || o.storey == storey { for c in [o.start, o.end] { out += [V3(c.x, o.base, c.y), V3(c.x, o.base + o.height, c.y)] } }
        for i in items where storey == nil || i.storey == storey { for c in Furniture.settled(i, self).corners { out += [V3(c.x, i.base, c.y), V3(c.x, i.base + i.height, c.y)] } }
        return out
    }
    /// Dimensions d'un meuble dans son sens habituel : largeur de face, profondeur, hauteur.
    public func dimensions(of i: Item) -> (width: Double, depth: Double, height: Double) { let s = Furniture.settled(i, self); return (s.size.x, s.size.y, i.height) }
}
