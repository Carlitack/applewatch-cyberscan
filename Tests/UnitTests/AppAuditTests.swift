@testable import AppAudit
import Foundation
import XCTest

final class AppAuditTests: XCTestCase {
    // MARK: Fabrication d'un Mach-O arm64 minimal mais réaliste

    private func le32(_ v: UInt32) -> [UInt8] { [0, 8, 16, 24].map { UInt8(v >> $0 & 0xFF) } }
    private func cmd(_ id: UInt32, _ payload: [UInt8]) -> [UInt8] {
        var total = 8 + payload.count
        while total % 8 != 0 { total += 1 }          // la taille déclarée inclut le remplissage
        var body = le32(id) + le32(UInt32(total)) + payload
        while body.count < total { body.append(0) }
        return body
    }
    /// pie/canary/arc/encrypted/signed/instrumented réglables. Table des chaînes jointe après les commandes.
    private func macho(pie: Bool = true, canary: Bool = true, arc: Bool = true, encrypted: Bool = false,
                       signed: Bool = true, dylibs: [String] = ["/usr/lib/libSystem.B.dylib"], arch: UInt32 = 0x0100_000C, symbols: [String] = [], entitlements: String? = nil) -> [UInt8] {
        var strings = "\0" + symbols.map { $0 + "\0" }.joined()
        if canary { strings += "___stack_chk_fail\0" }
        if arc { strings += "_objc_release\0" }
        let strtab = Array(strings.utf8)
        // Signature réduite à ses droits, placée en fin de fichier.
        let xml = Array((entitlements ?? "").utf8)
        let blob = entitlements == nil ? [] : be(0xFADE_0CC0, 4) + be(UInt64(28 + xml.count), 4) + be(1, 4) + be(5, 4) + be(20, 4) + be(0xFADE_7171, 4) + be(UInt64(8 + xml.count), 4) + xml
        var cmds: [UInt8] = []
        var n = 0
        for d in dylibs { cmds += cmd(0xC, le32(24) + le32(0) + le32(0) + le32(0) + Array(d.utf8) + [0]); n += 1 }
        if encrypted { cmds += cmd(0x2C, le32(0) + le32(0) + le32(1)); n += 1 } // cryptid=1
        if signed {
            let end = 32 + cmds.count + 16 + 24 + strtab.count
            cmds += cmd(0x1D, le32(blob.isEmpty ? 0 : UInt32(end)) + le32(UInt32(blob.count))); n += 1
        }
        // symtab : la table des chaînes est placée juste après l'en-tête (32) + les commandes.
        let header = 32
        let symtabSize = 24
        let stroff = header + cmds.count + symtabSize
        cmds += cmd(0x2, le32(0) + le32(0) + le32(UInt32(stroff)) + le32(UInt32(strtab.count))); n += 1
        let flags: UInt32 = pie ? 0x20_0000 : 0
        // En-tête 64 bits stocké petit-boutiste (octets CF FA ED FE), comme sur un appareil arm64.
        var out: [UInt8] = le32(0xFEED_FACF)   // magic
        out += le32(arch)                      // cputype
        out += le32(0)                         // cpusubtype
        out += le32(2)                         // filetype = MH_EXECUTE
        out += le32(UInt32(n))                 // ncmds
        out += le32(UInt32(cmds.count))        // sizeofcmds
        out += le32(flags)                     // flags
        out += le32(0)                         // reserved
        out += cmds + strtab + blob
        return out
    }

