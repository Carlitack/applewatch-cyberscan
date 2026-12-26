import LabCore
import Foundation
import Testing

private let shared = URL(filePath: #filePath).deletingLastPathComponent()

@Suite struct TextTests {
    @Test func sameTranslationsAsTheServer() throws {
        let cases = try JSONDecoder().decode([[String?]].self, from: Data(contentsOf: shared.appending(path: "cases.json")))
        #expect(cases.count > 10)
        for c in cases { #expect(French.translate(try #require(c[0])) == c[1]) } // Null: it stays as it is.
    }

    @Test func keepsWhatNobodyTranslated() {
        #expect(French.translate("nginx: worker process exited") == nil)
        #expect(French.text("nginx: worker process exited") == "nginx: worker process exited")
    }

    @Test func longHostileTextIsFast() {
        let text = "Installed: " + String(repeating: ". 2 known: ", count: 20_000)
        let start = ContinuousClock.now
        _ = French.text(text)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// Every value of the contract that a screen shows has its word.
    @Test func everyValueHasAWord() {
        func check<W: Word>(_ list: French.List, _: W.Type) {
            for value in W.allCases where value != .unknown { #expect(French.word(list, value.rawValue) != nil, "\(list) \(value.rawValue)") }
        }
        check(.severity, Severity.self)
        check(.confidence, Confidence.self)
        check(.exploitability, Exploitability.self)
        check(.findingState, FindingState.self)
        check(.operationState, OperationState.self)
        check(.runStatus, TaskRun.Status.self)
        check(.role, Role.self)
        check(.riskLevel, RiskLevel.self)
        check(.criticality, Criticality.self)
        check(.assetKind, AssetKind.self)
        check(.assetSource, Asset.Source.self)
        check(.trust, Trust.self)
        check(.observationSource, ObservationSummary.Source.self)
        check(.agentState, Agent.State.self)
        check(.scopeMode, Scope.Mode.self)
        check(.capability, Capability.self)
        check(.scopeReason, Decision.Reason.self)
        check(.area, AssetRisk.Coverage.Name.self)
        check(.format, Evidence.Format.self)
        check(.indicatorKind, Indicator.Kind.self)
        check(.aiTask, AiTask.self)
        check(.aiLocation, AiLocation.self)
        check(.aiState, AiAnalysis.State.self)
        check(.claimKind, AiResult.Claim.Kind.self)
        check(.aiWarning, AiAnalysis.Warning.Kind.self)
        check(.cause, AutomationTrigger.On.self)
        check(.principal, Principal.Kind.self)
        check(.signalKind, Signal.Kind.self)
        check(.auditOutcome, AuditEvent.Outcome.self)
    }
}

@Suite struct WireTests {
    @Test(arguments: [
        ("1970-01-01T00:00:00Z", 0), ("2026-12-26T06:42:38Z", 1_798_267_358), ("2024-02-29T23:59:59Z", 1_709_251_199),
        ("2026-12-26T07:42:38+01:00", 1_798_267_358), ("2026-12-26T06:42:38.5Z", 1_798_267_358.5), ("2000-03-01T00:00:00Z", 951_868_800),
    ]) func readsDates(text: String, seconds: Double) throws {
        #expect(abs(try #require(Wire.instant(text)).timeIntervalSince1970 - seconds) < 0.001)
    }

    @Test(arguments: ["", "2026-12-26", "2026-13-26T06:42:38Z", "2026-12-26T06:42:38", "2026-12-26T06:42:38.Z", "2026-12-26T25:42:38Z", "2026-12-26T06:42:38Zx", "２026-12-26T06:42:38Z"])
    func refusesOtherDates(text: String) { #expect(Wire.instant(text) == nil) }

    @Test func writesWhatItReads() throws {
        let date = Date(timeIntervalSince1970: 1_798_267_358.25)
        #expect(Wire.text(date) == "2026-12-26T06:42:38.250Z")
        #expect(Wire.instant(Wire.text(date)) == date)
    }

    @Test func aNewerServerDoesNotBreakAScreen() throws {
        let json = #"{"asset_id":"a","name":"n","kind":"satellite","criticality":"low","score":null,"level":"none","open_findings":0,"worst":null,"added_later":1}"#
        let asset = try Wire.decoder.decode(RankedAsset.self, from: Data(json.utf8))
        #expect(asset.kind == .unknown)
        #expect(asset.level == .nothing)
        #expect(asset.score == nil)
    }

    @Test func jsonValues() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"b":[1,2.5,{"on":true}],"a_name":"x","empty":"","none":null}"#.utf8))
        #expect(value.lines().map { "\($0.name)=\($0.value)" } == ["a name=x", "b 1=1", "b 2=2.5", "b 3 › on=oui"])
        #expect(try JSONDecoder().decode(JSONValue.self, from: Wire.encoder.encode(value)) == value)
        #expect(String(decoding: try Wire.encoder.encode(JSONValue.number(3)), as: UTF8.self) == "3")
    }

    /// A chart puts each count on its day, wherever the phone is.
    @Test func aDayStartsWhereTheReaderIs() throws {
        let finding = Summary.NewFinding(info: 0, low: 0, medium: 1, high: 0, critical: 0, day: "2026-12-26")
        let date = try #require(finding.date)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour], from: date)
        #expect(parts.year == 2026 && parts.month == 12 && parts.day == 26 && parts.hour == 0)
        #expect(Summary.NewFinding(info: 0, low: 0, medium: 0, high: 0, critical: 0, day: "hier").date == nil)
    }
}
