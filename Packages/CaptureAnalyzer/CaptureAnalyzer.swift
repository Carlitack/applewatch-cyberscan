import CyberCore
import Foundation

public enum CaptureAnalyzer {
    /// Analyse une capture/un dump du Flipper ou du Marauder, d'après son contenu. Aucune exécution, aucune émission.
    public static func analyze(_ data: [UInt8], filename: String = "") throws -> CaptureReport {
        if data.count >= 4 {
            let m = Array(data[0..<4])
            let pcapMagics: [[UInt8]] = [[0xD4, 0xC3, 0xB2, 0xA1], [0xA1, 0xB2, 0xC3, 0xD4], [0x4D, 0x3C, 0xB2, 0xA1], [0xA1, 0xB2, 0x3C, 0x4D], [0x0A, 0x0D, 0x0D, 0x0A]]
            if pcapMagics.contains(m) { return wifi(data) }
        }
        let text = String(decoding: data.prefix(200_000), as: UTF8.self)
        let fields = FlipperFile.fields(text)
        let filetype = (FlipperFile.first(fields, "Filetype") ?? "").lowercased()
        if filetype.contains("subghz") || FlipperFile.first(fields, "Frequency") != nil { return SubGhz.analyze(fields) }
        if filetype.contains("nfc") || FlipperFile.first(fields, "Device type") != nil { return NFC.analyze(fields) }
        if filetype.contains("rfid") || FlipperFile.first(fields, "Key type") != nil { return RFID.analyze(fields) }
        if filename.lowercased().hasSuffix(".pcap") || filename.lowercased().hasSuffix(".pcapng") || filename.lowercased().hasSuffix(".cap") { return wifi(data) }
        throw CyberError.invalidInput("Fichier non reconnu. Attendu : .pcap / .pcapng (Wi-Fi), ou .sub / .nfc / .rfid (Flipper).")
    }

    // MARK: Wi-Fi 802.11

    static func wifi(_ data: [UInt8]) -> CaptureReport {
        var r = CaptureReport(kind: .wifi)
        var aps: [String: AccessPoint] = [:], exchanges: [String: Set<Int>] = [:]
        var radio = 0
        let capture = Pcap.read(data)
        r.packets = capture.frames.count
        if capture.isPartial { r.summary["Note"] = "Fichier incomplet : seules les \(r.packets) premières trames sont lues." }
        for f in capture.frames {
            guard let slice = Pcap.dot11(f) else { continue }
            radio += 1
            let b = Array(slice)
            guard let fc0 = b.first else { continue }
            let type = (fc0 >> 2) & 0x3, subtype = (fc0 >> 4) & 0xF
            if type == 0, subtype == 8 || subtype == 5 { ingestBeacon(b, isTruncated: f.isTruncated, into: &aps) }   // beacon / probe response
            else if type == 0, subtype == 12 { r.deauthFrames += 1 }                              // deauth
            else if type == 2, let start = eapol(b) {
                r.eapolFrames += 1
                if let step = handshakeStep(b, start) { exchanges[[mac(b, 4), mac(b, 10)].sorted().joined(separator: " "), default: []].insert(step) }
            }
        }
        // Un « handshake » exploitable associe la réponse du client (2) au défi de la borne (1 ou 3).
        for (pair, steps) in exchanges where steps.contains(2) && !steps.isDisjoint(with: [1, 3]) {
            r.handshakes = (r.handshakes ?? 0) + 1
            for m in pair.split(separator: " ").map(String.init) where aps[m] != nil { aps[m]!.hasHandshake = true }
        }
        r.accessPoints = aps.values.sorted { ($0.beacons, $1.bssid) > ($1.beacons, $0.bssid) }
        guard radio > 0 else {
            r.findings = [r.packets == 0
                ? .init("wifi-empty", "Aucune trame lisible", .low, "Le fichier est vide, tronqué ou d'un format non pris en charge. Rien ne peut en être conclu.", "Refaites la capture.")
                : .init("wifi-not80211", "Ce n'est pas une capture Wi-Fi", .low, "Les \(r.packets) trames sont de type « \(capture.frames.first.map { Pcap.name($0.linktype) } ?? "inconnu") », sans en-tête 802.11. Aucun contrôle Wi-Fi n'a pu être fait.", "Capturez en mode moniteur (Marauder, carte Wi-Fi compatible).")]
            return r
        }
        r.findings = wifiFindings(r)
        return r
    }

