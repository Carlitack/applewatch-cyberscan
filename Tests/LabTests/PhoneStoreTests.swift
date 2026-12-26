#if canImport(SwiftData)
import LabClient
import Foundation
import Testing
@testable import LabEngine

@Suite struct PhoneStoreTests {
    private let store: PhoneStore
    init() throws { store = try PhoneStore.open(inMemory: true) }

    @Test func keepsTheLastAnswer() async throws {
        let day = Date(timeIntervalSince1970: 1_781_000_000)
        await store.keep(Data("1".utf8), at: day, for: "/a?")
        await store.keep(Data("2".utf8), at: day + 1, for: "/a?")
        let kept = await store.kept("/a?")
        #expect(kept?.data == Data("2".utf8) && kept?.at == day + 1)
        #expect(await store.kept("/b?") == nil)
    }

    @Test func forgetsTheOldestAnswers() async {
        for i in 0..<405 { await store.keep(Data([1]), at: Date(timeIntervalSince1970: Double(i)), for: "\(i)") }
        #expect(await store.kept("0") == nil)
        #expect(await store.kept("404") != nil)
    }

    @Test func keepsFilesUntilTheyAreRemoved() async throws {
        var file = PendingUpload(workspace: "w", name: "a.pcap", note: "n", collectedAt: Date(timeIntervalSince1970: 1), content: Data([1, 2, 3]))
        try await store.save(file)
        #expect(await store.uploads() == [file])
        file.refusal = "trop gros"
        try await store.save(file)
        #expect(await store.uploads() == [file])
        await store.keep(Data([1]), at: Date(), for: "k")
        try await store.remove(upload: file.id)
        #expect(await store.uploads().isEmpty)
        try await store.save(file)
        try await store.erase()
        #expect(await store.uploads().isEmpty)
        #expect(await store.kept("k") == nil)
    }
}
#endif
