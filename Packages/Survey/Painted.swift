import Foundation

/// Photo gardée avec un scan : d'où elle a été prise, et sa taille.
public struct Viewpoint: Codable, Sendable, Equatable {
    public var camera: DepthCamera, width: Int, height: Int
    /// Lumière ramenée à celle des autres photos : multiplier, puis ajouter.
    public var gain: Float = 1, lift: Float = 0
    /// Dernière image de profondeur gardée avant cette photo : sa correction de trajet est aussi la sienne.
    public var moment: Int?
    public init(camera: DepthCamera, width: Int, height: Int) { self.camera = camera; self.width = width; self.height = height }
    /// Suit la surface agrandie ou réduite, comme `Skin.scaled`.
    public func scaled(_ k: Double) -> Viewpoint {
        var out = self
        out.camera.pose.center = camera.pose.center * k
        return out
    }
    /// Tourne avec la surface autour de la verticale, comme `Skin.turned`.
    public func turned(_ angle: Float) -> Viewpoint {
        let c = cos(Double(angle)), s = sin(Double(angle))
        func turn(_ p: V3) -> V3 { V3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) }
        var out = self
        out.camera.pose = Pose(x: turn(camera.pose.x), y: turn(camera.pose.y), z: turn(camera.pose.z), center: turn(camera.pose.center))
        return out
    }
}

/// Choisit les photos à garder pendant un scan : assez pour tout montrer, nettes de préférence.
public struct PhotoPicker: Sendable {
    /// Écart entre deux photos, en mètres, et nombre à ne pas dépasser.
    public let step: Double, most: Int
    /// L'iPhone bouge trop vite pour une photo nette, et il en manque une ici.
    public private(set) var isHurried = false
    private var kept: [(place: V3, look: V3)] = []
    private var last: (time: Double, pose: Pose)?
    private var hurriedAt: Double?
    public init(step: Double = 0.12, most: Int = 400) { self.step = step; self.most = most }
    /// Photos déjà prises, à la reprise d'un scan.
    public mutating func remember(_ v: [Viewpoint]) { kept += v.map { ($0.camera.pose.center, $0.camera.pose.z) } }

    /// À appeler à chaque image. `exposure` en secondes, `focal` en pixels de la photo.
    public mutating func wants(_ p: Pose, at t: Double, exposure: Double, focal: Double) -> Bool {
        defer { last = (t, p) }
        guard kept.count < most, let last, t > last.time, t - last.time < 0.5 else { hurry(false, t); return false }
        func angle(_ a: V3, _ b: V3) -> Double { acos(max(-1, min(1, dot(a, b)))) }
        // Flou de bougé, en pixels, sur ce qui se trouve à 1,50 m.
        let turned = max(angle(p.z, last.pose.z), angle(p.x, last.pose.x)), moved = norm(p.center - last.pose.center) / 1.5
        let blur = (turned + moved) / (t - last.time) * exposure * focal
        // De plus en plus espacées : un long scan garde de la place jusqu'au bout.
        let need = 1 + Double(kept.count) / 300, gap = kept.map { norm(p.center - $0.place) / step + angle(p.z, $0.look) / (10 * .pi / 180) }.min() ?? .infinity
        // Plus l'endroit manque de photos, plus on accepte un léger flou : une photo un peu douce vaut mieux qu'un trou.
        let late = gap / need, limit = late < 1.5 ? 2.0 : late < 2.5 ? 4 : 7
        hurry(late >= 2.5 && blur >= limit, t)
        guard late >= 1, blur < limit else { return false }
        kept.append((p.center, p.z))
        return true
    }
    /// Un geste vif d'un instant ne compte pas.
    private mutating func hurry(_ isFast: Bool, _ t: Double) {
        guard isFast else { hurriedAt = nil; isHurried = false; return }
        if hurriedAt == nil { hurriedAt = t }
        isHurried = t - (hurriedAt ?? t) >= 0.5
    }
}