    private static func mac(_ b: [UInt8], _ o: Int) -> String {
        guard o + 6 <= b.count else { return "??" }
        return (o..<o + 6).map { String(format: "%02X", b[$0]) }.joined(separator: ":")
    }

    /// Élément RSN (802.11 §9.4.2.24) : chiffrements et méthodes d'authentification acceptés.
    private struct RSN {
        var ciphers: Set<UInt8> = [], methods: Set<UInt8> = []
        init?(_ v: [UInt8]) {
            func suite(_ o: Int) -> UInt8? { o + 4 <= v.count && Array(v[o..<o + 3]) == [0x00, 0x0F, 0xAC] ? v[o + 3] : nil }
            func u16(_ o: Int) -> Int? { o + 2 <= v.count ? Int(v[o]) | Int(v[o + 1]) << 8 : nil }
            guard v.count >= 8 else { return nil }
            if let g = suite(2) { ciphers.insert(g) }
            var o = 6
            guard let pairs = u16(o) else { return nil }
            for k in 0..<min(pairs, 16) { if let c = suite(o + 2 + 4 * k) { ciphers.insert(c) } }
            o += 2 + 4 * pairs
            guard let n = u16(o) else { return }
            for k in 0..<min(n, 16) { if let a = suite(o + 2 + 4 * k) { methods.insert(a) } }
        }
        var usesTKIP: Bool { ciphers.contains(2) }
        var title: String {
            let sae = !methods.isDisjoint(with: [8, 9, 24, 25]), psk = !methods.isDisjoint(with: [2, 4, 6])
            if methods.contains(18) { return "OWE (ouvert, chiffré)" }
            if sae { return psk ? "WPA2/WPA3" : "WPA3" }
            if !methods.isDisjoint(with: [12, 13]) { return "WPA3-Entreprise" }
            return !psk && !methods.isDisjoint(with: [1, 3, 5]) ? "WPA2-Entreprise" : "WPA2"
        }
    }

    private static func ingestBeacon(_ b: [UInt8], isTruncated: Bool, into aps: inout [String: AccessPoint]) {
        guard b.count >= 36 else { return }
        let bssid = mac(b, 16)                                   // addr3
        var ap = aps[bssid] ?? AccessPoint(bssid: bssid, ssid: "", security: AccessPoint.undetermined)
        ap.beacons += 1
        let privacy = (UInt16(b[34]) | UInt16(b[35]) << 8) & 0x10 != 0
        var i = 36, rsn: RSN?, wpa = false, isComplete = !isTruncated
        while i + 2 <= b.count {
            let tag = Int(b[i]), len = Int(b[i + 1]), start = i + 2
            guard start + len <= b.count else {
                // Quatre octets de reste : la somme de contrôle que certaines cartes ajoutent.
                if b.count - i > 4 { isComplete = false }
                break
            }
            let val = Array(b[start..<start + len])
            switch tag {
            case 0: if let s = String(bytes: val, encoding: .utf8), !s.isEmpty, !val.allSatisfy({ $0 == 0 }) { ap.ssid = s }
            case 3: if let c = val.first { ap.channel = Int(c) }
            case 48: rsn = RSN(val) ?? rsn
            case 221: if val.count >= 4, Array(val[0..<4]) == [0x00, 0x50, 0xF2, 0x01] { wpa = true }  // WPA (Microsoft)
            default: break
            }
            i = start + len
        }
        // Une balise coupée ne montre pas tout : elle ne remplace jamais ce qu'une balise entière a établi.
        if isComplete || ap.security == AccessPoint.undetermined {
            if let rsn {
                ap.security = wpa && isComplete ? "WPA/" + rsn.title : rsn.title
                ap.acceptsTKIP = wpa || rsn.usesTKIP
            } else if wpa, isComplete { ap.security = "WPA"; ap.acceptsTKIP = true }
            else if isComplete { ap.security = privacy ? "WEP" : "Ouvert" }
            // Sans le bit « privacy », le réseau est ouvert quoi que contienne la suite.
            else if !privacy, !wpa { ap.security = "Ouvert" }
        }
        aps[bssid] = ap
    }

