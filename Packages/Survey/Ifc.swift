import Foundation

/// Maquette numérique au format IFC 4 (ISO 16739), lue par Revit, ArchiCAD, Allplan ou FreeCAD. Mètres, z vers le haut.
///
/// Chaque face de mur devient un mur : entre deux pièces mesurées, les deux faces se partagent l'épaisseur. Une épaisseur inconnue est supposée, et le dit.
struct Ifc {
    /// Mur dont on ne connaît qu'une face.
    static let assumed = 0.10
    private var lines: [String] = [], owner = "$"

    /// Identifiant de 22 signes, dans l'alphabet propre à l'IFC.
    static func guid(_ u: UUID) -> String {
        let a = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$"), t = u.uuid
        let b = [t.0, t.1, t.2, t.3, t.4, t.5, t.6, t.7, t.8, t.9, t.10, t.11, t.12, t.13, t.14, t.15].map(UInt32.init)
        // Un octet seul donne 2 signes, puis chaque groupe de 3 octets en donne 4.
        var out = [a[Int(b[0] >> 6)], a[Int(b[0] & 63)]]
        for i in stride(from: 1, to: 16, by: 3) { let v = b[i] << 16 | b[i + 1] << 8 | b[i + 2]; for s in [18, 12, 6, 0] { out.append(a[Int(v >> UInt32(s) & 63)]) } }
        return String(out)
    }
    /// Le fichier est en ASCII : les accents s'écrivent en hexadécimal.
    static func text(_ s: String) -> String {
        "'" + s.unicodeScalars.map { u in
            switch u {
            case "'": "''"
            case "\\": "\\\\"
            case " "..."~": String(u)
            default: u.value > 0xFFFF ? "\\X4\\" + String(format: "%08X", u.value) + "\\X0\\" : u.value < 32 ? " " : "\\X2\\" + String(format: "%04X", u.value) + "\\X0\\"
            }
        }.joined() + "'"
    }
    /// Un nombre réel porte toujours un point.
    private static func n(_ v: Double) -> String { let s = String(format: "%.5f", v); return s == "-0.00000" ? "0.00000" : s }
    /// Degrés, minutes, secondes et millionièmes de seconde, tous du même signe.
    private static func degrees(_ v: Double?) -> String {
        guard let v else { return "$" }
        let t = Int((abs(v) * 3_600_000_000).rounded()), s = v < 0 ? -1 : 1
        return "(\(s * (t / 3_600_000_000)),\(s * (t / 60_000_000 % 60)),\(s * (t / 1_000_000 % 60)),\(s * (t % 1_000_000)))"
    }
    private static func list(_ s: [String]) -> String { "(" + s.joined(separator: ",") + ")" }

    @discardableResult private mutating func add(_ s: String) -> String { lines.append(s); return "#\(lines.count)" }
    /// L'IFC compte y vers le haut de la feuille, le plan vers le bas.
    private mutating func point(_ p: V2, _ z: Double? = nil) -> String { add("IFCCARTESIANPOINT((\(Self.n(p.x)),\(Self.n(-p.y))\(z.map { "," + Self.n($0) } ?? "")))") }
    private mutating func root(_ type: String, _ id: UUID, _ name: String, _ rest: String) -> String { add("\(type)('\(Self.guid(id))',\(owner),\(Self.text(name)),\(rest))") }
    /// Lien entre objets : il lui faut un identifiant, tiré de ceux qu'il relie.
    private static func link(_ a: UUID, _ salt: UInt8) -> UUID { var t = a.uuid; t.15 ^= salt; t.6 ^= 0xA5; return UUID(uuid: t) }

    static func data(_ plan: FloorPlan, name: String, id: UUID, date: Date) -> Data {
        var f = Ifc()
        let context = f.start(date, heading: plan.place?.heading)
        f.write(plan, name, id, context)
        let stamp = ISO8601DateFormatter().string(from: date)
        let head = "ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION(('ViewDefinition [ReferenceView_V1.2]'),'2;1');\nFILE_NAME(\(text(name + ".ifc")),'\(stamp.dropLast())',(''),(''),'CYBER WATCH','CYBER WATCH','');\nFILE_SCHEMA(('IFC4'));\nENDSEC;\nDATA;\n"
        return Data((head + f.lines.enumerated().map { "#\($0 + 1)=\($1);\n" }.joined() + "ENDSEC;\nEND-ISO-10303-21;\n").utf8)
    }

