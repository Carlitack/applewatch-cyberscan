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
    static let fixedCode: Set<String> = [
        "princeton", "came", "came_twee", "nice_flo", "holtek", "holtek_ht12x", "chamberlain",
        "linear", "ansonic", "hormann_hsm", "clemsa", "doitrand", "gate_tx", "intertechno_v3", "bett", "magellan",
    ]
    static let rollingCode: Set<String> = [
        "keeloq", "security+_2.0", "security+_1.0", "star_line", "alutech_at_4n", "somfy_telis",
        "somfy_keytis", "nice_flor_s", "faac_slh", "hormann_bisecur",
    ]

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

        let low = proto.lowercased()
        if low == "raw" {
            r.findings.append(.init("subghz-raw", "Signal brut (RAW) rejouable", .high,
                "Une capture RAW peut être retransmise telle quelle. Si la cible agit sur une simple retransmission, elle est vulnérable au rejeu.",
                "Pour une télécommande que vous possédez : passez à un système à code tournant (KeeLoq, Security+ 2.0)."))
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
        let weak = Set(keys).intersection(defaultKeys)
        let low = type.lowercased()

        if low.contains("mifare classic") {
            r.findings.append(.init("nfc-classic", "Mifare Classic (CRYPTO1)", .medium,
                "Mifare Classic utilise CRYPTO1, cassé depuis 2008 (attaques nested/darkside/hardnested).",
                "Pour un contrôle d'accès que vous gérez : migrez vers DESFire EV2/EV3 ou un badge à cryptographie forte."))
            if !weak.isEmpty {
                r.findings.append(.init("nfc-default-keys", "Clés par défaut présentes", .high,
                    "La carte utilise des clés connues (\(weak.sorted().joined(separator: ", "))). Elle est lisible et clonable sans aucune attaque.",
                    "Changez toutes les clés de secteur ; n'utilisez jamais les clés d'usine."))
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
