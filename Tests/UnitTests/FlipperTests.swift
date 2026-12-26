@testable import BluetoothAnalyzer
import Foundation
import XCTest

final class FlipperTests: XCTestCase {
    func testVarintRoundTrip() {
        for v in [UInt64(0), 1, 127, 128, 300, 16384, 0xFFFF_FFFF, .max] {
            var r = FlipperRPC.Reader(FlipperRPC.varint(v))
            XCTAssertEqual(r.varint(), v)
        }
    }
    func testDeviceInfoRequestBytes() {
        // Préfixe de longueur + content field 32 (device_info_request), message interne vide, sans command_id.
        XCTAssertEqual(FlipperRPC.request(.deviceInfoRequest, commandID: 0), [0x03, 0x82, 0x02, 0x00])
        // field 32 wire 2 → (32<<3)|2 = 258 → varint 0x82 0x02 ; longueur interne 0x00 ; total 3 octets.
    }
    func testPingAndStorageRequestsWithCommandID() {
        let ping = FlipperRPC.ping(7)
        // préfixe longueur 4 ; command_id=7 (0x08,0x07) ; content field 5 wire2 (0x2A) ; longueur interne 0.
        XCTAssertEqual(ping, [0x04, 0x08, 0x07, 0x2A, 0x00])
        // Et on doit pouvoir le relire : on saute le préfixe puis on parse.
        var r = FlipperRPC.Reader(ping); _ = r.varint()
        let m = FlipperRPC.parse(Array(ping.dropFirst()))!
        XCTAssertEqual(m.commandID, 7)
    }
    func testStorageInfoCarriesPath() {
        let bytes = FlipperRPC.storageInfo(0, path: "/ext")
        let m = FlipperRPC.parse(Array(bytes.dropFirst()))!
        XCTAssertEqual(m.contentField, 28)
        // L'inner contient le chemin en field 1.
        XCTAssertTrue(m.contentBytes.contains(where: { $0 == 0x2F })) // '/'
    }

    /// Fabrique un PB.Main de réponse device_info (field 33) avec clé/valeur et has_next.
    private func deviceInfoResponse(_ key: String, _ value: String, hasNext: Bool) -> [UInt8] {
        let inner = FlipperRPC.string(1, key) + FlipperRPC.string(2, value)
        var main = FlipperRPC.tag(2, 0) + FlipperRPC.varint(0)            // status OK
        if hasNext { main += FlipperRPC.tag(3, 0) + FlipperRPC.varint(1) } // has_next
        main += FlipperRPC.lengthDelimited(33, inner)                      // content device_info_response
        return FlipperRPC.varint(UInt64(main.count)) + main
    }

    func testDecodeStreamedDeviceInfo() {
        // Deux réponses arrivant en un seul paquet, puis une dernière coupée en deux morceaux.
        var dec = FlipperFrameDecoder()
        let a = deviceInfoResponse("firmware_version", "1.3.4 momentum", hasNext: true)
        let b = deviceInfoResponse("hardware_model", "F7", hasNext: true)
        let c = deviceInfoResponse("radio_stack", "2", hasNext: false)
        var msgs = dec.feed(a + b)
        XCTAssertEqual(msgs.count, 2)
        msgs += dec.feed(Array(c.prefix(3)))
        XCTAssertEqual(msgs.count, 2, "message incomplet : rien de plus pour l'instant")
        msgs += dec.feed(Array(c.dropFirst(3)))
        XCTAssertEqual(msgs.count, 3)
        XCTAssertTrue(msgs.allSatisfy(\.isOK))
        XCTAssertFalse(msgs.last!.hasNext)
        let kvs = msgs.map { FlipperRPC.keyValue($0.contentBytes)! }
        XCTAssertEqual(kvs.first?.0, "firmware_version")
        var report = FlipperReport()
        report.info = kvs
        XCTAssertEqual(report.firmware, "1.3.4 momentum")
        XCTAssertEqual(report.customFirmware, "Momentum")
        XCTAssertEqual(report.hardwareModel, "F7")
    }