/// Partage d'un scan avec ses photos.
public enum PhotoFormat: String, CaseIterable, Sendable, Identifiable {
    case usdz, glb, obj, photos
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .usdz: "Réalité augmentée (USDZ)"
        case .glb: "Modèle avec photos (GLB)"
        case .obj: "Modèle avec photos (OBJ)"
        case .photos: "Photos et positions"
        }
    }
    public var detail: String {
        switch self {
        case .usdz: "S'ouvre sur tout iPhone, iPad ou Mac"
        case .glb: "Blender, Windows, sites web"
        case .obj: "Archive : modèle et images séparés"
        case .photos: "Pour COLMAP, Nerfstudio, RealityScan"
        }
    }
    /// Fin du nom de fichier.
    public var ending: String { switch self { case .usdz: ".usdz"; case .glb: " - photos.glb"; case .obj: " - photos.zip"; case .photos: " - photos et positions.zip" } }
}

extension Painter {
    /// Positions et lumières des photos après recalage.
    public func viewpoints(_ v: [Viewpoint]) -> [Viewpoint] {
        zip(v, eyes).map { v, e in
            func d(_ f: F3) -> V3 { V3(Double(f.x), Double(f.y), Double(f.z)) }
            var out = v
            out.camera.pose = Pose(x: d(e.x), y: d(e.y), z: d(e.z), center: d(e.o))
            out.gain = e.gain.x; out.lift = e.lift.x
            return out
        }
    }
}

// MARK: Fichier gardé par l'app

