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
        var aps: [String: AccessPoint] = [:]
        let frames = Pcap.frames(data)
        r.packets = frames.count
        for f in frames {
            guard let slice = Pcap.dot11(f) else { continue }
            let b = Array(slice)
            guard let fc0 = b.first else { continue }
            let type = (fc0 >> 2) & 0x3, subtype = (fc0 >> 4) & 0xF
            if type == 0, subtype == 8 || subtype == 5 { ingestBeacon(b, into: &aps) }           // beacon / probe response
            else if type == 0, subtype == 12 { r.deauthFrames += 1 }                              // deauth
            else if type == 2 { if containsEAPOL(b) { r.eapolFrames += 1; markHandshake(b, in: &aps) } }
        }
        r.accessPoints = aps.values.sorted { $0.beacons > $1.beacons }
        r.findings = wifiFindings(r)
        return r
    }

    private static func mac(_ b: [UInt8], _ o: Int) -> String {
        guard o + 6 <= b.count else { return "??" }
        return (o..<o + 6).map { String(format: "%02X", b[$0]) }.joined(separator: ":")
    }
    private static func ingestBeacon(_ b: [UInt8], into aps: inout [String: AccessPoint]) {
        guard b.count >= 36 else { return }
        let bssid = mac(b, 16)                                   // addr3
        var ap = aps[bssid] ?? AccessPoint(bssid: bssid, ssid: "", security: "Ouvert")
        ap.beacons += 1
        let cap = UInt16(b[34]) | UInt16(b[35]) << 8
        let privacy = cap & 0x10 != 0
        var i = 36, rsn = false, wpa = false, sae = false, psk = false
        while i + 2 <= b.count {
            let tag = Int(b[i]), len = Int(b[i + 1]); let start = i + 2
            guard start + len <= b.count else { break }
            let val = Array(b[start..<start + len])
            switch tag {
            case 0: if let s = String(bytes: val, encoding: .utf8), !s.isEmpty, !val.allSatisfy({ $0 == 0 }) { ap.ssid = s }
            case 3: if let c = val.first { ap.channel = Int(c) }
            case 48: rsn = true; if contains(val, [0x00, 0x0F, 0xAC, 0x08]) { sae = true }; if contains(val, [0x00, 0x0F, 0xAC, 0x02]) { psk = true }  // RSN : AKM SAE=WPA3, PSK=WPA2
            case 221: if val.count >= 4, Array(val[0..<4]) == [0x00, 0x50, 0xF2, 0x01] { wpa = true }  // Microsoft WPA
            default: break
            }
            i = start + len
        }
        ap.security = (sae && psk) ? "WPA2/WPA3" : sae ? "WPA3" : rsn ? "WPA2" : wpa ? "WPA" : privacy ? "WEP" : "Ouvert"
        aps[bssid] = ap
    }
    private static func markHandshake(_ b: [UInt8], in aps: inout [String: AccessPoint]) {
        for o in [10, 16] { let m = mac(b, o); if aps[m] != nil { aps[m]!.hasHandshake = true } }
    }
    private static func containsEAPOL(_ b: [UInt8]) -> Bool { contains(b, [0xAA, 0xAA, 0x03, 0x00, 0x00, 0x00, 0x88, 0x8E]) }
    private static func contains(_ h: [UInt8], _ n: [UInt8]) -> Bool {
        guard h.count >= n.count else { return false }
        for i in 0...(h.count - n.count) where Array(h[i..<i + n.count]) == n { return true }
        return false
    }

    private static func wifiFindings(_ r: CaptureReport) -> [CaptureFinding] {
        var f: [CaptureFinding] = []
        let open = r.accessPoints.filter { $0.security == "Ouvert" }
        let wep = r.accessPoints.filter { $0.security == "WEP" }
        let wpa1 = r.accessPoints.filter { $0.security == "WPA" }
        let hidden = r.accessPoints.filter { $0.ssid.isEmpty }
        if !open.isEmpty { f.append(.init("wifi-open", "Réseau(x) ouvert(s)", .high, "Sans chiffrement : \(names(open)). Tout le trafic est lisible en clair.", "Activez WPA2/WPA3 avec une phrase de passe robuste.")) }
        if !wep.isEmpty { f.append(.init("wifi-wep", "WEP (cassé)", .high, "WEP se casse en minutes : \(names(wep)).", "Remplacez par WPA2/WPA3 ; le matériel WEP est trop ancien.")) }
        if !wpa1.isEmpty { f.append(.init("wifi-wpa1", "WPA (TKIP)", .medium, "WPA/TKIP est obsolète : \(names(wpa1)).", "Passez à WPA2-AES ou WPA3.")) }

        // Evil-twin : un même SSID annoncé par plusieurs BSSID.
        let bySSID = Dictionary(grouping: r.accessPoints.filter { !$0.ssid.isEmpty }, by: \.ssid)
        let twins = bySSID.filter { $0.value.count > 1 }
        for (ssid, group) in twins where Set(group.map(\.security)).count > 1 || group.count >= 2 {
            f.append(.init("wifi-twin-\(ssid)", "SSID dupliqué « \(ssid) »", group.count >= 3 ? .high : .medium,
                "\(group.count) points d'accès annoncent « \(ssid) » (\(group.map(\.bssid).joined(separator: ", "))). Possible point d'accès pirate (evil-twin), ou simple réseau maillé.",
                "Vérifiez que tous ces BSSID vous appartiennent. Un intrus peut imiter votre SSID pour capter des connexions."))
        }
        if r.deauthFrames > 5 { f.append(.init("wifi-deauth", "Trames de désauthentification en rafale", .high, "\(r.deauthFrames) trames de deauth dans la capture : signature classique d'une attaque de déconnexion (brouillage / forçage de handshake).", "Activez la protection des trames de gestion (802.11w / PMF) sur vos points d'accès.")) }
        if r.eapolFrames > 0 { f.append(.init("wifi-eapol", "Handshake WPA capturé", .medium, "\(r.eapolFrames) trame(s) EAPOL présentes : un handshake a été enregistré et peut être attaqué hors ligne.", "Sur vos réseaux : phrase de passe longue et aléatoire (≥ 20 caractères), ou WPA3-SAE qui résiste à l'attaque hors ligne.")) }
        if !hidden.isEmpty { f.append(.init("wifi-hidden", "SSID masqué(s)", .info, "\(hidden.count) réseau(x) à SSID caché. Le masquage n'est pas une sécurité : le nom fuit dès qu'un client s'y connecte.", "Ne comptez pas sur le masquage ; reposez-vous sur WPA2/WPA3.")) }
        let wpa3 = r.accessPoints.filter { $0.security.contains("WPA3") }
        if !wpa3.isEmpty, open.isEmpty, wep.isEmpty { f.append(.init("wifi-wpa3", "WPA3 en service", .info, "\(wpa3.count) point(s) d'accès en WPA3-SAE : bonne résistance aux attaques hors ligne.", "—")) }
        if f.isEmpty { f.append(.init("wifi-ok", "Rien de notable", .info, "\(r.accessPoints.count) point(s) d'accès, aucun point faible parmi les contrôles effectués.", "—")) }
        return f
    }
    private static func names(_ aps: [AccessPoint]) -> String { aps.map { $0.ssid.isEmpty ? $0.bssid : $0.ssid }.joined(separator: ", ") }
}
