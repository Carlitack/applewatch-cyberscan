import CyberCore
import Foundation

/// Parseur des fichiers texte du Flipper (.sub, .nfc, .rfid) : format « Clé: valeur » par ligne.
enum FlipperFile {
    static func fields(_ text: String) -> [(String, String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let i = line.firstIndex(of: ":") else { return nil }
            let k = line[..<i].trimmingCharacters(in: .whitespaces)
            let v = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
            return k.isEmpty ? nil : (k, v)
        }
    }
    static func first(_ fields: [(String, String)], _ key: String) -> String? {
        fields.first { $0.0.caseInsensitiveCompare(key) == .orderedSame }?.1
    }
    static func all(_ fields: [(String, String)], _ key: String) -> [String] {
        fields.filter { $0.0.caseInsensitiveCompare(key) == .orderedSame }.map(\.1)
    }
}

// MARK: Sub-GHz

enum SubGhz {
    /// Protocoles à code fixe (rejouable) vs code tournant (anti-rejeu). Source : docs Flipper SubGHz.
    static let fixedCode = Set([
        "Princeton", "CAME", "CAME TWEE", "Nice FLO", "Holtek", "Holtek_HT12X", "Chamberlain", "Cham_Code",
        "Linear", "Ansonic", "Hormann HSM", "Clemsa", "Doitrand", "GateTX", "IntertechnoV3", "BETT", "Magellan",
    ].map(normalized))
    static let rollingCode = Set([
        "KeeLoq", "Security+ 2.0", "Security+ 1.0", "Star Line", "Alutech AT-4N", "Somfy Telis",
        "Somfy Keytis", "Nice FloR-S", "Faac SLH", "Hormann BiSecur", "CAME Atomo",
    ].map(normalized))

    /// « Nice FLO », « nice_flo » et « NiceFlo » désignent le même protocole ; « Security+ 1.0 » et « 2.0 » non.
    static func normalized(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }

    static func analyze(_ fields: [(String, String)]) -> CaptureReport {
        var r = CaptureReport(kind: .subghz)
        let freq = FlipperFile.first(fields, "Frequency")
        let preset = FlipperFile.first(fields, "Preset")?.replacingOccurrences(of: "FuriHalSubGhzPreset", with: "")
        let proto = FlipperFile.first(fields, "Protocol") ?? "RAW"
        if let f = freq.flatMap(Double.init) { r.summary["Fréquence"] = String(format: "%.3f MHz", f / 1_000_000) }
        if let p = preset { r.summary["Modulation"] = p }
        r.summary["Protocole"] = proto
        if let bit = FlipperFile.first(fields, "Bit") { r.summary["Bits"] = bit }
        if let key = FlipperFile.first(fields, "Key") { r.summary["Clé"] = key }

        let low = normalized(proto)
        if low == "raw" {
            r.findings.append(.init("subghz-raw", "Signal brut (RAW), protocole non décodé", .low,
                "Le fichier ne dit pas si le code est fixe, donc rejouable, ou tournant. Rien ne peut en être conclu.",
                "Pour une télécommande que vous possédez : relisez-la avec « Sub-GHz › Read », qui identifie le protocole."))
        } else if rollingCode.contains(low) {
            r.findings.append(.init("subghz-rolling", "Code tournant (anti-rejeu)", .info,
                "Protocole \(proto) : chaque appui change le code. Une capture ne se rejoue pas telle quelle.",
                "Bonne pratique. Rien à corriger."))
        } else if fixedCode.contains(low) {
            r.findings.append(.init("subghz-fixed", "Code fixe rejouable", .high,
                "Protocole \(proto) : le code ne change pas d'un appui à l'autre. Une capture peut être rejouée pour obtenir le même effet.",
                "Remplacez la télécommande/récepteur par un modèle à code tournant."))
        } else {
            r.findings.append(.init("subghz-unknown", "Protocole non classé", .low,
                "Protocole \(proto) non reconnu comme fixe ou tournant.",
                "Vérifiez la documentation du dispositif pour savoir s'il résiste au rejeu."))
        }
        if let f = freq.flatMap(Double.init), ![433_920_000.0, 315_000_000, 868_350_000, 915_000_000].contains(where: { abs($0 - f) < 2_000_000 }) {
            r.summary["Note"] = "Fréquence hors bandes ISM courantes"
        }
        return r
    }
}

// MARK: NFC

enum NFC {
    /// Clés Mifare Classic connues/par défaut : leur présence rend la carte clonable sans effort.
    static let defaultKeys: Set<String> = [
        "ffffffffffff", "000000000000", "a0a1a2a3a4a5", "d3f7d3f7d3f7", "b0b1b2b3b4b5",
        "4d3a99c351dd", "1a982c7e459a", "aabbccddeeff", "714c5c886e97", "587ee5f9350f",
        "a0478cc39091", "533cb6c723f6", "8fd0a4f256e9",
    ]