extension Painting {
    private static let mark: UInt32 = 0x3148_5743
    public var data: Data {
        var d = Data()
        for v in [Self.mark, UInt32(side), UInt32(positions.count), UInt32(triangles.count), UInt32(pages.count)] { d.append(v) }
        for p in pages { d.append(UInt32(p.lowerBound)); d.append(UInt32(p.upperBound)) }
        d.append(Float(covered).bitPattern); d.append(Float(grain).bitPattern)
        d.append(flat(positions)); d.append(flat(normals)); d.append(spots.withUnsafeBytes { Data($0) }); d.append(triangles.withUnsafeBytes { Data($0) })
        return d
    }
    public init(data d: Data) throws {
        let d = d.startIndex == 0 ? d : Data(d)
        func whole(_ i: Int) -> Int { d.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self))) } }
        guard d.count >= 28, whole(0) == Int(Self.mark) else { throw Skin.ReadError.damaged }
        let n = whole(2), t = whole(3), k = whole(4), head = 28 + k * 8
        guard k <= 64, t % 3 == 0, d.count == head + n * 32 + t * 4 else { throw Skin.ReadError.damaged }
        side = whole(1)
        pages = try (0..<k).map { let a = whole(5 + $0 * 2), b = whole(6 + $0 * 2); guard a <= b, b <= t, a % 3 == 0, b % 3 == 0 else { throw Skin.ReadError.damaged }; return a..<b }
        covered = Double(Float(bitPattern: UInt32(whole(5 + k * 2)))); grain = Double(Float(bitPattern: UInt32(whole(6 + k * 2))))
        d.withUnsafeBytes { r in
            func f(_ o: Int) -> Float { r.loadUnaligned(fromByteOffset: o, as: Float.self) }
            positions = (0..<n).map { let o = head + $0 * 12; return F3(f(o), f(o + 4), f(o + 8)) }
            normals = (0..<n).map { let o = head + n * 12 + $0 * 12; return F3(f(o), f(o + 4), f(o + 8)) }
            spots = (0..<n).map { let o = head + n * 24 + $0 * 8; return SIMD2(f(o), f(o + 4)) }
            triangles = (0..<t).map { r.loadUnaligned(fromByteOffset: head + n * 32 + $0 * 4, as: UInt32.self) }
        }
        guard triangles.allSatisfy({ $0 < n }), positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { throw Skin.ReadError.damaged }
    }
    private func flat(_ v: [F3]) -> Data { v.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes { Data($0) } }

    // MARK: Exports

    /// glTF 2 binaire, une image par page. `images` : les pages, en JPEG.
    public func glb(_ images: [Data]) -> Data {
        func padded(_ d: Data, _ with: UInt8) -> Data { d + Data(repeating: with, count: (4 - d.count % 4) % 4) }
        var b = Data(), views: [String] = []
        func add(_ d: Data, _ target: Int?) { views.append("{\"buffer\":0,\"byteOffset\":\(b.count),\"byteLength\":\(d.count)\(target.map { ",\"target\":\($0)" } ?? "")}"); b.append(padded(d, 0)) }
        add(flat(positions), 34962); add(flat(normals), 34962); add(spots.withUnsafeBytes { Data($0) }, 34962); add(triangles.withUnsafeBytes { Data($0) }, 34963)
        for i in images { add(i, nil) }
        let low = positions.reduce(positions.first ?? .zero, pointwiseMin), high = positions.reduce(positions.first ?? .zero, pointwiseMax), n = positions.count
        func list(_ v: F3) -> String { "[\(v.x),\(v.y),\(v.z)]" }
        let used = pages.indices.filter { !pages[$0].isEmpty && $0 < images.count }
        let shapes = used.enumerated().map { k, p in "{\"attributes\":{\"POSITION\":0,\"NORMAL\":1,\"TEXCOORD_0\":2},\"indices\":\(3 + k),\"material\":\(p)}" }
        let runs = used.map { "{\"bufferView\":3,\"byteOffset\":\(pages[$0].lowerBound * 4),\"componentType\":5125,\"count\":\(pages[$0].count),\"type\":\"SCALAR\"}" }
        let json = """
        {"asset":{"version":"2.0","generator":"CYBER WATCH"},"extensionsUsed":["KHR_materials_unlit"],"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],\
        "meshes":[{"primitives":[\(shapes.joined(separator: ","))]}],\
        "materials":[\(images.indices.map { "{\"doubleSided\":true,\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":\($0)},\"metallicFactor\":0,\"roughnessFactor\":1},\"extensions\":{\"KHR_materials_unlit\":{}}}" }.joined(separator: ","))],\
        "textures":[\(images.indices.map { "{\"source\":\($0),\"sampler\":0}" }.joined(separator: ","))],"samplers":[{"magFilter":9729,"minFilter":9987,"wrapS":33071,"wrapT":33071}],\
        "images":[\(images.indices.map { "{\"bufferView\":\(4 + $0),\"mimeType\":\"image/jpeg\"}" }.joined(separator: ","))],\
        "buffers":[{"byteLength":\(b.count)}],"bufferViews":[\(views.joined(separator: ","))],\
        "accessors":[{"bufferView":0,"componentType":5126,"count":\(n),"type":"VEC3","min":\(list(low)),"max":\(list(high))},{"bufferView":1,"componentType":5126,"count":\(n),"type":"VEC3"},{"bufferView":2,"componentType":5126,"count":\(n),"type":"VEC2"},\(runs.joined(separator: ","))]}
        """
        let j = padded(Data(json.utf8), 32)
        var out = Data("glTF".utf8)
        for v in [2, UInt32(12 + 8 + j.count + 8 + b.count), UInt32(j.count), 0x4E4F_534A] { out.append(v) }
        out.append(j); out.append(UInt32(b.count)); out.append(0x004E_4942 as UInt32); out.append(b)
        return out
    }

    /// OBJ, sa fiche de matières et ses images : à réunir dans une archive.
    public func obj(_ images: [Data]) -> [(name: String, data: () throws -> Data)] {
        var t = TextBytes(capacity: positions.count * 80 + triangles.count * 20)
        t.add("# CYBER WATCH, metres, y vers le haut\nmtllib scan.mtl\no scan\n")
        for p in positions { t.add("v "); t.add(p, 4); t.line() }
        for s in spots { t.add("vt "); t.add(Double(s.x), 6); t.space(); t.add(1 - Double(s.y), 6); t.line() }
        for v in normals { t.add("vn "); t.add(v, 3); t.line() }
        for (k, p) in pages.enumerated() where !p.isEmpty {
            t.add("usemtl page"); t.add(k); t.line()
            for i in stride(from: p.lowerBound, to: p.upperBound, by: 3) {
                t.add("f")
                for c in 0..<3 { let v = Int(triangles[i + c]) + 1; t.space(); t.add(v); t.add("/"); t.add(v); t.add("/"); t.add(v) }
                t.line()
            }
        }
        let text = t.data, notes = images.indices.map { "newmtl page\($0)\nKa 1 1 1\nKd 1 1 1\nillum 0\nmap_Kd page-\($0).jpg\n" }.joined()
        return [("scan.obj", { text }), ("scan.mtl", { Data(notes.utf8) })] + images.enumerated().map { i, d in ("page-\(i).jpg", { d }) }
    }

    /// Contenu d'un fichier USDZ, le format de réalité augmentée d'Apple : la scène, puis les images. À écrire calé sur 64 octets.
    public func usdz(_ images: [Data]) -> [(name: String, data: () throws -> Data)] {
        var t = TextBytes(capacity: positions.count * 90 + triangles.count * 9)
        t.add("#usda 1.0\n(\n    defaultPrim = \"Scan\"\n    metersPerUnit = 1\n    upAxis = \"Y\"\n)\n\ndef Xform \"Scan\" (\n    kind = \"component\"\n)\n{\n")
        for (k, p) in pages.enumerated() where !p.isEmpty {
            // Chaque page a ses propres sommets : un objet par image.
            var place = [Int32](repeating: -1, count: positions.count), order: [Int] = []
            var corners: [Int] = []
            corners.reserveCapacity(p.count)
            for i in p { let v = Int(triangles[i]); if place[v] < 0 { place[v] = Int32(order.count); order.append(v) }; corners.append(Int(place[v])) }
            func list(_ n: Int, _ body: (inout TextBytes, Int) -> Void) { for i in 0..<n { if i > 0 { t.add(",") }; body(&t, i) }; t.add("]") }
            func triple(_ t: inout TextBytes, _ v: F3, _ digits: Int) { t.add("("); t.add(Double(v.x), digits); t.add(","); t.add(Double(v.y), digits); t.add(","); t.add(Double(v.z), digits); t.add(")") }
            let low = order.reduce(positions[order[0]]) { pointwiseMin($0, positions[$1]) }, high = order.reduce(positions[order[0]]) { pointwiseMax($0, positions[$1]) }
            t.add("    def Mesh \"Page"); t.add(k); t.add("\" (\n        prepend apiSchemas = [\"MaterialBindingAPI\"]\n    )\n    {\n        uniform bool doubleSided = 1\n        uniform token subdivisionScheme = \"none\"\n        float3[] extent = [")
            triple(&t, low, 4); t.add(","); triple(&t, high, 4)
            t.add("]\n        rel material:binding = </Scan/Matiere"); t.add(k); t.add(">\n        int[] faceVertexCounts = [")
            list(corners.count / 3) { t, _ in t.add(3) }
            t.add("\n        int[] faceVertexIndices = [")
            list(corners.count) { t, i in t.add(corners[i]) }
            t.add("\n        point3f[] points = [")
            list(order.count) { t, i in triple(&t, positions[order[i]], 4) }
            t.add("\n        normal3f[] normals = [")
            list(order.count) { t, i in triple(&t, normals[order[i]], 3) }
            t.add(" (\n            interpolation = \"vertex\"\n        )\n        texCoord2f[] primvars:st = [")
            list(order.count) { t, i in let s = spots[order[i]]; t.add("("); t.add(Double(s.x), 6); t.add(","); t.add(1 - Double(s.y), 6); t.add(")") }
            t.add(" (\n            interpolation = \"vertex\"\n        )\n    }\n")
            t.add("    def Material \"Matiere"); t.add(k); t.add("\"\n    {\n        token outputs:surface.connect = </Scan/Matiere"); t.add(k)
            // La photo contient déjà sa lumière : elle est montrée telle quelle.
            t.add("/Surface.outputs:surface>\n        def Shader \"Surface\"\n        {\n            uniform token info:id = \"UsdPreviewSurface\"\n            color3f inputs:diffuseColor = (0, 0, 0)\n            color3f inputs:emissiveColor.connect = </Scan/Matiere"); t.add(k)
            t.add("/Image.outputs:rgb>\n            float inputs:roughness = 1\n            float inputs:metallic = 0\n            token outputs:surface\n        }\n        def Shader \"Image\"\n        {\n            uniform token info:id = \"UsdUVTexture\"\n            asset inputs:file = @page-"); t.add(k)
            t.add(".jpg@\n            float2 inputs:st.connect = </Scan/Matiere"); t.add(k)
            t.add("/Place.outputs:result>\n            token inputs:sourceColorSpace = \"sRGB\"\n            token inputs:wrapS = \"clamp\"\n            token inputs:wrapT = \"clamp\"\n            float3 outputs:rgb\n        }\n        def Shader \"Place\"\n        {\n            uniform token info:id = \"UsdPrimvarReader_float2\"\n            string inputs:varname = \"st\"\n            float2 outputs:result\n        }\n    }\n")
        }
        t.add("}\n")
        let text = t.data
        return [("scan.usda", { text })] + images.enumerated().map { i, d in ("page-\(i).jpg", { d }) }
    }
}

