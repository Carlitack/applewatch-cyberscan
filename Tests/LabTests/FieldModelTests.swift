import LabEngine
import LabClient
import LabCore
import Foundation
import Synchronization
import Testing
import LabTestServer
@testable import LabLink

/// Carries messages to an app that is right here, and loses some.
@MainActor private final class Wire: Carrier {
    var isReachable = true
    var sent: [WristMessage] = []
    var answer: (WristMessage) async throws -> WristMessage?

    init(_ answer: @escaping (WristMessage) async throws -> WristMessage?) { self.answer = answer }
    struct Lost: Error {}
    func send(_ message: WristMessage) async throws -> WristMessage? {
        sent.append(message)
        // Everything travels as bytes, like between the two apps.
        return try await answer(WristMessage(decoding: message.encoded())).map { try WristMessage(decoding: $0.encoded()) }
    }
    func deliver(_ message: WristMessage) throws { sent.append(message) }

    var requests: [WristRequest] { sent.compactMap { if case .request(let r) = $0 { r } else { nil } } }
}

@MainActor @Suite struct FieldModelTests {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func snapshot(_ at: Date, alerts: [String] = [], workspace: String = "Labo") -> WristSnapshot {
        WristSnapshot(at: at, workspace: workspace, alerts: alerts.map { .init(id: $0, title: $0, machine: "nas", severity: .critical, at: at) })
    }
    private func done(_ message: WristMessage, _ text: String = "ok", snapshot: WristSnapshot? = nil, done: Bool = true) -> WristMessage? {
        guard case .request(let r) = message else { return nil }
        return .reply(WristReply(id: r.id, text: text, done: done, snapshot: snapshot))
    }

    @Test func showsAndKeepsTheNewestState() async {
        var kept: [WristSnapshot?] = [], heard: [WristSnapshot.News] = []
        var next = snapshot(now)
        let model = FieldModel(carrier: Wire { [self] in done($0, snapshot: next) }, last: nil) { kept.append($0) }
        model.onNews = { heard += $0 }
        #expect(model.isOld())
        #expect(model.spoken.hasPrefix("Aucune donnée"))
        await model.refresh()
        #expect(model.snapshot == next && kept == [next])
        #expect(!model.isOld(at: now + 60) && model.isOld(at: now + 121))
        // The first state is not news, and one that comes late is not shown.
        model.receive(.snapshot(snapshot(now - 5, alerts: ["old"])))
        #expect(model.snapshot == next && heard.isEmpty)
        // The same one again costs nothing: a complication may only be drawn so many times a day.
        model.receive(.snapshot(next))
        #expect(kept == [next])
        next = snapshot(now + 20, alerts: ["CVE"])
        await model.refresh()
        #expect(heard.map(\.text) == ["nas : CVE"] && heard[0].isUrgent)
        #expect(model.news == heard)
        model.readNews()
        #expect(model.news.isEmpty)
        model.receive(.snapshot(WristSnapshot(at: Date(), workspace: "Labo", findings: [.critical: 1, .high: 2], agentsOffline: 1, awaitingApproval: 1)))
        #expect(model.spoken == "Labo : 3 constats graves, 1 à décider, 1 agent hors ligne.")
        // Another workspace replaces it, even with an older date.
        model.receive(.snapshot(snapshot(now - 100, workspace: "Maison")))
        #expect(model.snapshot?.workspace == "Maison")
        // The person signed out on the iPhone.
        model.receive(.ended)
        #expect(model.snapshot == nil && model.news.isEmpty && kept.last == .some(nil))
    }

    @Test func anEmergencyStopIsSentAgainAsTheSameRequest() async {
        var tries = 0
        let wire = Wire { [self] in
            tries += 1
            if tries == 1 { throw Wire.Lost() }
            return done($0, tries == 2 ? "Déjà en cours sur l’iPhone." : "Tout est arrêté", done: tries > 2)
        }
        let model = FieldModel(carrier: wire, last: nil, pause: .zero)
        await model.perform(.emergencyStop)
        #expect(tries == 3)
        #expect(Set(wire.requests.map(\.id)).count == 1)
        #expect(model.reply?.done == true && model.reply?.text == "Tout est arrêté")
        #expect(!model.isAsking)
        model.dismiss()
        #expect(model.asked == nil && model.reply == nil)
    }

    @Test func anEmergencyStopGivesUpWhenItIsTooLate() async {
        let clock = Mutex(now)
        let wire = Wire { _ in throw Wire.Lost() }
        let model = FieldModel(carrier: wire, last: nil, pause: .zero)
        await model.perform(.emergencyStop) { clock.withLock { $0 += 10; return $0 } }
        #expect(wire.requests.count == 6) // For 55 seconds, one try each 10.
        #expect(model.reply?.done == false)
    }

    @Test(arguments: [WristAction.cancelOperation(id: "o"), .refuseOperation(id: "o"), .pauseAutomation(id: "r")])
    func otherOrdersAreSentOnce(action: WristAction) async {
        let wire = Wire { _ in nil }
        let model = FieldModel(carrier: wire, last: nil, pause: .zero)
        await model.perform(action)
        #expect(wire.requests.map(\.action) == [action])
        #expect(model.reply?.done == false)
        #expect(model.reply?.text.contains("n’a pas répondu") == true)
    }

    @Test func aSweepIsDeliveredLater() throws {
        let wire = Wire { _ in nil }, model = FieldModel(carrier: wire, last: nil)
        let sweep = BluetoothSweep(devices: [], recorder: "Apple Watch", at: now)
        try model.keep(sweep)
        #expect(wire.sent == [.sweep(sweep)])
    }
}