    /// Position de l'en-tête 802.1X qui suit la signature LLC/SNAP « EAPOL », à sa place exacte dans la trame.
    private static func eapol(_ b: [UInt8]) -> Int? {
        guard b.count >= 24, b[1] & 0x40 == 0 else { return nil }        // trame chiffrée : contenu illisible
        let header = 24 + (b[1] & 0x03 == 0x03 ? 6 : 0) + (b[0] & 0x80 != 0 ? 2 : 0)   // adresse 4, QoS
        guard header + 8 <= b.count, Array(b[header..<header + 8]) == [0xAA, 0xAA, 0x03, 0x00, 0x00, 0x00, 0x88, 0x8E] else { return nil }
        return header + 8
    }
    /// Numéro (1 à 4) du message d'échange de clés, d'après ses indicateurs.
    private static func handshakeStep(_ b: [UInt8], _ o: Int) -> Int? {
        guard o + 7 <= b.count, b[o + 1] == 3 else { return nil }
        let info = UInt16(b[o + 5]) << 8 | UInt16(b[o + 6])
        guard info & 0x0008 != 0 else { return nil }                     // clé individuelle seulement
        switch (info & 0x0080 != 0, info & 0x0100 != 0) {                 // ACK, MIC
        case (true, false): return 1
        case (true, true): return 3
        case (false, true):
            // Le message 4 porte l'indicateur « Secure » en WPA2 ; en WPA, seule l'absence de données le distingue du 2.
            let isEmpty = o + 99 <= b.count && b[o + 97] == 0 && b[o + 98] == 0
            return info & 0x0200 != 0 || isEmpty ? 4 : 2
        default: return nil
        }
    }