// MARK: Photos et positions

extension Viewpoint {
    /// Dossier lu par COLMAP, Nerfstudio et la plupart des logiciels de photogrammétrie et de rendu réaliste sur ordinateur.
    public static func bundle(_ views: [Viewpoint], cloud: Skin, picture: @escaping (Int) throws -> Data) -> [(name: String, data: () throws -> Data)] {
        func name(_ i: Int) -> String { let s = String(i); return String(repeating: "0", count: max(0, 4 - s.count)) + s + ".jpg" }
        // COLMAP regarde vers +z, avec y vers le bas.
        var cameras = "# id, modele, largeur, hauteur, fx, fy, cx, cy\n", images = "# id, qw qx qy qz, tx ty tz, camera, nom\n", frames: [String] = []
        for (i, v) in views.enumerated() {
            let c = v.camera, p = c.pose, rows = [p.x, -p.y, -p.z], q = quaternion(rows), t = rows.map { -dot($0, p.center) }
            cameras += "\(i + 1) PINHOLE \(v.width) \(v.height) \(c.fx) \(c.fy) \(c.cx + 0.5) \(c.cy + 0.5)\n"
            images += "\(i + 1) \(q.0) \(q.1) \(q.2) \(q.3) \(t[0]) \(t[1]) \(t[2]) \(i + 1) \(name(i))\n\n"
            func row(_ k: Int) -> String { "[\(p.x[k]),\(p.y[k]),\(p.z[k]),\(p.center[k])]" }
            frames.append("{\"file_path\":\"images/\(name(i))\",\"w\":\(v.width),\"h\":\(v.height),\"fl_x\":\(c.fx),\"fl_y\":\(c.fy),\"cx\":\(c.cx + 0.5),\"cy\":\(c.cy + 0.5),\"transform_matrix\":[\(row(0)),\(row(1)),\(row(2)),[0,0,0,1]]}")
        }
        var points = TextBytes(capacity: 6_000_000)
        points.add("# id, x y z, rouge vert bleu, erreur\n")
        for (k, i) in stride(from: 0, to: cloud.positions.count, by: max(1, cloud.positions.count / 100_000)).enumerated() {
            points.add(k + 1); points.space(); points.add(cloud.positions[i], 4)
            for c in 0..<3 { points.space(); points.add(Int(cloud.colours[i][c])) }
            points.add(" 0\n")
        }
        let dots = points.data, cams = cameras, list = images, json = "{\"camera_model\":\"PINHOLE\",\"frames\":[\(frames.joined(separator: ",\n"))]}\n"
        return [("sparse/0/cameras.txt", { Data(cams.utf8) }), ("sparse/0/images.txt", { Data(list.utf8) }), ("sparse/0/points3D.txt", { dots }), ("transforms.json", { Data(json.utf8) })]
            + views.indices.map { i in ("images/\(name(i))", { try picture(i) }) }
    }
    /// Rotation dont les lignes sont données, en quaternion : w, x, y, z.
    static func quaternion(_ r: [V3]) -> (Double, Double, Double, Double) {
        let t = r[0].x + r[1].y + r[2].z
        if t > 0 { let s = (t + 1).squareRoot() * 2; return (s / 4, (r[2].y - r[1].z) / s, (r[0].z - r[2].x) / s, (r[1].x - r[0].y) / s) }
        if r[0].x > r[1].y, r[0].x > r[2].z { let s = (1 + r[0].x - r[1].y - r[2].z).squareRoot() * 2; return ((r[2].y - r[1].z) / s, s / 4, (r[0].y + r[1].x) / s, (r[0].z + r[2].x) / s) }
        if r[1].y > r[2].z { let s = (1 + r[1].y - r[0].x - r[2].z).squareRoot() * 2; return ((r[0].z - r[2].x) / s, (r[0].y + r[1].x) / s, s / 4, (r[1].z + r[2].y) / s) }
        let s = (1 + r[2].z - r[0].x - r[1].y).squareRoot() * 2
        return ((r[1].x - r[0].y) / s, (r[0].z + r[2].x) / s, (r[1].z + r[2].y) / s, s / 4)
    }
}
