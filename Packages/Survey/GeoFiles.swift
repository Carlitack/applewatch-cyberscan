import Foundation

/// Fichiers de carte d'un plan. Rien n'est écrit sans position GPS.
extension FloorPlan {
    /// Point du plan sur la Terre : longitude, latitude, et hauteur au-dessus du sol du premier niveau.
    private func spot(_ p: V2, _ height: Double, _ g: Georeference) -> (Double, Double, Double) { let q = g.position(of: V3(p.x, height, p.y)); return (q.longitude, q.latitude, height) }

    /// Contours des pièces, murs et ouvertures, pour QGIS et les cartes en ligne (RFC 7946).
    public func geojson(name: String) -> Data? {
        guard let g = place else { return nil }
        struct Shape: Encodable { var type: String, coordinates: Coordinates }
        enum Coordinates: Encodable {
            case line([[Double]]), polygon([[[Double]]])
            func encode(to e: any Encoder) throws { var c = e.singleValueContainer(); switch self { case .line(let v): try c.encode(v); case .polygon(let v): try c.encode(v) } }
        }
        struct Feature: Encodable { var type = "Feature", geometry: Shape, properties: Properties }
        struct Properties: Encodable { var kind: String, name: String? = nil, storey: Int, area: Double? = nil, length: Double? = nil, height: Double, margin: Double? }
        struct Collection: Encodable { var type = "FeatureCollection", name: String, accuracy: Double?, heading: Double?, headingAccuracy: Double?, features: [Feature] }
        func at(_ p: V2) -> [Double] { let q = spot(p, 0, g); return [(q.0 * 1e8).rounded() / 1e8, (q.1 * 1e8).rounded() / 1e8] }
        func cm(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        var list: [Feature] = []
        for r in rooms where r.outline.count > 2 {
            // Vu sur la carte, le contour extérieur tourne dans le sens inverse des aiguilles.
            let p = (Polygon.signedArea(r.outline) > 0 ? r.outline.reversed() : r.outline).map(at)
            list.append(Feature(geometry: Shape(type: "Polygon", coordinates: .polygon([p + [p[0]]])), properties: Properties(kind: "piece", name: r.name, storey: r.storey, area: cm(r.area), height: cm(r.height), margin: cm(margin(area: r.id)))))
        }
        for w in walls { list.append(Feature(geometry: Shape(type: "LineString", coordinates: .line([at(w.start), at(w.end)])), properties: Properties(kind: "mur", storey: w.storey, length: cm(w.length), height: cm(w.height), margin: cm(margin(wall: w.id))))) }
        for o in openings { list.append(Feature(geometry: Shape(type: "LineString", coordinates: .line([at(o.start), at(o.end)])), properties: Properties(kind: o.kind.rawValue, storey: o.storey, length: cm(o.width), height: cm(o.height), margin: cm(margin(opening: o))))) }
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? e.encode(Collection(name: name, accuracy: g.accuracy.map(cm), heading: g.heading.map(cm), headingAccuracy: g.headingAccuracy.map(cm), features: list))
    }

    /// Pièces et murs levés à leur hauteur, pour Google Earth.
    public func kml(name: String) -> Data? {
        guard let g = place else { return nil }
        func plain(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        func ring(_ p: [V2], _ height: Double) -> String { (p + [p[0]]).map { let q = spot($0, height, g); return String(format: "%.8f,%.8f,%.3f", q.0, q.1, q.2) }.joined(separator: " ") }
        func solid(_ title: String, _ style: String, _ p: [V2], _ height: Double) -> String {
            let q = Polygon.signedArea(p) > 0 ? p.reversed() : p
            return "<Placemark><name>\(plain(title))</name><styleUrl>#\(style)</styleUrl><Polygon><extrude>1</extrude><altitudeMode>relativeToGround</altitudeMode><outerBoundaryIs><LinearRing><coordinates>\(ring(q, height))</coordinates></LinearRing></outerBoundaryIs></Polygon></Placemark>\n"
        }
        var t = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document><name>\(plain(name))</name>\n"
        t += "<Style id=\"mur\"><LineStyle><width>1</width></LineStyle><PolyStyle><color>ffd0d0d0</color></PolyStyle></Style><Style id=\"piece\"><LineStyle><width>1</width></LineStyle><PolyStyle><color>8066e07a</color></PolyStyle></Style>\n"
        for s in storeys {
            t += "<Folder><name>Niveau \(s)</name>\n"
            for r in rooms where r.storey == s && r.outline.count > 2 { t += solid("\(r.name), \(Units.squareMetres(r.area))", "piece", r.outline, r.base + 0.05) }
            for (n, w) in walls.filter({ $0.storey == s }).enumerated() where w.length > 0.05 {
                let u = (w.end - w.start) / w.length, half = V2(-u.y, u.x) * 0.05
                t += solid("Mur \(n + 1), \(Units.metres(w.length))", "mur", [w.start - half, w.end - half, w.end + half, w.start + half], w.base + w.height)
            }
            t += "</Folder>\n"
        }
        return Data((t + "</Document></kml>\n").utf8)
    }
}
