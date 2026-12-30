import Foundation

/// Toute la bibliothèque dans un seul fichier, et retour. Restaurer ajoute ce qui manque, sans jamais remplacer.
extension SurveyArchive {
    private struct Header: Codable { var version = 1, date = Date() }
    public struct Restored: Sendable, Equatable {
        public var plans = 0, captures = 0, measures = 0
        /// Déjà sur cet iPhone : laissés tels quels.
        public var present = 0
        /// Autres fichiers de l'archive, par nom : les points de la carte, par exemple.
        public var others: [String: Data] = [:]
    }
    private static let planFiles: Set = ["plan.json", "batiment.usdz", "releve.cwscan"], captureFiles: Set = ["scan.ply", "scan.json", "apercu.jpg"]

    /// `others` : ce que l'app garde ailleurs que dans les plans.
    public func backup(to url: URL, others: [String: Data] = [:]) throws {
        let m = FileManager.default
        var files: [(name: String, data: () throws -> Data)] = [("sauvegarde.json", { try JSONEncoder().encode(Header()) })]
        func add(_ folder: URL, _ path: String, _ names: Set<String>) {
            for n in names.sorted() { let f = folder.appending(path: n); if m.fileExists(atPath: f.path) { files.append(("\(path)/\(n)", { try Data(contentsOf: f, options: .mappedIfSafe) })) } }
        }
        for b in try load() { add(directory.appending(path: b.id.uuidString), "Plans/\(b.id.uuidString)", Self.planFiles) }
        for c in try loadCaptures() { add(directory.appending(path: "Scans/\(c.id.uuidString)"), "Scans/\(c.id.uuidString)", Self.captureFiles) }
        let kept = try measures()
        if !kept.isEmpty { files.append(("mesures.json", { try JSONEncoder().encode(kept) })) }
        for (n, d) in others.sorted(by: { $0.key < $1.key }) { files.append(("Autres/\(n)", { d })) }
        do { try Zip.write(files, to: url) } catch { try? m.removeItem(at: url); throw error }
    }

    public func restore(from url: URL) throws -> Restored {
        let d = try Data(contentsOf: url, options: .mappedIfSafe), entries = try Zip.entries(d)
        guard let h = entries.first(where: { $0.name == "sauvegarde.json" }), let header = try? JSONDecoder().decode(Header.self, from: Zip.content(h, in: d)), header.version == 1 else { throw Zip.Problem.unreadable }
        var out = Restored()
        for (kind, names) in [("Plans", Self.planFiles), ("Scans", Self.captureFiles)] {
            // Seuls des identifiants et des noms connus deviennent des chemins : une archive piégée ne peut pas écrire ailleurs.
            let folders = Dictionary(grouping: entries.compactMap { e -> (UUID, String, Zip.Entry)? in
                let p = e.name.split(separator: "/", omittingEmptySubsequences: false)
                guard p.count == 3, p[0] == kind, let id = UUID(uuidString: String(p[1])), names.contains(String(p[2])) else { return nil }
                return (id, String(p[2]), e)
            }, by: \.0)
            for (id, files) in folders {
                let home = kind == "Plans" ? directory.appending(path: id.uuidString) : directory.appending(path: "Scans/\(id.uuidString)")
                guard !FileManager.default.fileExists(atPath: home.path) else { out.present += 1; continue }
                var body: [String: Data] = [:]
                for f in files { body[f.1] = try Zip.content(f.2, in: d) }
                // Un dossier sans fiche lisible ne s'afficherait jamais.
                if kind == "Plans" { guard let p = body["plan.json"], (try? JSONDecoder().decode(Building.self, from: p))?.id == id else { throw Zip.Problem.damaged("plan illisible") } }
                else { guard let p = body["scan.json"], (try? JSONDecoder().decode(Capture.self, from: p))?.id == id, body["scan.ply"] != nil else { throw Zip.Problem.damaged("scan illisible") } }
                do {
                    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                    // La fiche en dernier : tant qu'elle manque, le dossier n'est pas montré.
                    for (n, b) in body.sorted(by: { ($0.key.hasSuffix(".json") ? 1 : 0, $0.key) < ($1.key.hasSuffix(".json") ? 1 : 0, $1.key) }) { try write(b, to: home.appending(path: n)) }
                } catch { try? FileManager.default.removeItem(at: home); throw error }
                if kind == "Plans" { out.plans += 1 } else { out.captures += 1 }
            }
        }
        if let e = entries.first(where: { $0.name == "mesures.json" }) {
            let own = try measures(), known = Set(own.map(\.id)), new = try JSONDecoder().decode([KeptMeasure].self, from: Zip.content(e, in: d)).filter { !known.contains($0.id) }
            if !new.isEmpty { try save((own + new).sorted { $0.date > $1.date }) }
            out.measures = new.count
        }
        for e in entries where e.name.hasPrefix("Autres/") { out.others[String(e.name.dropFirst(7))] = try Zip.content(e, in: d) }
        return out
    }
}
