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
    func testGarbagePcapDoesNotCrash() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let n = Int.random(in: 0...80, using: &g)
            _ = try? CaptureAnalyzer.analyze([0xD4, 0xC3, 0xB2, 0xA1] + (0..<n).map { _ in UInt8.random(in: 0...255, using: &g) })
        }
    }
}
