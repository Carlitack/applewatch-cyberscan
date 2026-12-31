import Foundation

/// Fichiers d'un scan 3D. Longueurs en mètres, sauf STL.
extension Skin {
    public enum Format: String, CaseIterable, Sendable, Identifiable {
        case ply, glb, obj, dae, stl, xyz, pts, las, laz, e57
        public var id: String { rawValue }
        /// Une surface s'allège ; un nuage garde tous ses points.
        public var isMesh: Bool { switch self { case .ply, .glb, .obj, .dae, .stl: true; default: false } }
        public var title: String {
            switch self {
            case .ply: "Surface en couleurs (PLY)"
            case .glb: "Modèle 3D (GLB)"
            case .obj: "Modèle 3D (OBJ)"
            case .dae: "Modèle 3D (DAE)"
            case .stl: "Impression 3D (STL)"
            case .xyz: "Nuage de points (XYZ)"
            case .pts: "Nuage de points (PTS)"
            case .las: "Nuage de points (LAS)"
            case .laz: "Nuage de points compressé (LAZ)"
            case .e57: "Nuage de points (E57)"
            }
        }
        public var detail: String {
            switch self {
            case .ply: "MeshLab, CloudCompare, Blender"
            case .glb: "Blender, Windows, sites web"
            case .obj: "La plupart des logiciels 3D"
            case .dae: "SketchUp, Cinema 4D, Unity"
            case .stl: "En millimètres, sans couleur"
            case .xyz: "Texte simple, une ligne par point"
            case .pts: "ReCap, Cyclone, CloudCompare"
            case .las: "Géomètres : AutoCAD, QGIS, CloudCompare"
            case .laz: "Comme LAS, en bien plus léger"
            case .e57: "Scanners laser : ReCap, Faro, Leica"
            }
        }
    }
    /// `place` : endroit de la Terre, que seuls les nuages de points LAS et LAZ savent porter.
    public func data(_ f: Format, at place: Georeference? = nil) -> Data {
        switch f { case .ply: ply; case .glb: glb; case .obj: obj; case .dae: dae; case .stl: stl; case .xyz: xyz; case .pts: pts; case .las: las(packed: false, place); case .laz: las(packed: true, place); case .e57: E57.data(positions.map(Self.upright), colours) }
    }

    // MARK: PLY, aussi le format gardé par l'app

