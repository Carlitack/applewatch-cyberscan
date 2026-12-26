import LabCore
import Foundation
import Testing

@Suite struct WristTests {
    let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func snapshot(at date: Date, alerts: [WristSnapshot.Alert] = [], agent: Agent.State = .online, awaiting: Int = 0, rule: Bool = true, workspace: String = "Labo") -> WristSnapshot {
        WristSnapshot(at: date, workspace: workspace, levels: [.high: 1, .nothing: 3], agents: [.init(id: "a", name: "pi", state: agent, lastSeenAt: date)],
                      awaitingApproval: awaiting, rules: [.init(id: "r", name: "Chaque nuit", enabled: rule)], alerts: alerts)
    }
    private func alert(_ id: String, _ severity: Severity, at date: Date) -> WristSnapshot.Alert {
        .init(id: id, title: "OpenSSH", machine: "nas", severity: severity, at: date)
    }

    @Test func messagesTravel() throws {
        for message in [WristMessage.request(WristRequest(at: now, action: .cancelOperation(id: "x"))),
                        .reply(WristReply(id: UUID(), text: "ok", done: true, snapshot: snapshot(at: now))), .snapshot(snapshot(at: now))] {
            #expect(try WristMessage(decoding: message.encoded()) == message)
        }
    }

    @Test func anotherVersionIsSaid() {
        #expect(throws: WristMessage.OtherVersion.self) { try WristMessage(decoding: Data(#"{"version":2,"message":{"dance":{}}}"#.utf8)) }
        #expect(throws: (any Error).self) { try WristMessage(decoding: Data("nonsense".utf8)) }
    }

    @Test func theSameRequestIsDoneOnce() {
        var ledger = WristLedger()
        let request = WristRequest(at: now, action: .emergencyStop), reply = WristReply(id: request.id, text: "Tout est arrêté", done: true)
        let first = ledger.receive(request, at: now), busy = ledger.receive(request, at: now + 1)
        ledger.finish(reply, at: now + 2)
        let again = ledger.receive(request, at: now + 3)
        #expect(first == .run)
        #expect(busy == .answer(WristReply(id: request.id, text: "Déjà en cours sur l’iPhone.", done: false)))
        #expect(again == .answer(reply))
    }

    @Test func aFailureCanBeTriedAgain() {
        var ledger = WristLedger()
        let request = WristRequest(at: now, action: .emergencyStop)
        _ = ledger.receive(request, at: now)
        ledger.finish(WristReply(id: request.id, text: "Injoignable", done: false), at: now)
        let again = ledger.receive(request, at: now + 1)
        #expect(again == .run)
    }

    @Test(arguments: [61.0, -61]) func lateRequestsAreRefused(age: Double) {
        var ledger = WristLedger()
        let decision = ledger.receive(WristRequest(at: now, action: .emergencyStop), at: now + age)
        #expect(decision != .run)
    }

    @Test func fitsInAMessage() throws {
        let long = String(repeating: "é", count: 5000)
        var s = snapshot(at: now, workspace: long)
        s.machines = (0..<500).map { .init(id: "\($0)", name: long, level: .high, findings: 3, worst: long) }
        s.operations = (0..<500).map { .init(id: "\($0)", purpose: long, state: .running, tasks: [String](repeating: long, count: 100), createdAt: now) }
        s.alerts = (0..<500).map { .init(id: "\($0)", title: long, machine: long, severity: .high, at: now) }
        #expect(try WristMessage.snapshot(s.short).encoded().count < 60_000)
        #expect(s.short.worst == .high)
    }

    @Test func whatDeservesATap() {
        let old = snapshot(at: now, alerts: [alert("1", .high, at: now - 60)])
        #expect(old.news(since: nil).isEmpty)
        #expect(snapshot(at: now + 9, workspace: "Autre").news(since: old).isEmpty)
        let new = snapshot(at: now + 9, alerts: [alert("2", .critical, at: now + 5), alert("1", .high, at: now - 60)], agent: .offline, awaiting: 1, rule: false)
        #expect(new.news(since: old).map(\.text) == ["nas : OpenSSH", "pi ne répond plus", "Une opération attend une décision", "Règle en pause : Chaque nuit"])
        #expect(new.news(since: old).map(\.isUrgent) == [true, false, false, false])
        #expect(new.news(since: new).isEmpty)
        // An old finding that enters the short list is not news.
        #expect(snapshot(at: now + 20, alerts: [alert("0", .high, at: now - 9000)]).news(since: old).isEmpty)
    }
}