    private var units = "", axes = "", up = "", flat = ""
    private mutating func start(_ date: Date, heading: Double?) -> (model: String, body: String) {
        let person = add("IFCPERSON($,'',$,$,$,$,$,$)"), firm = add("IFCORGANIZATION($,'CYBER WATCH',$,$,$)"), both = add("IFCPERSONANDORGANIZATION(\(person),\(firm),$)"), app = add("IFCAPPLICATION(\(firm),'1','CYBER WATCH','CYBERWATCH')")
        owner = add("IFCOWNERHISTORY(\(both),\(app),$,.NOCHANGE.,$,$,$,\(Int(date.timeIntervalSince1970)))")
        let u = ["(*,.LENGTHUNIT.,$,.METRE.)", "(*,.AREAUNIT.,$,.SQUARE_METRE.)", "(*,.VOLUMEUNIT.,$,.CUBIC_METRE.)", "(*,.PLANEANGLEUNIT.,$,.RADIAN.)"].map { add("IFCSIUNIT\($0)") }
        units = add("IFCUNITASSIGNMENT(\(Self.list(u)))")
        let origin = add("IFCCARTESIANPOINT((0.,0.,0.))")
        up = add("IFCDIRECTION((0.,0.,1.))")
        axes = add("IFCAXIS2PLACEMENT3D(\(origin),$,$)")
        flat = add("IFCAXIS2PLACEMENT2D(\(add("IFCCARTESIANPOINT((0.,0.))")),$)")
        // Direction du nord vrai, vue dans les axes du plan.
        let north = heading.map { h in add("IFCDIRECTION((\(Self.n(-sin(h * .pi / 180))),\(Self.n(cos(h * .pi / 180)))))") } ?? "$"
        let model = add("IFCGEOMETRICREPRESENTATIONCONTEXT($,'Model',3,1.E-5,\(axes),\(north))"), body = add("IFCGEOMETRICREPRESENTATIONSUBCONTEXT('Body','Model',*,*,*,*,\(model),$,.MODEL_VIEW.,$)")
        return (model, body)
    }
    private mutating func place(_ z: Double, in parent: String?) -> String {
        let a = z == 0 ? axes : add("IFCAXIS2PLACEMENT3D(\(add("IFCCARTESIANPOINT((0.,0.,\(Self.n(z))))")),$,$)")
        return add("IFCLOCALPLACEMENT(\(parent ?? "$"),\(a))")
    }
    /// Volume droit : un contour levé de `base` à `base + height`.
    private mutating func solid(_ outline: [V2], _ base: Double, _ height: Double, _ context: String) -> String {
        // Dans le sens direct une fois y retourné.
        let p = Polygon.signedArea(outline) > 0 ? outline.reversed() : outline, ring = p.map { point($0) }
        let line = add("IFCPOLYLINE(\(Self.list(ring + [ring[0]])))"), profile = add("IFCARBITRARYCLOSEDPROFILEDEF(.AREA.,$,\(line))"), at = add("IFCAXIS2PLACEMENT3D(\(point(.zero, base)),$,$)")
        let body = add("IFCEXTRUDEDAREASOLID(\(profile),\(at),\(up),\(Self.n(height)))"), shape = add("IFCSHAPEREPRESENTATION(\(context),'Body','SweptSolid',(\(body)))")
        return add("IFCPRODUCTDEFINITIONSHAPE($,$,(\(shape)))")
    }

