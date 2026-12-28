import LabClient
import Foundation
import Testing

private let print64 = String(repeating: "0f", count: 32)

@Suite struct ServerTests {
    @Test func readsTheCodeOfTheDashboard() throws {
        // The same as in apps/dashboard/tests/pairing.test.ts.
        let server = try Server(pairing: "cyberwatchx://pair?server=https%3A%2F%2F192.0.2.10%3A8444&authority=\(print64)")
        #expect(server.url.absoluteString == "https://192.0.2.10:8444")
        #expect(server.authority == print64)
        #expect(server.readableAuthority?.hasPrefix("0F0F 0F0F") == true)
    }

    @Test(arguments: [
        "", "https://192.0.2.10:8444", "cyberwatchx://pair", "cyberwatchx://other?server=https%3A%2F%2Fa&authority=\(print64)",
        "cyberwatchx://pair?server=https%3A%2F%2Fa", "cyberwatchx://pair?server=https%3A%2F%2Fa&authority=",
        "cyberwatchx://pair?server=https%3A%2F%2Fa&server=https%3A%2F%2Fb&authority=\(print64)",
        "cyberwatchx://pair?server=https%3A%2F%2Fa&authority=0f0f", "cyberwatchx://pair?server=http%3A%2F%2Fa&authority=\(print64)",
        "cyberwatchx://pair?server=file%3A%2F%2F%2Fetc&authority=\(print64)",
    ]) func refusesOtherCodes(link: String) { #expect(throws: Server.Refusal.self) { try Server(pairing: link) } }

    @Test(arguments: [("https://100.64.0.10:8444", true), ("https://100.127.255.1", true), ("https://[fd7a:115c:a1e0:99::2]:8444", true), ("https://lab.example.ts.net", true),
                      ("https://100.128.0.1", false), ("https://100.63.0.1", false), ("https://192.0.2.10:8444", false), ("https://nas.local", false), ("https://100.64.example.org", false)])
    func knowsWhatNeedsTailscale(address: String, needed: Bool) throws { #expect(try Server(address: address, authority: nil).isOnTailnet == needed) }

    @Test func readsWhatPeopleType() throws {
        #expect(try Server(address: " https://nas.local:8444/ ", authority: nil).url.absoluteString == "https://nas.local:8444")
        let groups = stride(from: 0, to: 64, by: 4).map { _ in "0F0F" }.joined(separator: " ")
        #expect(try Server(address: "https://a", authority: groups).authority == print64)
        #expect(try Server(address: "http://localhost:8080", authority: nil).url.scheme == "http")
    }

    @Test(arguments: ["http://192.0.2.10", "http://localhost.example", "https://", "https://me:secret@nas", "https://nas/path", "https://nas?x=1", "nas", "javascript:alert(1)"])
    func refusesOtherAddresses(address: String) { #expect(throws: Server.Refusal.self) { try Server(address: address, authority: nil) } }
}
