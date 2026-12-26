@testable import CaptureAnalyzer
import Foundation
import XCTest

final class CaptureTests: XCTestCase {
    // MARK: Fichiers Flipper texte

    func testSubGhzFixedCodeIsFlaggedReplayable() throws {
        let sub = """
        Filetype: Flipper SubGhz Key File
        Version: 1
        Frequency: 433920000
        Preset: FuriHalSubGhzPresetOok650Async
        Protocol: Princeton
        Bit: 24
        Key: 00 00 00 00 00 12 34 56
        """
        let r = try CaptureAnalyzer.analyze(Array(sub.utf8), filename: "garage.sub")
        XCTAssertEqual(r.kind, .subghz)
        XCTAssertEqual(r.summary["Fréquence"], "433.920 MHz")
        XCTAssertTrue(r.findings.contains { $0.check == "subghz-fixed" && $0.severity == .high })
    }
    func testSubGhzRollingCodeIsOK() throws {
        let sub = "Filetype: Flipper SubGhz Key File\nFrequency: 433920000\nProtocol: KeeLoq\n"
        let r = try CaptureAnalyzer.analyze(Array(sub.utf8))
        XCTAssertTrue(r.findings.contains { $0.check == "subghz-rolling" && $0.severity == .info })
    }
    func testNfcDefaultKeysClonable() throws {
        let nfc = """
        Filetype: Flipper NFC device
        Version: 4
        Device type: Mifare Classic
        UID: A0 B1 C2 D3
        ATQA: 00 04
        SAK: 08
        Block 0: A0 B1 C2 D3 00 08 04 00 62 63 64 65 66 67 68 69
        Key A sector 0: FF FF FF FF FF FF
        """
        let r = try CaptureAnalyzer.analyze(Array(nfc.utf8), filename: "badge.nfc")
        XCTAssertEqual(r.kind, .nfc)
        XCTAssertTrue(r.findings.contains { $0.check == "nfc-default-keys" && $0.severity == .high })
        XCTAssertTrue(r.findings.contains { $0.check == "nfc-classic" })
        XCTAssertNotNil(r.summary["Note"]) // indice carte « magic »
    }
    func testRfidEm4100Clonable() throws {
        let rfid = "Filetype: Flipper RFID key\nVersion: 1\nKey type: EM4100\nData: 12 34 56 78 90\n"
        let r = try CaptureAnalyzer.analyze(Array(rfid.utf8), filename: "x.rfid")
        XCTAssertEqual(r.kind, .rfid)
        XCTAssertTrue(r.findings.contains { $0.check == "rfid-static" && $0.severity == .high })
    }
    func testUnknownFileThrows() {
        XCTAssertThrowsError(try CaptureAnalyzer.analyze(Array("bonjour".utf8), filename: "x.txt"))
    }

    // MARK: pcap Wi-Fi fabriqué (link-type 105 = 802.11 brut)