    /// Clés A et B de chaque secteur. Elles encadrent les droits d'accès dans son dernier bloc : « FF…FF 07 80 69 xx FF…FF ».
    /// Le Flipper écrit « ?? » pour ce qu'il n'a pas pu lire.
    static func sectorKeys(_ fields: [(String, String)]) -> [(a: String, b: String)] {
        fields.compactMap { name, value in
            let part = name.split(separator: " ")
            guard part.count == 2, part[0].lowercased() == "block", let n = Int(part[1]), n >= 0, n < 128 ? n % 4 == 3 : n % 16 == 15 else { return nil }
            let bytes = value.lowercased().split(separator: " ")
            guard bytes.count == 16, bytes.allSatisfy({ $0.count == 2 }) else { return nil }
            return (bytes[0..<6].joined(), bytes[10..<16].joined())
        }
    }
    static func analyze(_ fields: [(String, String)]) -> CaptureReport {
        var r = CaptureReport(kind: .nfc)
        let type = FlipperFile.first(fields, "Device type") ?? "Inconnu"
        let uid = FlipperFile.first(fields, "UID") ?? ""
        r.summary["Type"] = type
        if !uid.isEmpty { r.summary["UID"] = uid }
        if let atqa = FlipperFile.first(fields, "ATQA") { r.summary["ATQA"] = atqa }
        if let sak = FlipperFile.first(fields, "SAK") { r.summary["SAK"] = sak }
        let uidBytes = uid.split(separator: " ").count

        let keys = (FlipperFile.all(fields, "Key A") + FlipperFile.all(fields, "Key B")
            + fields.filter { $0.0.lowercased().hasPrefix("key a") || $0.0.lowercased().hasPrefix("key b") }.map(\.1))
            .map { $0.replacingOccurrences(of: " ", with: "").lowercased() }
        let low = type.lowercased(), sectors = low.contains("mifare classic") ? sectorKeys(fields) : []
        let weak = Set(keys + sectors.flatMap { [$0.a, $0.b] }).intersection(defaultKeys)
        let exposed = sectors.filter { defaultKeys.contains($0.a) || defaultKeys.contains($0.b) }

        if low.contains("mifare classic") {
            r.findings.append(.init("nfc-classic", "Mifare Classic (CRYPTO1)", .medium,
                "Mifare Classic utilise CRYPTO1, cassé depuis 2008 (attaques nested/darkside/hardnested).",
                "Pour un contrôle d'accès que vous gérez : migrez vers DESFire EV2/EV3 ou un badge à cryptographie forte."))
            if !weak.isEmpty {
                let count = sectors.isEmpty ? "" : " sur \(exposed.count) secteur(s) parmi \(sectors.count)"
                r.findings.append(.init("nfc-default-keys", "Clés par défaut présentes", .high,
                    "Clés connues de tous\(count) : \(weak.sorted().joined(separator: ", ")). Ce qu'elles protègent se lit et se copie sans aucune attaque.",
                    "Changez toutes les clés de secteur ; n'utilisez jamais les clés d'usine."))
            } else if !sectors.isEmpty, sectors.allSatisfy({ $0.a.contains("?") && $0.b.contains("?") }) {
                r.findings.append(.init("nfc-keys-unread", "Clés non lues", .info, "Aucune clé de secteur n'est dans le fichier : l'usage de clés par défaut n'a pas pu être vérifié.", "—"))
            }
        } else if low.contains("ultralight") || low.contains("ntag") {
            r.findings.append(.init("nfc-ultralight", "Mifare Ultralight / NTAG", .low,
                "Mémoire souvent lisible librement. Sans mot de passe/signature, le contenu se copie.",
                "Activez la protection par mot de passe et la signature (NTAG) si le cas d'usage le demande."))
        } else if low == "uid" || low.contains("iso14443-3a") {
            r.findings.append(.init("nfc-uid-only", "Carte identifiée par UID seul", .high,
                "Aucune donnée protégée : si le système ne vérifie que l'UID, un simple clone d'UID suffit.",
                "N'authentifiez jamais sur l'UID seul ; utilisez une carte avec cryptographie et challenge-réponse."))
        }
        // Indice de carte « magic » : UID réinscriptible => souvent un clone/carte magique, pas un original.
        if uidBytes == 4, low.contains("classic"), FlipperFile.first(fields, "Block 0") != nil {
            r.summary["Note"] = "UID 4 octets + bloc 0 présent — vérifiez s'il s'agit d'une carte réinscriptible (« magic »)"
        }
        if r.findings.isEmpty {
            r.findings.append(.init("nfc-info", "Carte lue", .info, "Type \(type). Aucun point faible évident parmi les contrôles effectués.", "—"))
        }
        return r
    }
}

// MARK: RFID 125 kHz

enum RFID {
    static func analyze(_ fields: [(String, String)]) -> CaptureReport {
        var r = CaptureReport(kind: .rfid)
        let type = FlipperFile.first(fields, "Key type") ?? "Inconnu"
        let data = FlipperFile.first(fields, "Data") ?? ""
        r.summary["Type"] = type
        if !data.isEmpty { r.summary["Données"] = data }
        let low = type.lowercased()
        if ["em4100", "em410", "h10301", "hidprox", "indala", "indala26", "awid", "ioproxxsf", "ioprox", "fdx"].contains(where: low.contains) {
            r.findings.append(.init("rfid-static", "Badge 125 kHz sans chiffrement", .high,
                "\(type) transmet un identifiant statique en clair, sans authentification. Il se clone en quelques secondes.",
                "Pour un accès que vous gérez : passez au 13,56 MHz avec cryptographie (DESFire, SEOS, iCLASS SE)."))
        } else {
            r.findings.append(.init("rfid-info", "Badge lu", .low, "Type \(type). La plupart des badges 125 kHz sont clonables.", "Vérifiez si une version chiffrée 13,56 MHz existe pour ce système."))
        }
        return r
    }
}