    private mutating func write(_ plan: FloorPlan, _ name: String, _ id: UUID, _ c: (model: String, body: String)) {
        let n = Self.n, project = root("IFCPROJECT", id, name, "$,$,$,$,(\(c.model)),\(units)")
        let spot = plan.place?.position(of: .zero)
        let siteAt = place(0, in: nil), site = root("IFCSITE", Self.link(id, 1), "Terrain", "$,$,\(siteAt),$,$,.ELEMENT.,\(Self.degrees(spot?.latitude)),\(Self.degrees(spot?.longitude)),\(spot?.altitude.map { Self.n($0) } ?? "$"),$,$")
        let buildingAt = place(0, in: siteAt), building = root("IFCBUILDING", Self.link(id, 2), name, "$,$,\(buildingAt),$,$,.ELEMENT.,$,$,$")
        _ = root("IFCRELAGGREGATES", Self.link(id, 3), "", "$,\(project),(\(site))")
        _ = root("IFCRELAGGREGATES", Self.link(id, 4), "", "$,\(site),(\(building))")
        var levels: [String] = []
        // Une porte entre deux pièces perce les deux faces, mais n'existe qu'une fois.
        var filled: Set<UUID> = []
        for s in plan.storeys {
            let rooms = plan.rooms.filter { $0.storey == s }, base = rooms.map(\.base).min() ?? 0, at = place(base, in: buildingAt), key = Self.link(id, UInt8(truncatingIfNeeded: 16 + s))
            let level = root("IFCBUILDINGSTOREY", key, "Niveau \(s + 1)", "$,$,\(at),$,$,.ELEMENT.,\(n(base))")
            levels.append(level)
            var spaces: [String] = [], parts: [String] = []
            for r in rooms where r.outline.count > 2 && r.height > 0 {
                let own = place(0, in: at), shape = solid(r.outline, r.base - base, r.height, c.body), space = root("IFCSPACE", r.id, r.name, "$,$,\(own),\(shape),\(Self.text(r.name)),.ELEMENT.,.INTERNAL.,$")
                spaces.append(space)
                let q = [add("IFCQUANTITYAREA('NetFloorArea',$,$,\(n(r.area)),$)"), add("IFCQUANTITYLENGTH('Height',$,$,\(n(r.height)),$)"), add("IFCQUANTITYLENGTH('NetPerimeter',$,$,\(n(r.perimeter)),$)"), add("IFCQUANTITYVOLUME('NetVolume',$,$,\(n(plan.volume(of: r))),$)")]
                let set = root("IFCELEMENTQUANTITY", Self.link(r.id, 1), "Qto_SpaceBaseQuantities", "$,$,\(Self.list(q))")
                _ = root("IFCRELDEFINESBYPROPERTIES", Self.link(r.id, 2), "", "$,(\(space)),\(set)")
            }
            if !spaces.isEmpty { _ = root("IFCRELAGGREGATES", Self.link(key, 1), "", "$,\(level),\(Self.list(spaces))") }
            for w in plan.walls where w.storey == s && w.length > 0.01 && w.height > 0.01 {
                guard let out = plan.outward(w.id) else { continue }
                let known = plan.thickness(of: w.id), t = plan.faces(of: w.id).count > 1 || plan.work(of: w.id) != nil ? (known ?? 0.1) / 2 : known ?? Self.assumed
                let note = (known == nil ? "Épaisseur supposée. " : "") + (w.isSure ? "" : "Relevé incertain. ") + "Marge de longueur : \(Units.centimetres(plan.margin(wall: w.id)))"
                let own = place(0, in: at), shape = solid([w.start, w.end, w.end + out * t, w.start + out * t], w.base - base, w.height, c.body)
                let wall = root("IFCWALL", w.id, plan.title(of: w.id), "\(Self.text(note)),$,\(own),\(shape),$,$")
                parts.append(wall)
                for o in plan.openings where o.wall == w.id && o.width > 0.01 && o.height > 0.01 {
                    let a = o.start, b = o.end, z = o.base - base, cut = solid([a - out * 0.01, b - out * 0.01, b + out * (t + 0.01), a + out * (t + 0.01)], z, o.height, c.body)
                    let hole = root("IFCOPENINGELEMENT", Self.link(o.id, 1), o.kind.title, "$,$,\(place(0, in: own)),\(cut),$,.OPENING.")
                    _ = root("IFCRELVOIDSELEMENT", Self.link(o.id, 2), "", "$,\(wall),\(hole)")
                    guard o.kind != .opening, !filled.contains(o.id) else { continue }
                    filled.insert(o.id)
                    if let q = plan.counterpart(of: o.id) { filled.insert(q) }
                    let leaf = solid([a, b, b + out * min(t, 0.05), a + out * min(t, 0.05)], z, o.height, c.body), sizes = "\(n(o.height)),\(n(o.width))"
                    let part = o.kind == .door ? root("IFCDOOR", o.id, o.kind.title, "$,$,\(place(0, in: at)),\(leaf),$,\(sizes),.DOOR.,.NOTDEFINED.,$") : root("IFCWINDOW", o.id, o.kind.title, "$,$,\(place(0, in: at)),\(leaf),$,\(sizes),.WINDOW.,.NOTDEFINED.,$")
                    _ = root("IFCRELFILLSELEMENT", Self.link(o.id, 3), "", "$,\(hole),\(part)")
                    parts.append(part)
                }
            }
            for i in plan.items where i.storey == s && i.size.x > 0.01 && i.size.y > 0.01 && i.height > 0.01 {
                let own = place(0, in: at), shape = solid(i.corners, i.base - base, i.height, c.body), rest = "$,$,\(own),\(shape),$,"
                let (type, kind) = switch i.kind {
                case .toilet: ("IFCSANITARYTERMINAL", ".TOILETPAN.")
                case .bathtub: ("IFCSANITARYTERMINAL", ".BATH.")
                case .sink: ("IFCSANITARYTERMINAL", plan.isBasin(i) ? ".WASHHANDBASIN." : ".SINK.")
                case .stairs: ("IFCSTAIR", ".NOTDEFINED.")
                case .bed: ("IFCFURNITURE", ".BED.")
                case .table: ("IFCFURNITURE", ".TABLE.")
                case .chair: ("IFCFURNITURE", ".CHAIR.")
                case .sofa: ("IFCFURNITURE", ".SOFA.")
                default: ("IFCBUILDINGELEMENTPROXY", ".NOTDEFINED.")
                }
                parts.append(root(type, i.id, plan.title(of: i), rest + kind))
            }
            for x in plan.fixtures where x.storey == s {
                let floor = rooms.first { $0.id == x.room }?.base ?? base, d = 0.04, p = x.position, own = place(0, in: at)
                let shape = solid([p + V2(-d, -d), p + V2(d, -d), p + V2(d, d), p + V2(-d, d)], floor - base + max(0, x.height - d), 2 * d, c.body), rest = "\(x.note.isEmpty ? "$" : Self.text(x.note)),$,\(own),\(shape),$,"
                let (type, kind) = switch x.kind {
                case .socket: ("IFCOUTLET", ".POWEROUTLET.")
                case .data: ("IFCOUTLET", ".DATAOUTLET.")
                case .television: ("IFCOUTLET", ".AUDIOVISUALOUTLET.")
                case .light, .sconce: ("IFCLIGHTFIXTURE", ".NOTDEFINED.")
                case .lightSwitch: ("IFCSWITCHINGDEVICE", ".TOGGLESWITCH.")
                case .panel: ("IFCELECTRICDISTRIBUTIONBOARD", ".CONSUMERUNIT.")
                case .radiator: ("IFCSPACEHEATER", ".RADIATOR.")
                case .thermostat: ("IFCUNITARYCONTROLELEMENT", ".THERMOSTAT.")
                case .vent: ("IFCAIRTERMINAL", ".GRILLE.")
                case .smoke: ("IFCSENSOR", ".SMOKESENSOR.")
                case .water, .drain: ("IFCBUILDINGELEMENTPROXY", ".NOTDEFINED.")
                }
                parts.append(root(type, x.id, x.kind.title, rest + kind))
            }
            if !parts.isEmpty { _ = root("IFCRELCONTAINEDINSPATIALSTRUCTURE", Self.link(key, 2), "", "$,\(Self.list(parts)),\(level)") }
        }
        if !levels.isEmpty { _ = root("IFCRELAGGREGATES", Self.link(id, 5), "", "$,\(building),\(Self.list(levels))") }
    }
}

extension Building {
    /// Maquette numérique, pour un architecte.
    public var ifc: Data { Ifc.data(plan, name: name, id: id, date: createdAt) }
}