    private func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(v >> ($0 * 8) & 0xFF) } }
    private func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    private func record(_ payload: [UInt8]) -> [UInt8] { le32(0) + le32(0) + le32(UInt32(payload.count)) + le32(UInt32(payload.count)) + payload }
    private func pcap(_ frames: [[UInt8]], linktype: UInt32 = 105) -> [UInt8] {
        var out = [0xD4, 0xC3, 0xB2, 0xA1] as [UInt8]              // magic LE
        out += le16(2) + le16(4) + le32(0) + le32(0) + le32(65535) + le32(linktype)
        for fr in frames { out += record(fr) }
        return out
    }
    private func macHeader(subtype: UInt8, type: UInt8, bssid: [UInt8]) -> [UInt8] {
        let fc0 = (subtype << 4) | (type << 2)
        let bcast = [UInt8](repeating: 0xFF, count: 6)
        return [fc0, 0x00] + le16(0) + bcast + bssid + bssid + le16(0)   // fc, dur, addr1, addr2, addr3, seq
    }
    private func beacon(ssid: String, channel: UInt8, bssid: [UInt8], privacy: Bool, rsn: Bool = false, sae: Bool = false) -> [UInt8] {
        var f = macHeader(subtype: 8, type: 0, bssid: bssid)
        f += [UInt8](repeating: 0, count: 8)                           // timestamp
        f += le16(100)                                                 // beacon interval
        f += le16(privacy ? 0x0011 : 0x0001)                           // capabilities (bit4 = privacy)
        f += [0x00, UInt8(ssid.count)] + Array(ssid.utf8)              // tag SSID
        f += [0x03, 0x01, channel]                                     // tag DS channel
        if rsn {
            var rsnVal: [UInt8] = le16(1) + [0x00, 0x0F, 0xAC, 0x04] + le16(1) + [0x00, 0x0F, 0xAC, 0x04] + le16(1)
            rsnVal += sae ? [0x00, 0x0F, 0xAC, 0x08] : [0x00, 0x0F, 0xAC, 0x02]
            f += [0x30, UInt8(rsnVal.count)] + rsnVal
        }
        return f
    }

    func testWifiInventoryAndSecurity() throws {
        let data = pcap([
            beacon(ssid: "LabWPA3", channel: 6, bssid: [0, 0, 0, 0, 0, 1], privacy: true, rsn: true, sae: true),
            beacon(ssid: "OpenCafe", channel: 1, bssid: [0, 0, 0, 0, 0, 2], privacy: false),
            beacon(ssid: "OldWEP", channel: 11, bssid: [0, 0, 0, 0, 0, 3], privacy: true),
        ])
        let r = try CaptureAnalyzer.analyze(data, filename: "scan.pcap")
        XCTAssertEqual(r.kind, .wifi)
        XCTAssertEqual(r.accessPoints.count, 3)
        XCTAssertEqual(r.accessPoints.first { $0.ssid == "LabWPA3" }?.security, "WPA3")
        XCTAssertEqual(r.accessPoints.first { $0.ssid == "OpenCafe" }?.security, "Ouvert")
        XCTAssertEqual(r.accessPoints.first { $0.ssid == "OldWEP" }?.security, "WEP")
        XCTAssertEqual(r.accessPoints.first { $0.ssid == "LabWPA3" }?.channel, 6)
        XCTAssertTrue(r.findings.contains { $0.check == "wifi-open" })
        XCTAssertTrue(r.findings.contains { $0.check == "wifi-wep" })
    }
    func testWifiEvilTwinAndDeauth() throws {
        var frames = [
            beacon(ssid: "Corp", channel: 6, bssid: [0, 0, 0, 0, 0, 0x11], privacy: true, rsn: true),
            beacon(ssid: "Corp", channel: 6, bssid: [0, 0, 0, 0, 0, 0x22], privacy: false),   // même SSID, autre BSSID, non sécurisé
        ]
        for _ in 0..<8 { frames.append(macHeader(subtype: 12, type: 0, bssid: [0, 0, 0, 0, 0, 0x11])) } // deauth x8
        let r = try CaptureAnalyzer.analyze(pcap(frames), filename: "attack.pcap")
        XCTAssertEqual(r.deauthFrames, 8)
        XCTAssertTrue(r.findings.contains { $0.check.hasPrefix("wifi-twin") })
        XCTAssertTrue(r.findings.contains { $0.check == "wifi-deauth" && $0.severity == .high })
    }
    func testWifiEAPOLDetected() throws {
        // Trame de données contenant la signature LLC/SNAP EAPOL.
        var dataFrame = macHeader(subtype: 0, type: 2, bssid: [0, 0, 0, 0, 0, 0x11])
        dataFrame += [0xAA, 0xAA, 0x03, 0x00, 0x00, 0x00, 0x88, 0x8E, 0x01, 0x03]
        let r = try CaptureAnalyzer.analyze(pcap([
            beacon(ssid: "Lab", channel: 1, bssid: [0, 0, 0, 0, 0, 0x11], privacy: true, rsn: true),
            dataFrame,
        ]), filename: "hs.pcap")
        XCTAssertEqual(r.eapolFrames, 1)
        XCTAssertTrue(r.findings.contains { $0.check == "wifi-eapol" })
    }
    /// WPA et WPA2 annoncés ensemble : l'ancien chiffrement reste accepté.
    func testMixedModeIsNotReportedAsPlainWPA2() throws {
        let wpa: [UInt8] = [0xDD, 8, 0x00, 0x50, 0xF2, 0x01, 1, 0, 0x00, 0x50]
        let r = try CaptureAnalyzer.analyze(pcap([beacon(ssid: "Box", channel: 1, bssid: [0, 0, 0, 0, 0, 1], privacy: true, rsn: true) + wpa]))
        XCTAssertEqual(r.accessPoints.first?.security, "WPA/WPA2")
        XCTAssertTrue(r.findings.contains { $0.check == "wifi-tkip" }); XCTAssertFalse(r.findings.contains { $0.check == "wifi-ok" })
    }
    func testCutBeaconNeverMeansWEP() throws {
        let whole = beacon(ssid: "Labo", channel: 1, bssid: [0, 0, 0, 0, 0, 1], privacy: true, rsn: true)
        let cut = try CaptureAnalyzer.analyze(pcap([Array(whole.dropLast(12))]))
        XCTAssertEqual(cut.accessPoints.first?.security, AccessPoint.undetermined)
        XCTAssertFalse(cut.findings.contains { $0.check == "wifi-wep" || $0.check == "wifi-ok" })
        let both = try CaptureAnalyzer.analyze(pcap([whole, Array(whole.dropLast(12))]))
        XCTAssertEqual(both.accessPoints.first?.security, "WPA2", "une balise coupée n'efface pas une balise entière")
    }
    func testOtherCapturesAreNotDeclaredClean() throws {
        for (data, check) in [(pcap([[UInt8](repeating: 0, count: 60)], linktype: 1), "wifi-not80211"), (pcap([]), "wifi-empty"),
                              (pcap([macHeader(subtype: 4, type: 0, bssid: [0, 0, 0, 0, 0, 1])]), "wifi-noap")] {
            XCTAssertEqual(try CaptureAnalyzer.analyze(data).findings.map(\.check), [check])
        }
    }
    /// Une box double bande n'est pas un pirate.
    func testSameNameAndProtectionIsOrdinary() throws {
        let r = try CaptureAnalyzer.analyze(pcap([beacon(ssid: "Box", channel: 1, bssid: [0, 0, 0, 0, 0, 1], privacy: true, rsn: true), beacon(ssid: "Box", channel: 36, bssid: [0, 0, 0, 0, 0, 2], privacy: true, rsn: true)]))
        XCTAssertEqual(r.findings.map(\.check), ["wifi-multi-Box"]); XCTAssertEqual(r.findings.first?.severity, .info)
    }
    func testHandshakeNeedsBothSides() throws {
        let ap: [UInt8] = [2, 0, 0, 0, 0, 1], client: [UInt8] = [2, 0, 0, 0, 0, 2]
        func key(_ info: UInt16, from: [UInt8], to: [UInt8]) -> [UInt8] {
            [0x08, 0x00, 0, 0] + to + from + ap + [0, 0] + [0xAA, 0xAA, 3, 0, 0, 0, 0x88, 0x8E, 2, 3, 0, 95, 2, UInt8(info >> 8), UInt8(info & 0xFF)]
        }
        let one = key(0x008A, from: ap, to: client), two = key(0x010A, from: client, to: ap), four = key(0x030A, from: client, to: ap)
        let net = beacon(ssid: "Labo", channel: 1, bssid: ap, privacy: true, rsn: true)
        let full = try CaptureAnalyzer.analyze(pcap([net, one, two]))
        XCTAssertEqual(full.handshakes, 1); XCTAssertEqual(full.accessPoints.first?.hasHandshake, true)
        for frames in [[net, one], [net, two], [net, one, four]] {
            let r = try CaptureAnalyzer.analyze(pcap(frames))
            XCTAssertNil(r.handshakes); XCTAssertFalse(r.findings.contains { $0.check == "wifi-handshake" })
        }
    }
    func testDefaultKeysAreFoundInSectorTrailers() throws {
        func nfc(_ trailer: String) throws -> Set<String> {
            let t = "Filetype: Flipper NFC device\nVersion: 4\nDevice type: Mifare Classic\nUID: A0 B1 C2 D3\nMifare Classic type: 1K\nBlock 2: FF FF FF FF FF FF 00 00 00 00 FF FF FF FF FF FF\nBlock 3: \(trailer)\n"
            return Set(try CaptureAnalyzer.analyze(Array(t.utf8)).findings.map(\.check))
        }
        XCTAssertTrue(try nfc("FF FF FF FF FF FF FF 07 80 69 FF FF FF FF FF FF").contains("nfc-default-keys"))
        XCTAssertFalse(try nfc("12 34 56 78 9A BC FF 07 80 69 CB A9 87 65 43 21").contains("nfc-default-keys"), "un bloc de données n'est pas une clé")
        XCTAssertTrue(try nfc("?? ?? ?? ?? ?? ?? FF 07 80 69 ?? ?? ?? ?? ?? ??").contains("nfc-keys-unread"))
    }
    func testProtocolNamesAsWrittenByTheFlipper() throws {
        for (name, check) in [("Nice FLO", "subghz-fixed"), ("CAME TWEE", "subghz-fixed"), ("Security+ 2.0", "subghz-rolling"), ("Star Line", "subghz-rolling"), ("RAW", "subghz-raw"), ("Inventé", "subghz-unknown")] {
            let r = try CaptureAnalyzer.analyze(Array("Filetype: Flipper SubGhz Key File\nFrequency: 433920000\nProtocol: \(name)\n".utf8))
            XCTAssertEqual(r.findings.map(\.check), [check], name)
        }
    }
    func testGarbagePcapDoesNotCrash() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let n = Int.random(in: 0...80, using: &g)
            let noise = (0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }
            _ = try? CaptureAnalyzer.analyze([0xD4, 0xC3, 0xB2, 0xA1] + noise)
            _ = try? CaptureAnalyzer.analyze([0x0A, 0x0D, 0x0D, 0x0A, 28, 0, 0, 0, 0x4D, 0x3C, 0x2B, 0x1A] + noise)
            // Balises et trames d'authentification au contenu quelconque.
            _ = try? CaptureAnalyzer.analyze(pcap([macHeader(subtype: 8, type: 0, bssid: [0, 0, 0, 0, 0, 1]) + noise,
                                                   macHeader(subtype: 0, type: 2, bssid: [0, 0, 0, 0, 0, 1]) + [0xAA, 0xAA, 3, 0, 0, 0, 0x88, 0x8E] + noise]))
        }
    }
}
