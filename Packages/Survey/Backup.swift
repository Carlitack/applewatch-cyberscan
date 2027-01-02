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
    private static let planFiles: Set = ["plan.json", "batiment.usdz", "releve.cwscan", pinFile], captureFiles: Set = ["scan.ply", "scan.json", "apercu.jpg", "photos.json", "decor.ply", "habillage.bin", "visite.cwvisite", pinFile]
    /// Version au trajet redressé, dans son propre dossier.
    private static let straightFiles: Set = ["scan.ply", "photos.json", "habillage.bin"]
    /// « photo-0012.jpg » ou « page-3.jpg » : une lettre de plus, et le fichier est ignoré.
    private static func isPicture(_ n: String) -> Bool {
        for (head, digits) in [("photo-", 4), ("page-", 1)] where n.hasPrefix(head) && n.hasSuffix(".jpg") && n.utf8.count == head.utf8.count + digits + 4 { return n.dropFirst(head.count).prefix(digits).utf8.allSatisfy { (48...57).contains($0) } }
        return false
    }

    /// `others` : ce que l'app garde ailleurs que dans les plans.
    public func backup(to url: URL, others: [String: Data] = [:]) throws {
        let m = FileManager.default
        var files: [(name: String, data: () throws -> Data)] = [("sauvegarde.json", { try JSONEncoder().encode(Header()) })]
        func add(_ folder: URL, _ path: String, _ names: Set<String>) {
            let all = (try? m.contentsOfDirectory(atPath: folder.path)) ?? []
            for n in all.sorted() where names.contains(n) || Self.isPicture(n) || Self.isAttachment(n) { let f = folder.appending(path: n); files.append(("\(path)/\(n)", { try Data(contentsOf: f, options: .mappedIfSafe) })) }
        }
        for b in try load() { add(directory.appending(path: b.id.uuidString), "Plans/\(b.id.uuidString)", Self.planFiles) }
        for c in try loadCaptures() {
            add(home(c.id), "Scans/\(c.id.uuidString)", Self.captureFiles)
            if hasStraight(c.id) { add(home(c.id, .straight), "Scans/\(c.id.uuidString)/\(Self.straightFolder)", Self.straightFiles) }
        }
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
                guard p.count >= 3, p[0] == kind, let id = UUID(uuidString: String(p[1])) else { return nil }
                if p.count == 4, kind == "Scans", p[2] == Self.straightFolder, Self.straightFiles.contains(String(p[3])) || Self.isPicture(String(p[3])) { return (id, "\(Self.straightFolder)/\(p[3])", e) }
                guard p.count == 3, names.contains(String(p[2])) || Self.isAttachment(String(p[2])) || (kind == "Scans" && Self.isPicture(String(p[2]))) else { return nil }
                return (id, String(p[2]), e)
            }, by: \.0)
            for (id, files) in folders {
                let home = kind == "Plans" ? directory.appending(path: id.uuidString) : directory.appending(path: "Scans/\(id.uuidString)")
                guard !FileManager.default.fileExists(atPath: home.path) else { out.present += 1; continue }
                func read(_ n: String) throws -> Data? { try files.first { $0.1 == n }.map { try Zip.content($0.2, in: d) } }
                // Un dossier sans fiche lisible ne s'afficherait jamais.
                if kind == "Plans" { guard let p = try read("plan.json"), (try? JSONDecoder().decode(Building.self, from: p))?.id == id else { throw Zip.Problem.damaged("plan illisible") } }
                else { guard let p = try read("scan.json"), (try? JSONDecoder().decode(Capture.self, from: p))?.id == id, files.contains(where: { $0.1 == "scan.ply" }) else { throw Zip.Problem.damaged("scan illisible") } }
                do {
                    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                    if files.contains(where: { $0.1.hasPrefix(Self.straightFolder) }) { try FileManager.default.createDirectory(at: home.appending(path: Self.straightFolder), withIntermediateDirectories: true) }
                    // Un fichier à la fois : des centaines de photos ne tiendraient pas en mémoire. La fiche en dernier : tant qu'elle manque, le dossier n'est pas montré.
                    let last = kind == "Plans" ? "plan.json" : "scan.json"
                    for f in files.sorted(by: { ($0.1 == last ? 1 : 0, $0.1) < ($1.1 == last ? 1 : 0, $1.1) }) { try write(Zip.content(f.2, in: d), to: home.appending(path: f.1)) }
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
