@testable import CyberCore
import Foundation
import XCTest

/// L'envoi vers GitHub : jamais vers un dépôt public, jamais d'écrasement.
final class PrivateDropTests: XCTestCase {
    private actor Fake: HTTPClient {
        let answer: @Sendable (HTTPRequest) throws -> Data
        private(set) var asked: [HTTPRequest] = []
        init(_ a: @escaping @Sendable (HTTPRequest) throws -> Data) { answer = a }
        func get(_ r: HTTPRequest) async throws -> Data { asked.append(r); return try answer(r) }
    }
    private func drop(_ f: Fake) throws -> PrivateDrop { try PrivateDrop(repository: "moi/scans", key: " cle_123 ", http: f) }

    func testRepositoryNames() {
        for s in ["moi/scans", " https://github.com/moi/scans/ ", "github.com/moi/scans.git", "https://www.github.com/moi/scans/tree/main"] { XCTAssertEqual(PrivateDrop.clean(s), "moi/scans", s) }
        for s in ["", "moi", "moi/..", "moi/sc ans", "moi/scans?x=1", "é/scans"] { XCTAssertNil(PrivateDrop.clean(s), s) }
        let f = Fake { _ in Data() }
        XCTAssertThrowsError(try PrivateDrop(repository: "moi/scans", key: "a\r\nHost: autre", http: f)); XCTAssertThrowsError(try PrivateDrop(repository: "moi/scans", key: " ", http: f))
    }
    func testPublicRepositoryIsRefused() async throws {
        try await drop(Fake { _ in Data(#"{"private":true,"name":"scans"}"#.utf8) }).checkPrivate()
        for bad in [#"{"private":false}"#, "{}", "erreur"] {
            do { try await drop(Fake { _ in Data(bad.utf8) }).checkPrivate(); XCTFail(bad) } catch is CyberError {}
        }
    }
    func testFileArrivesWhole() async throws {
        let f = Fake { _ in Data() }, file = Data((0..<1000).map { UInt8($0 % 251) })
        try await drop(f).put(file, at: "scans/a.ply")
        let asked = await f.asked, r = try XCTUnwrap(asked.first)
        XCTAssertEqual(asked.count, 1); XCTAssertEqual(r.method, "PUT"); XCTAssertEqual(r.url.absoluteString, "https://api.github.com/repos/moi/scans/contents/scans/a.ply")
        XCTAssertEqual(r.headers["Authorization"], "Bearer cle_123")
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(r.body))
        XCTAssertEqual(body["content"].flatMap { Data(base64Encoded: $0) }, file); XCTAssertNil(body["sha"], "sans « sha », GitHub n'écrase rien")
        do { try await drop(f).put(file, at: "scans/../a"); XCTFail() } catch CyberError.invalidInput {}
    }
    func testAFileAlreadyThereIsFine() async throws {
        let there = Fake { r in if r.method == "PUT" { throw CyberError.http(status: 422, host: "api.github.com") }; return Data() }
        try await drop(there).put(Data([1]), at: "scans/a.ply")
        let wrong = Fake { r in throw r.method == "PUT" ? CyberError.http(status: 422, host: "api.github.com") : CyberError.notFound("api.github.com") }
        do { try await drop(wrong).put(Data([1]), at: "scans/a.ply"); XCTFail() } catch CyberError.http(let s, _) { XCTAssertEqual(s, 422) }
    }
    func testErrorsAreExplained() async throws {
        for (s, word) in [(401, "expirée"), (403, "Read and write")] {
            do { try await drop(Fake { _ in throw CyberError.http(status: s, host: "api.github.com") }).checkWriting(); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains(word), error.localizedDescription) }
        }
    }
    /// Un gros scan part compressé et en morceaux : bout à bout, ils redonnent exactement le fichier.
    func testPackedFileOpensAnywhere() throws {
        XCTAssertEqual(Gzip.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        let file = Data((0..<300_000).map { (i: Int) -> UInt8 in UInt8(i / 7 * 31 % 256) }), packed = try Gzip.packed(file), parts = PrivateDrop.parts(packed, limit: 1000)
        XCTAssertLessThan(packed.count, file.count); XCTAssertGreaterThan(parts.count, 1); XCTAssertTrue(parts.allSatisfy { $0.count <= 1000 })
        XCTAssertEqual(parts.reduce(Data(), +), packed); XCTAssertEqual(PrivateDrop.parts(file), [file])
        #if os(macOS)
        let u = URL.temporaryDirectory.appending(path: "essai-\(UUID()).gz")
        try packed.write(to: u)
        defer { try? FileManager.default.removeItem(at: u) }
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/gunzip"); p.arguments = ["-c", u.path]; p.standardOutput = out
        try p.run()
        let back = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0); XCTAssertEqual(back, file)
        #endif
    }
}