    func testMachOProtections() {
        let m = MachO.images(macho()).first
        XCTAssertEqual(m?.architecture, "arm64")
        XCTAssertEqual(m?.isPIE, true); XCTAssertEqual(m?.hasStackProtection, true); XCTAssertEqual(m?.usesARC, true)
        XCTAssertEqual(m?.isCodeSigned, true); XCTAssertEqual(m?.isEncrypted, false)
        XCTAssertEqual(m?.linkedDylibs, ["/usr/lib/libSystem.B.dylib"])
        let weak = MachO.images(macho(pie: false, canary: false, arc: false, encrypted: true, signed: false)).first
        XCTAssertEqual(weak?.isPIE, false); XCTAssertEqual(weak?.hasStackProtection, false)
        XCTAssertEqual(weak?.usesARC, false); XCTAssertEqual(weak?.isEncrypted, true); XCTAssertEqual(weak?.isCodeSigned, false)
    }
    private func be(_ v: UInt64, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8(truncatingIfNeeded: v >> (UInt64($0) * 8)) } }
    /// Binaire universel 64 bits : ses champs sont gros-boutistes, contrairement aux tranches.
    private func fat64(_ slice: [UInt8], offset: UInt64? = nil, size: UInt64? = nil) -> [UInt8] {
        let start = 8 + 32
        return be(0xCAFE_BABF, 4) + be(1, 4) + be(0x0100_000C, 4) + be(0, 4) + be(offset ?? UInt64(start), 8) + be(size ?? UInt64(slice.count), 8) + be(0, 8) + slice
    }
    func testUniversal64BinaryIsRead() {
        XCTAssertEqual(MachO.images(fat64(macho())).first?.architecture, "arm64")
    }
    /// Régression : ces deux fichiers arrêtaient l'app.
    func testHostileFilesAreRefused() {
        for v in [UInt64.max, UInt64(Int.max), UInt64(Int.max) - 10] {
            XCTAssertTrue(MachO.images(fat64(macho(), offset: v)).isEmpty)
            XCTAssertTrue(MachO.images(fat64(macho(), size: v)).isEmpty)
            XCTAssertTrue(MachO.images(fat64(macho(), offset: v, size: v)).isEmpty)
        }
        XCTAssertNil(IPA.provisioningPlist(Data("</plist> <plist".utf8)))
        XCTAssertNil(IPA.provisioningPlist(Data("<plist".utf8)))
        let ok = "</plist><plist version=\"1.0\"><dict><key>a</key><string>b</string></dict></plist>xx"
        XCTAssertEqual(IPA.provisioningPlist(Data(ok.utf8))?["a"] as? String, "b")
    }
    func testDetectsEmbeddedInstrumentation() {
        let m = MachO.images(macho(dylibs: ["/usr/lib/libSystem.B.dylib", "@rpath/FridaGadget.dylib"])).first
        XCTAssertEqual(m?.instrumentation, ["frida"])
    }
    func testGarbageIsNotAMachO() {
        XCTAssertTrue(MachO.images([]).isEmpty)
        XCTAssertTrue(MachO.images([0xFE, 0xED, 0xFA]).isEmpty)
        var g = SystemRandomNumberGenerator()
        for _ in 0..<5000 { _ = MachO.images((0..<Int.random(in: 0...200, using: &g)).map { _ in UInt8.random(in: 0...255, using: &g) }) }
        // Un faux fat pointant hors limites ne doit pas planter.
        _ = MachO.images([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 1] + [UInt8](repeating: 0xFF, count: 40))
    }

    // MARK: .ipa fabriqué (entrées « stored », donc sans décompression)

    private func storedZip(_ files: [(String, [UInt8])]) -> [UInt8] {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(v >> ($0 * 8) & 0xFF) } }
        var local: [UInt8] = [], central: [UInt8] = [], offsets: [Int] = []
        for (name, data) in files {
            offsets.append(local.count)
            let n = Array(name.utf8)
            local += [0x50, 0x4B, 0x03, 0x04] + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(data.count) + le32(data.count) + le16(n.count) + le16(0) + n + data
        }
        for (i, (name, data)) in files.enumerated() {
            let n = Array(name.utf8)
            central += [0x50, 0x4B, 0x01, 0x02] + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(data.count) + le32(data.count) + le16(n.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(offsets[i]) + n
        }
        let cdStart = local.count
        let eocd = [0x50, 0x4B, 0x05, 0x06] + le16(0) + le16(0) + le16(files.count) + le16(files.count) + le32(central.count) + le32(cdStart) + le16(0)
        return local + central + eocd
    }
    private func plist(_ d: [String: Any]) -> [UInt8] { Array(try! PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0)) }

    func testAnalyzeIPAEndToEnd() throws {
        let info: [String: Any] = [
            "CFBundleExecutable": "Demo", "CFBundleIdentifier": "com.test.demo", "CFBundleName": "Demo",
            "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "MinimumOSVersion": "18.0",
            "NSAppTransportSecurity": ["NSAllowsArbitraryLoads": true],
            "CFBundleURLTypes": [["CFBundleURLSchemes": ["demo"]]],
            "UIFileSharingEnabled": true, "NSCameraUsageDescription": "",
        ]
        let ipa = storedZip([
            ("Payload/Demo.app/Info.plist", plist(info)),
            ("Payload/Demo.app/Demo", macho(pie: false, canary: false)),
            ("Payload/Demo.app/PlugIns/W.appex/W", [0]),
        ])
        let r = try AppAnalyzer.analyze(ipa)
        XCTAssertEqual(r.bundleID, "com.test.demo"); XCTAssertEqual(r.architectures, ["arm64"])
        let checks = Set(r.findings.map(\.check))
        for expected in ["ats", "pie", "canary", "url-scheme", "file-sharing", "perm-empty", "fairplay"] {
            XCTAssertTrue(checks.contains(expected), "manque \(expected) dans \(checks.sorted())")
        }
        XCTAssertEqual(r.findings.first?.severity, .high, "les plus graves d'abord")
        XCTAssertTrue(r.findings.allSatisfy { !$0.masvs.isEmpty })
        XCTAssertEqual(r.urlSchemes, ["demo"])
    }
    func testCleanAppHasNoHighFindings() throws {
        let info: [String: Any] = ["CFBundleExecutable": "Clean", "CFBundleIdentifier": "com.test.clean", "CFBundleShortVersionString": "2", "CFBundleVersion": "2"]
        let ipa = storedZip([("Payload/Clean.app/Info.plist", plist(info)), ("Payload/Clean.app/Clean", macho())])
        let r = try AppAnalyzer.analyze(ipa)
        XCTAssertFalse(r.findings.contains { $0.severity >= .high }, "app saine : \(r.findings.map(\.check))")
        XCTAssertTrue(r.isPIE && r.hasStackProtection && r.usesARC)
    }
    private func checks(_ info: [String: Any], _ binary: [UInt8], profile: String? = nil) throws -> [String: AppFinding] {
        var files = [("Payload/A.app/Info.plist", plist(["CFBundleExecutable": "A"].merging(info) { a, _ in a })), ("Payload/A.app/A", binary)]
        if let profile { files.append(("Payload/A.app/embedded.mobileprovision", Array(profile.utf8))) }
        return Dictionary(uniqueKeysWithValues: try AppAnalyzer.analyze(storedZip(files)).findings.map { ($0.check, $0) })
    }
    /// iOS 10 et suivants ignorent la clé globale en présence d'une clé plus précise.
    func testTransportSecurityFollowsAppleRules() throws {
        func ats(_ d: [String: Any]) throws -> Set<String> { Set(try checks(["NSAppTransportSecurity": d], macho()).keys.filter { $0.hasPrefix("ats") }) }
        XCTAssertEqual(try ats(["NSAllowsArbitraryLoads": true]), ["ats"])
        XCTAssertEqual(try ats(["NSAllowsArbitraryLoads": true, "NSAllowsLocalNetworking": true]), ["ats-ignored"])
        XCTAssertEqual(try ats(["NSAllowsArbitraryLoads": true, "NSAllowsArbitraryLoadsInWebContent": true]), ["ats-ignored", "ats-partial"])
        XCTAssertEqual(try ats(["NSAllowsArbitraryLoads": true, "NSExceptionDomains": ["x.fr": ["NSExceptionAllowsInsecureHTTPLoads": true]]]), ["ats", "ats-domain"])
        XCTAssertEqual(try ats([:]), [])
    }
    /// Les droits signés dans le binaire l'emportent sur ceux que le profil autorise.
    func testSignedEntitlementsPrevail() throws {
        func rights(_ v: String) -> String { "<plist version=\"1.0\"><dict><key>get-task-allow</key><\(v)/></dict></plist>" }
        let profile = "<plist version=\"1.0\"><dict><key>Entitlements</key><dict><key>get-task-allow</key><true/></dict></dict></plist>"
        XCTAssertNil(try checks([:], macho(entitlements: rights("false")), profile: profile)["debuggable"])
        XCTAssertTrue(try XCTUnwrap(checks([:], macho(entitlements: rights("true")))["debuggable"]).detail.contains("signé dans le binaire"))
        XCTAssertTrue(try XCTUnwrap(checks([:], macho(), profile: profile)["debuggable"]).detail.contains("n'ont pas pu être lus"))
    }
    func testSymbolNamesAreComparedWhole() {
        XCTAssertEqual(MachO.images(macho(symbols: ["_systemFontOfSize"])).first?.hasGetenvOrSystem, false)
        XCTAssertEqual(MachO.images(macho(symbols: ["_system"])).first?.hasGetenvOrSystem, true)
    }
    func testUnreadableExecutableIsReported() throws {
        XCTAssertNotNil(try checks([:], [1, 2, 3, 4])["macho"])
    }
    func testRejectsNonArchive() {
        XCTAssertThrowsError(try AppAnalyzer.analyze([1, 2, 3, 4]))
    }
    func testProvisioningPlistExtraction() {
        let xml = "garbage\u{01}\u{02}<plist version=\"1.0\"><dict><key>Name</key><string>Lab</string></dict></plist>trailing"
        let p = IPA.provisioningPlist(Data(xml.utf8))
        XCTAssertEqual(p?["Name"] as? String, "Lab")
    }
}