    private static let vertexSize = 28, faceSize = 13
    private static let plyFields = ["float x", "float y", "float z", "float nx", "float ny", "float nz", "uchar red", "uchar green", "uchar blue", "uchar quality"]
    var ply: Data {
        var d = Data("ply\nformat binary_little_endian 1.0\ncomment CYBER WATCH, metres, y vers le haut\nelement vertex \(positions.count)\n\(Self.plyFields.map { "property \($0)\n" }.joined())element face \(triangles.count / 3)\nproperty list uchar int vertex_indices\nend_header\n".utf8)
        let start = d.count, n = positions.count, t = triangles.count / 3
        d.count += n * Self.vertexSize + t * Self.faceSize
        d.withUnsafeMutableBytes { r in
            for i in 0..<n {
                let o = start + i * Self.vertexSize
                for k in 0..<3 { r.storeBytes(of: positions[i][k].bitPattern.littleEndian, toByteOffset: o + k * 4, as: UInt32.self); r.storeBytes(of: normals[i][k].bitPattern.littleEndian, toByteOffset: o + 12 + k * 4, as: UInt32.self) }
                for k in 0..<4 { r[o + 24 + k] = colours[i][k] }
            }
            for i in 0..<t {
                let o = start + n * Self.vertexSize + i * Self.faceSize
                r[o] = 3
                for k in 0..<3 { r.storeBytes(of: triangles[i * 3 + k].littleEndian, toByteOffset: o + 1 + k * 4, as: UInt32.self) }
            }
        }
        return d
    }
    public enum ReadError: LocalizedError { case damaged; public var errorDescription: String? { "Ce scan 3D est abîmé ou incomplet." } }
    /// Relit un fichier écrit par `ply`. Tout écart de taille ou d'indice est refusé.
    public init(ply d: Data) throws {
        guard let end = d.range(of: Data("end_header\n".utf8)), end.lowerBound < d.startIndex + 2000, let head = String(data: d[d.startIndex..<end.lowerBound], encoding: .utf8) else { throw ReadError.damaged }
        let lines = head.split(separator: "\n").map(String.init)
        func count(_ what: String) -> Int? { lines.first { $0.hasPrefix("element \(what) ") }.flatMap { Int($0.split(separator: " ")[2]) } }
        guard lines.first == "ply", let n = count("vertex"), let t = count("face"), n >= 0, t >= 0, n < 100_000_000, t < 200_000_000, lines.filter({ $0.hasPrefix("property") && !$0.contains("list") }) == Self.plyFields.map({ "property \($0)" }),
              d.endIndex - end.upperBound == n * Self.vertexSize + t * Self.faceSize else { throw ReadError.damaged }
        positions = [F3](repeating: .zero, count: n); normals = positions; colours = [SIMD4<UInt8>](repeating: .zero, count: n); triangles = [UInt32](repeating: 0, count: t * 3)
        try d[end.upperBound...].withUnsafeBytes { r in
            func float(_ o: Int) -> Float { Float(bitPattern: UInt32(littleEndian: r.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            for i in 0..<n {
                let o = i * Self.vertexSize, p = F3(float(o), float(o + 4), float(o + 8))
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { throw ReadError.damaged }
                positions[i] = p; normals[i] = F3(float(o + 12), float(o + 16), float(o + 20)); colours[i] = SIMD4(r[o + 24], r[o + 25], r[o + 26], r[o + 27])
            }
            for i in 0..<t {
                let o = n * Self.vertexSize + i * Self.faceSize
                for k in 0..<3 {
                    let v = UInt32(littleEndian: r.loadUnaligned(fromByteOffset: o + 1 + k * 4, as: UInt32.self))
                    guard r[o] == 3, v < n else { throw ReadError.damaged }
                    triangles[i * 3 + k] = v
                }
            }
        }
    }

    // MARK: Autres formats

    /// glTF 2 binaire. Les couleurs y sont linéaires, et montrées telles quelles, sans éclairage.
    private var glb: Data {
        func padded(_ d: Data, _ with: UInt8) -> Data { d + Data(repeating: with, count: (4 - d.count % 4) % 4) }
        let n = positions.count, linear = (0..<256).map { i -> UInt16 in let v = Double(i) / 255; return UInt16((v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)) * 65_535) }
        var b = Data(capacity: n * 32 + triangles.count * 4)
        b.append(positions.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes { Data($0) })
        b.append(normals.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes { Data($0) })
        b.append(colours.compactMap { [linear[Int($0.x)], linear[Int($0.y)], linear[Int($0.z)], 65_535] }.withUnsafeBytes { Data($0) })
        b.append(triangles.withUnsafeBytes { Data($0) })
        let box = bounds
        func list(_ v: F3) -> String { "[\(v.x),\(v.y),\(v.z)]" }
        let json = """
        {"asset":{"version":"2.0","generator":"CYBER WATCH"},"extensionsUsed":["KHR_materials_unlit"],"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],\
        "meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"COLOR_0":2},"indices":3,"material":0}]}],\
        "materials":[{"doubleSided":true,"pbrMetallicRoughness":{"metallicFactor":0,"roughnessFactor":1},"extensions":{"KHR_materials_unlit":{}}}],\
        "buffers":[{"byteLength":\(b.count)}],\
        "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":\(n * 12),"target":34962},{"buffer":0,"byteOffset":\(n * 12),"byteLength":\(n * 12),"target":34962},{"buffer":0,"byteOffset":\(n * 24),"byteLength":\(n * 8),"target":34962},{"buffer":0,"byteOffset":\(n * 32),"byteLength":\(triangles.count * 4),"target":34963}],\
        "accessors":[{"bufferView":0,"componentType":5126,"count":\(n),"type":"VEC3","min":\(list(box.min)),"max":\(list(box.max))},{"bufferView":1,"componentType":5126,"count":\(n),"type":"VEC3"},{"bufferView":2,"componentType":5123,"normalized":true,"count":\(n),"type":"VEC4"},{"bufferView":3,"componentType":5125,"count":\(triangles.count),"type":"SCALAR"}]}
        """
        let j = padded(Data(json.utf8), 32), bin = padded(b, 0)
        var out = Data("glTF".utf8)
        for v in [2, UInt32(12 + 8 + j.count + 8 + bin.count), UInt32(j.count), 0x4E4F_534A] { out.append(v) }
        out.append(j); out.append(UInt32(bin.count)); out.append(0x004E_4942 as UInt32); out.append(bin)
        return out
    }

    /// Couleurs après la position de chaque sommet, comme le lisent MeshLab et Blender.
    private var obj: Data {
        var t = TextBytes(capacity: positions.count * 90 + triangles.count * 12)
        t.add("# CYBER WATCH, metres, y vers le haut\no scan\n")
        for i in positions.indices {
            t.add("v "); t.add(positions[i], 4)
            for k in 0..<3 { t.space(); t.add(Double(colours[i][k]) / 255, 3) }
            t.line()
        }
        for v in normals { t.add("vn "); t.add(v, 3); t.line() }
        for i in stride(from: 0, to: triangles.count, by: 3) {
            t.add("f")
            for k in 0..<3 { let v = Int(triangles[i + k]) + 1; t.space(); t.add(v); t.add("//"); t.add(v) }
            t.line()
        }
        return t.data
    }

    /// Millimètres et z vers le haut, comme l'attendent les logiciels d'impression 3D.
    private var stl: Data {
        let n = triangles.count / 3
        var d = Data("CYBER WATCH, millimetres".utf8)
        d.append(Data(repeating: 32, count: 80 - d.count)); d.append(UInt32(n))
        let start = d.count
        d.count += n * 50
        d.withUnsafeMutableBytes { r in
            for i in 0..<n {
                let p = (0..<3).map { Self.upright(positions[Int(triangles[i * 3 + $0])]) * 1000 }, c = crossed(p[1] - p[0], p[2] - p[0]), l = length(c)
                for (j, v) in ([l > 0 ? c / l : .zero] + p).enumerated() { for k in 0..<3 { r.storeBytes(of: v[k].bitPattern.littleEndian, toByteOffset: start + i * 50 + j * 12 + k * 4, as: UInt32.self) } }
            }
        }
        return d
    }

    /// z vers le haut, comme en topographie.
    private static func upright(_ p: F3) -> F3 { F3(p.x, -p.z, p.y) }

    private var xyz: Data {
        var t = TextBytes(capacity: positions.count * 40)
        for i in positions.indices { t.add(Self.upright(positions[i]), 4); for k in 0..<3 { t.space(); t.add(Int(colours[i][k])) }; t.line() }
        return t.data
    }

    /// Comme XYZ, avec le nombre de points en tête et une intensité, ici la clarté.
    private var pts: Data {
        var t = TextBytes(capacity: positions.count * 46)
        t.add(positions.count); t.line()
        for i in positions.indices {
            let c = colours[i], grey = (2126 * Int(c.x) + 7152 * Int(c.y) + 722 * Int(c.z)) / 10_000
            t.add(Self.upright(positions[i]), 4); t.space(); t.add(grey * 16 - 2048)
            for k in 0..<3 { t.space(); t.add(Int(c[k])) }
            t.line()
        }
        return t.data
    }

    /// Collada 1.4, couleurs par sommet.
    private var dae: Data {
        let n = positions.count, t3 = triangles.count / 3
        var t = TextBytes(capacity: n * 80 + triangles.count * 8 + 2000)
        t.add("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<COLLADA xmlns=\"http://www.collada.org/2005/11/COLLADASchema\" version=\"1.4.1\">\n<asset><contributor><authoring_tool>CYBER WATCH</authoring_tool></contributor><created>2026-01-01T00:00:00Z</created><modified>2026-01-01T00:00:00Z</modified><unit name=\"meter\" meter=\"1\"/><up_axis>Y_UP</up_axis></asset>\n")
        t.add("<library_effects><effect id=\"mat-effet\"><profile_COMMON><technique sid=\"commun\"><lambert><diffuse><color>1 1 1 1</color></diffuse></lambert></technique></profile_COMMON></effect></library_effects>\n<library_materials><material id=\"mat\" name=\"scan\"><instance_effect url=\"#mat-effet\"/></material></library_materials>\n<library_geometries><geometry id=\"scan\" name=\"scan\"><mesh>\n")
        func source(_ id: StaticString, _ names: StaticString, _ value: (inout TextBytes, Int) -> Void) {
            t.add("<source id=\""); t.add(id); t.add("\"><float_array id=\""); t.add(id); t.add("-v\" count=\""); t.add(n * 3); t.add("\">")
            for i in 0..<n { if i > 0 { t.space() }; value(&t, i) }
            t.add("</float_array><technique_common><accessor source=\"#"); t.add(id); t.add("-v\" count=\""); t.add(n); t.add("\" stride=\"3\">"); t.add(names); t.add("</accessor></technique_common></source>\n")
        }
        let axes: StaticString = "<param name=\"X\" type=\"float\"/><param name=\"Y\" type=\"float\"/><param name=\"Z\" type=\"float\"/>"
        source("points", axes) { t, i in t.add(positions[i], 4) }
        source("normales", axes) { t, i in t.add(normals[i], 3) }
        source("couleurs", "<param name=\"R\" type=\"float\"/><param name=\"G\" type=\"float\"/><param name=\"B\" type=\"float\"/>") { t, i in
            for k in 0..<3 { if k > 0 { t.space() }; t.add(Double(colours[i][k]) / 255, 3) }
        }
        t.add("<vertices id=\"sommets\"><input semantic=\"POSITION\" source=\"#points\"/></vertices>\n<triangles material=\"mat\" count=\""); t.add(t3)
        t.add("\"><input semantic=\"VERTEX\" source=\"#sommets\" offset=\"0\"/><input semantic=\"NORMAL\" source=\"#normales\" offset=\"0\"/><input semantic=\"COLOR\" source=\"#couleurs\" offset=\"0\"/><p>")
        for (i, v) in triangles.enumerated() { if i > 0 { t.space() }; t.add(Int(v)) }
        t.add("</p></triangles>\n</mesh></geometry></library_geometries>\n<library_visual_scenes><visual_scene id=\"scene\"><node id=\"objet\" name=\"scan\"><instance_geometry url=\"#scan\"><bind_material><technique_common><instance_material symbol=\"mat\" target=\"#mat\"/></technique_common></bind_material></instance_geometry></node></visual_scene></library_visual_scenes>\n<scene><instance_visual_scene url=\"#scene\"/></scene>\n</COLLADA>\n")
        return t.data
    }

    /// LAS 1.2, points avec couleur, au millimètre.
    private func las(packed: Bool, _ place: Georeference?) -> Data {
        // Sur la Terre, les coordonnées se comptent en centaines de kilomètres : l'origine est écrite à part, et les points restent petits.
        let grid = place.flatMap { GridPoint(latitude: $0.latitude, longitude: $0.longitude) }
        let origin = grid.map { V3($0.east.rounded(), $0.north.rounded(), (place?.altitude ?? 0).rounded()) } ?? .zero
        let p: [F3] = if let place, let grid { positions.map { let g = grid.local(place.offset(of: V3(Double($0.x), Double($0.y), Double($0.z)))); return F3(Float(g.east + grid.east - origin.x), Float(g.north + grid.north - origin.y), Float(g.up + (place.altitude ?? 0) - origin.z)) } }
            else { positions.map(Self.upright) }
        let low = p.reduce(p.first ?? .zero, pointwiseMin), high = p.reduce(p.first ?? .zero, pointwiseMax), extra = grid == nil ? 0 : 54 + 40
        var d = Data("LASF".utf8)
        func text(_ s: String) { d.append(Data(s.utf8)); d.append(Data(repeating: 0, count: 32 - s.utf8.count)) }
        d.append(Data(repeating: 0, count: 20)); d.append(contentsOf: [1, 2])
        text("CYBER WATCH"); text("CYBER WATCH")
        d.append(UInt16(1)); d.append(UInt16(2026)); d.append(UInt16(227)); d.append(UInt32(227 + extra)); d.append(UInt32(grid == nil ? 0 : 1)); d.append(contentsOf: [2]); d.append(UInt16(26)); d.append(UInt32(p.count))
        for k in 0..<5 { d.append(UInt32(k == 0 ? p.count : 0)) }
        for v in [0.001, 0.001, 0.001, origin.x, origin.y, origin.z] { d.append(v.bitPattern) }
        for k in 0..<3 { d.append((Double(high[k]) + origin[k]).bitPattern); d.append((Double(low[k]) + origin[k]).bitPattern) }
        if let grid {
            // Le bloc que lisent les logiciels de topographie : coordonnées projetées, système EPSG, mètres.
            d.append(UInt16(0)); d.append(Data("LASF_Projection".utf8)); d.append(UInt8(0)); d.append(UInt16(34735)); d.append(UInt16(40)); d.append(Data(repeating: 0, count: 32))
            for v in [1, 1, 0, 4, 1024, 0, 1, 1, 3072, 0, 1, grid.code, 3076, 0, 1, 9001, 4099, 0, 1, 9001] { d.append(UInt16(v)) }
        }
        let whole = p.map { SIMD3<Int32>(($0 * 1000).rounded(.toNearestOrAwayFromZero)) }
        if packed { return Laz.data(whole, colours, head: d) }
        d.reserveCapacity(d.count + p.count * 26)
        for i in whole.indices { Laz.plain(whole[i], colours[i], into: &d) }
        return d
    }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}

/// Nombres écrits à la main : `String(format:)` prendrait une minute pour un million de points.
struct TextBytes {
    private var bytes: [UInt8] = []
    init(capacity: Int) { bytes.reserveCapacity(capacity) }
    var data: Data { Data(bytes) }
    mutating func space() { bytes.append(32) }
    mutating func line() { bytes.append(10) }
    mutating func add(_ s: StaticString) { bytes.append(contentsOf: UnsafeBufferPointer(start: s.utf8Start, count: s.utf8CodeUnitCount)) }
    mutating func add(text s: String) { bytes += s.utf8 }
    mutating func add(_ v: Int) {
        var v = v, digits: [UInt8] = []
        if v < 0 { bytes.append(45); v = -v }
        repeat { digits.append(UInt8(48 + v % 10)); v /= 10 } while v > 0
        bytes.append(contentsOf: digits.reversed())
    }
    mutating func add(_ v: Double, _ digits: Int) {
        let unit = [1, 10, 100, 1000, 10_000, 100_000, 1_000_000][digits], n = Int((abs(v) * Double(unit)).rounded())
        if v < 0, n > 0 { bytes.append(45) }
        add(n / unit); bytes.append(46)
        var rest = n % unit, k = unit / 10
        while k > 0 { bytes.append(UInt8(48 + rest / k)); rest %= k; k /= 10 }
    }
    mutating func add(_ p: F3, _ digits: Int) { add(Double(p.x), digits); space(); add(Double(p.y), digits); space(); add(Double(p.z), digits) }
}