    func testStorageInfoResponseDecoding() {
        let inner = FlipperRPC.tag(1, 0) + FlipperRPC.varint(1024) + FlipperRPC.tag(2, 0) + FlipperRPC.varint(512)
        let (total, free) = FlipperRPC.storage(inner)!
        XCTAssertEqual(total, 1024); XCTAssertEqual(free, 512)
    }
    /// Régression : une longueur démesurée, envoyée par un faux Flipper, arrêtait l'app.
    func testHostileLengthsAreRefused() {
        let huge: [UInt8] = [UInt8](repeating: 0xFF, count: 9) + [0x01]          // 2^64 − 1
        var a = FlipperFrameDecoder()
        XCTAssertTrue(a.feed(huge).isEmpty); XCTAssertTrue(a.isCorrupted)
        XCTAssertTrue(a.feed(deviceInfoResponse("a", "b", hasNext: false)).isEmpty, "un flux corrompu n'est plus décodé")
        var b = FlipperFrameDecoder()
        XCTAssertTrue(b.feed(FlipperRPC.varint(5_000_000_000)).isEmpty); XCTAssertTrue(b.isCorrupted, "aucune attente de 5 Go")
        var c = FlipperFrameDecoder()
        XCTAssertTrue(c.feed([UInt8](repeating: 0xFF, count: 40)).isEmpty); XCTAssertTrue(c.isCorrupted, "longueur sans fin")
        // Longueurs hostiles à l'intérieur d'un message de taille correcte.
        for field in [1, 2, 4] {
            let inner = FlipperRPC.tag(field, 2) + huge
            XCTAssertTrue(FlipperRPC.files(inner).isEmpty); XCTAssertTrue(FlipperRPC.readChunk(inner).isEmpty)
            XCTAssertNil(FlipperRPC.keyValue(inner)); XCTAssertNil(FlipperRPC.storage(inner)); XCTAssertNil(FlipperRPC.parse(inner))
        }
        XCTAssertEqual(FlipperRPC.file(FlipperRPC.string(2, "x") + FlipperRPC.tag(3, 0) + huge)?.size, .max)
    }
    private func read(_ data: [UInt8], hasNext: Bool = false, status: Int = 0) -> FlipperRPC.Message {
        var m = FlipperRPC.Message()
        m.status = status; m.hasNext = hasNext; m.contentField = 10
        m.contentBytes = FlipperRPC.lengthDelimited(1, FlipperRPC.lengthDelimited(4, data))
        return m
    }
    /// Régression : un transfert coupé livrait un fichier tronqué comme s'il était complet.
    func testIncompleteFileIsRefused() {
        var t = FlipperTransfer(.read(expected: 6))
        XCTAssertEqual(t.receive(read([1, 2, 3], hasNext: true)), .more)
        XCTAssertEqual(t.progress, 0.5)
        guard case .failed(let why) = t.receive(read([4])) else { return XCTFail("tronqué") }
        XCTAssertTrue(why.contains("4 octet(s) reçu(s) sur 6"), why)
        var ok = FlipperTransfer(.read(expected: 4))
        XCTAssertEqual(ok.receive(read([1, 2], hasNext: true)), .more)
        XCTAssertEqual(ok.receive(read([3, 4])), .done); XCTAssertEqual(ok.bytes, [1, 2, 3, 4])
        var empty = FlipperTransfer(.read(expected: 0))
        XCTAssertEqual(empty.receive(read([])), .done); XCTAssertNil(empty.progress)
        var unknown = FlipperTransfer(.read(expected: nil))
        XCTAssertEqual(unknown.receive(read([1])), .done)
    }
    /// Régression : une erreur du Flipper donnait un dossier vide.
    func testDeviceErrorIsReported() {
        var l = FlipperTransfer(.list), m = FlipperRPC.Message()
        m.status = 5
        XCTAssertEqual(l.receive(m), .failed("Carte SD absente ou non prête."))
        var f = FlipperTransfer(.read(expected: 3))
        guard case .failed = f.receive(read([1, 2, 3], status: 7)) else { return XCTFail() }
        XCTAssertTrue(FlipperTransfer.describe(99).contains("99"))
        XCTAssertNil(FlipperTransfer.refusal(expected: 1000)); XCTAssertNil(FlipperTransfer.refusal(expected: nil))
        XCTAssertNotNil(FlipperTransfer.refusal(expected: .max))
    }
    func testGarbageDoesNotCrashDecoder() {
        var dec = FlipperFrameDecoder()
        var g = SystemRandomNumberGenerator()
        for _ in 0..<3000 { _ = dec.feed((0..<Int.random(in: 0...40, using: &g)).map { _ in UInt8.random(in: 0...255, using: &g) }) }
    }

    func testStorageListAndReadRequests() {
        let list = FlipperRPC.storageList(1, path: "/ext/nfc")
        let mList = FlipperRPC.parse(Array(list.dropFirst()))!
        XCTAssertEqual(mList.contentField, 7)
        let read = FlipperRPC.storageRead(2, path: "/ext/nfc/a.nfc")
        XCTAssertEqual(FlipperRPC.parse(Array(read.dropFirst()))!.contentField, 9)
    }
    func testParseListResponseFiles() {
        // Deux File en field 1 : un dossier "subghz", un fichier "a.nfc" de 120 octets.
        func fileSub(dir: Bool, name: String, size: Int) -> [UInt8] {
            var b: [UInt8] = FlipperRPC.tag(1, 0) + FlipperRPC.varint(dir ? 1 : 0)
            b += FlipperRPC.string(2, name)
            b += FlipperRPC.tag(3, 0) + FlipperRPC.varint(UInt64(size))
            return b
        }
        let inner = FlipperRPC.lengthDelimited(1, fileSub(dir: true, name: "subghz", size: 0))
            + FlipperRPC.lengthDelimited(1, fileSub(dir: false, name: "a.nfc", size: 120))
        let files = FlipperRPC.files(inner)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files[0], .init(name: "subghz", isDir: true, size: 0))
        XCTAssertEqual(files[1], .init(name: "a.nfc", isDir: false, size: 120))
    }
    func testParseReadResponseChunk() {
        let payload: [UInt8] = [0x10, 0x20, 0x30, 0x40]
        let fileMsg = FlipperRPC.lengthDelimited(4, payload)        // File.data = field 4
        let inner = FlipperRPC.lengthDelimited(1, fileMsg)          // ReadResponse.file = field 1
        XCTAssertEqual(FlipperRPC.readChunk(inner), payload)
    }
}
