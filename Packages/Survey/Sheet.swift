import Foundation

extension FloorPlan {
    public struct Fact: Sendable, Equatable, Identifiable {
        public var title: String, value: String, detail: String
        public var id: String { title }
    }
    /// Fiche de précision : comment ce plan a été mesuré, et ce qu'il vaut. La même à l'écran et dans le PDF.
    public var sheet: [Fact] {
        var out: [Fact] = []
        func percent(_ v: Double) -> String { Units.number(v * 100, 1) + " %" }
        if let p = precision {
            let done = p.walls.count { $0.views > 0 }, doubtful = p.walls.count { $0.views > 0 && $0.rival != nil }
            out.append(Fact(title: "Murs remesurés", value: "\(done) sur \(walls.count)", detail: done < walls.count ? "les autres gardent le relevé d'Apple, moins sûr" : "tous, sur les points du LiDAR"))
            out.append(Fact(title: "Images du LiDAR", value: "\(p.frames)", detail: "trajet corrigé de \(Units.centimetres(p.drift)) au plus"))
            if doubtful > 0 { out.append(Fact(title: "Murs à vérifier", value: "\(doubtful)", detail: "un meuble ou un renfoncement cache peut-être le vrai mur")) }
        } else {
            out.append(Fact(title: "Murs remesurés", value: "aucun", detail: "murs tels que relevés par Apple, marges plus larges"))
        }
        let sure = walls.sorted { margin(wall: $0.id) < margin(wall: $1.id) }
        if let last = sure.last {
            out.append(Fact(title: "Marge d'un mur", value: "± " + Units.centimetres(margin(wall: sure[sure.count / 2].id)), detail: "la plus large : ± \(Units.centimetres(margin(wall: last.id))) (\(title(of: last.id)))"))
        }
        out.append(Fact(title: "Surface", value: Units.squareMetres(area), detail: areaMarginText))
        if !edits.isEmpty { out.append(Fact(title: "Retouches", value: "\(editCount)", detail: "faites à la main, par-dessus le relevé")) }
        if checks.isEmpty {
            out.append(Fact(title: "Vraies mesures", value: "aucune", detail: "une seule, au mètre, resserre toutes les marges"))
        } else {
            let doubtful = checks.count(where: \.isDoubtful), gap = checks.map { abs($0.gap) }.max() ?? 0
            out.append(Fact(title: "Vraies mesures", value: "\(checks.count)", detail: doubtful > 0 ? "\(doubtful) contredit le reste : à refaire" : !isScaled ? "portes et fenêtres seulement : mesurez aussi un grand mur" : "écart restant : \(Units.millimetres(gap)) au plus"))
        }
        out.append(Fact(title: "Échelle de l'iPhone", value: (bias.scale < 0 ? "−" : "+") + percent(abs(bias.scale)), detail: "± \(percent(2 * bias.sigma)), " + (!isScaled ? "apprise des plans déjà vérifiés, ou inconnue" : "d'après vos mesures")))
        return out
    }

    /// « Bosse de 18 mm », « Penché de 4 cm vers la pièce ». Vide : rien de visible, ou surface pas assez vue.
    public func flaws(of surface: UUID) -> [String] {
        var out = reliefs[surface]?.defects().prefix(3).map { ($0.depth > 0 ? "Bosse de " : "Creux de ") + Units.millimetres(abs($0.depth)) } ?? []
        if let l = lean(of: surface), abs(l.value) > l.margin { out.append("Penché de \(Units.number(abs(l.value) * 100, 0)) cm " + (l.value > 0 ? "vers la pièce" : "vers l'extérieur")) }
        return out
    }
}

extension FloorPlan {
    /// Portes et fenêtres d'un mur vu de la pièce : distance depuis son bord gauche et hauteur depuis son pied, comme les défauts.
    public func holes(in wall: UUID) -> [(kind: Opening.Kind, low: V2, high: V2)] {
        guard let w = walls.first(where: { $0.id == wall }), w.length > 0 else { return [] }
        let middle = (w.start + w.end) / 2, d = (w.end - w.start) / w.length
        var inside = V2(-d.y, d.x)
        if let r = rooms.first(where: { $0.id == w.room }), !Polygon.contains(r.outline, middle + inside * 0.1) { inside = -inside }
        // Face au mur, la droite.
        let right = V2(inside.y, -inside.x)
        return openings.filter { $0.wall == wall }.map { o in
            let a = ((o.start - middle) * right).sum() + w.length / 2, b = ((o.end - middle) * right).sum() + w.length / 2, foot = o.base - w.base
            return (o.kind, V2(min(a, b), foot), V2(max(a, b), foot + o.height))
        }
    }
}