    private static func wifiFindings(_ r: CaptureReport) -> [CaptureFinding] {
        var f: [CaptureFinding] = []
        let open = r.accessPoints.filter { $0.security == "Ouvert" }
        let wep = r.accessPoints.filter { $0.security == "WEP" }
        let wpa1 = r.accessPoints.filter { $0.security == "WPA" }
        let mixed = r.accessPoints.filter { $0.security != "WPA" && $0.acceptsTKIP == true }
        let unknown = r.accessPoints.filter { $0.security == AccessPoint.undetermined }
        let hidden = r.accessPoints.filter { $0.ssid.isEmpty }
        if !open.isEmpty { f.append(.init("wifi-open", "Réseau(x) ouvert(s)", .high, "Sans chiffrement : \(names(open)). Tout le trafic est lisible en clair.", "Activez WPA2/WPA3 avec une phrase de passe robuste.")) }
        if !wep.isEmpty { f.append(.init("wifi-wep", "WEP (cassé)", .high, "WEP se casse en minutes : \(names(wep)).", "Remplacez par WPA2/WPA3 ; le matériel WEP est trop ancien.")) }
        if !wpa1.isEmpty { f.append(.init("wifi-wpa1", "WPA (TKIP)", .medium, "WPA/TKIP est obsolète : \(names(wpa1)).", "Passez à WPA2-AES ou WPA3.")) }

        if !mixed.isEmpty { f.append(.init("wifi-tkip", "WPA ou TKIP encore accepté", .medium, "Ces points d'accès proposent WPA2 mais acceptent aussi l'ancien WPA ou son chiffrement TKIP : \(names(mixed)).", "Dans la box, choisissez « WPA2 (AES) » ou « WPA2/WPA3 » plutôt que le mode mixte WPA/WPA2.")) }
        if !unknown.isEmpty { f.append(.init("wifi-unknown", "Sécurité non déterminée", .low, "Balises incomplètes : \(names(unknown)). Leur protection n'est pas connue.", "Refaites la capture plus près de ces points d'accès, sans limiter la taille des trames.")) }

        // Un même nom sur plusieurs bornes est banal (2,4 et 5 GHz, répéteurs). C'est une protection différente qui doit alerter.
        let bySSID = Dictionary(grouping: r.accessPoints.filter { !$0.ssid.isEmpty }, by: \.ssid)
        for (ssid, group) in bySSID.sorted(by: { $0.key < $1.key }) where group.count > 1 {
            let kinds = Set(group.map(\.security)).subtracting([AccessPoint.undetermined]), list = group.map { "\($0.bssid) (\($0.security))" }.joined(separator: ", ")
            if kinds.count > 1 {
                f.append(.init("wifi-twin-\(ssid)", "« \(ssid) » annoncé avec des protections différentes", kinds.contains("Ouvert") ? .high : .medium,
                    "\(group.count) points d'accès portent ce nom : \(list). C'est le signe d'un possible point d'accès pirate, ou d'une borne mal réglée.",
                    "Vérifiez que tous ces BSSID vous appartiennent et qu'ils ont le même réglage de sécurité."))
            } else {
                f.append(.init("wifi-multi-\(ssid)", "« \(ssid) » sur \(group.count) points d'accès", .info,
                    "\(list). Normal pour une box double bande ou un réseau maillé ; une imitation parfaite aurait le même aspect.", "Vérifiez que tous ces BSSID vous appartiennent."))
            }
        }
        if r.deauthFrames > 5 { f.append(.init("wifi-deauth", "Trames de désauthentification en rafale", .high, "\(r.deauthFrames) trames de deauth dans la capture : signature classique d'une attaque de déconnexion (brouillage / forçage de handshake).", "Activez la protection des trames de gestion (802.11w / PMF) sur vos points d'accès.")) }
        if let n = r.handshakes { f.append(.init("wifi-handshake", "Échange de clés WPA capturé", .medium, "\(n) échange(s) entre un client et sa borne, suffisant(s) pour essayer des mots de passe hors ligne.", "Sur vos réseaux : phrase de passe longue et aléatoire (≥ 20 caractères), ou WPA3-SAE qui résiste à l'attaque hors ligne.")) }
        else if r.eapolFrames > 0 { f.append(.init("wifi-eapol", "Trames d'authentification présentes", .low, "\(r.eapolFrames) trame(s) EAPOL, sans échange de clés complet : rien ne montre qu'une attaque hors ligne soit possible.", "—")) }
        if !hidden.isEmpty { f.append(.init("wifi-hidden", "SSID masqué(s)", .info, "\(hidden.count) réseau(x) à SSID caché. Le masquage n'est pas une sécurité : le nom fuit dès qu'un client s'y connecte.", "Ne comptez pas sur le masquage ; reposez-vous sur WPA2/WPA3.")) }
        let wpa3 = r.accessPoints.filter { $0.security.contains("WPA3") }
        if !wpa3.isEmpty { f.append(.init("wifi-wpa3", "WPA3 en service", .info, "\(wpa3.count) point(s) d'accès en WPA3-SAE : bonne résistance aux attaques hors ligne.", "—")) }
        if f.isEmpty {
            f.append(r.accessPoints.isEmpty
                ? .init("wifi-noap", "Aucun point d'accès dans la capture", .info, "Des trames Wi-Fi, mais aucune balise : la sécurité des réseaux n'a pas pu être contrôlée.", "Capturez plus longtemps, sur le canal du réseau.")
                : .init("wifi-ok", "Rien de notable", .info, "\(r.accessPoints.count) point(s) d'accès, aucun point faible parmi les contrôles effectués.", "—"))
        }
        return f
    }
    private static func names(_ aps: [AccessPoint]) -> String { aps.map { $0.ssid.isEmpty ? $0.bssid : $0.ssid }.joined(separator: ", ") }
}
