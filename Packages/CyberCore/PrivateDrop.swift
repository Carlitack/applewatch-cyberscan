import Foundation

/// Dépose des fichiers dans un dépôt GitHub privé, avec une clé que la personne a créée elle-même.
/// Un dépôt visible de tous est toujours refusé : un scan montre l'intérieur d'un logement.
public struct PrivateDrop: Sendable {
    /// « compte/depot ».
    public let repository: String
    private let key: String
    private let http: any HTTPClient
    private let isFrugal: Bool
    /// Essayé le 1er janvier 2027 : 40 Mo passent, 45 Mo sont refusés (HTTP 422). Une bonne marge évite de dépendre de ce seuil.
    public static let limit = 25_000_000
    /// Morceaux assez petits pour être déposés. Mis bout à bout, ils redonnent le fichier.
    public static func parts(_ d: Data, limit: Int = PrivateDrop.limit) -> [Data] {
        d.count <= limit ? [d] : stride(from: 0, to: d.count, by: limit).map { d.subdata(in: (d.startIndex + $0)..<(d.startIndex + min(d.count, $0 + limit))) }
    }

    /// `isFrugal` : jamais par le réseau mobile.
    public init(repository: String, key: String, http: any HTTPClient, isFrugal: Bool = false) throws {
        guard let r = Self.clean(repository) else { throw CyberError.invalidInput("Écrivez le dépôt comme ceci : compte/depot.") }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, k.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { throw CyberError.invalidInput("Cette clé GitHub n'est pas complète.") }
        self.repository = r; self.key = k; self.http = http; self.isFrugal = isFrugal
    }
    /// Accepte aussi l'adresse de la page du dépôt.
    public static func clean(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://", "www.", "github.com/"] where t.lowercased().hasPrefix(p) { t.removeFirst(p.count) }
        let parts = t.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { return nil }
        let name = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        func isFine(_ s: String) -> Bool { !s.isEmpty && s != "." && s != ".." && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } }
        return isFine(parts[0]) && isFine(name) ? "\(parts[0])/\(name)" : nil
    }

    /// Le dépôt existe, et personne d'autre ne peut le lire.
    public func checkPrivate() async throws {
        struct Answer: Decodable { let `private`: Bool }
        let d = try await call("")
        guard let a = try? JSONDecoder().decode(Answer.self, from: d) else { throw CyberError.malformedResponse("GitHub") }
        guard a.private else { throw CyberError.permissionDenied("Ce dépôt est public : tout le monde verrait vos scans. Rendez-le privé, ou choisissez-en un autre.") }
    }
    /// La clé a le droit d'écrire. L'essai ne laisse aucun fichier dans le dépôt.
    public func checkWriting() async throws { _ = try await call("/git/blobs", method: "POST", body: Data(#"{"content":"essai","encoding":"utf-8"}"#.utf8)) }

    /// Dépose un fichier. S'il y est déjà, il n'est pas remplacé.
    /// `path` : lettres, chiffres, tirets, points et barres seulement.
    public func put(_ data: Data, at path: String) async throws {
        guard data.count <= Self.limit else { throw CyberError.invalidInput("Fichier trop gros pour GitHub.") }
        guard !path.isEmpty, !path.contains(".."), path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_./".contains($0)) }) else { throw CyberError.invalidInput("Nom de fichier refusé.") }
        // Écrit à la main : un encodeur JSON copierait plusieurs fois des dizaines de mégaoctets.
        var body = Data(#"{"message":"Scan CYBER WATCH","content":""#.utf8)
        body.append(data.base64EncodedData())
        body.append(Data(#""}"#.utf8))
        do { _ = try await call("/contents/\(path)", method: "PUT", body: body) }
        catch CyberError.http(status: 422, host: let h) {
            // GitHub refuse d'écraser : déjà déposé, ou autre chose ne va pas.
            guard (try? await call("/contents/\(path)", accept: "application/vnd.github.object+json")) != nil else { throw CyberError.http(status: 422, host: h) }
        }
    }

    private func call(_ path: String, method: String = "GET", body: Data? = nil, accept: String = "application/vnd.github+json") async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)\(path)") else { throw CyberError.invalidInput("Dépôt refusé.") }
        var r = HTTPRequest(url, headers: ["Authorization": "Bearer \(key)", "Accept": accept, "X-GitHub-Api-Version": "2022-11-28"])
        r.method = method; r.body = body; r.isFrugal = isFrugal
        if body != nil { r.headers["Content-Type"] = "application/json" }
        do { return try await http.get(r) }
        catch CyberError.http(status: 401, host: _) { throw CyberError.permissionDenied("GitHub refuse cette clé : elle est fausse, ou expirée.") }
        catch CyberError.http(status: 403, host: _) { throw CyberError.permissionDenied("GitHub refuse l'envoi. La clé doit avoir « Contents : Read and write » sur ce dépôt.") }
        catch CyberError.notFound { throw CyberError.permissionDenied("Dépôt introuvable avec cette clé. Vérifiez son nom, et que la clé y donne accès.") }
    }
}
