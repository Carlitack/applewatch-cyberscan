import CyberCore
@testable import OSINT
@testable import VulnerabilityMonitor
import XCTest

struct StubHTTP: HTTPClient {
    let respond: @Sendable (URL) throws -> String
    func get(_ r: HTTPRequest) async throws -> Data { Data(try respond(r.url).utf8) }
}

final class OSINTTests: XCTestCase {
    func testDNSParsing() throws {
        let a = try DNSClient.parse(Data(#"{"Status":0,"AD":true,"Answer":[{"name":"x.fr.","type":15,"TTL":60,"data":"10 mail.x.fr."},{"name":"x.fr","type":16,"TTL":5,"data":"\"v=spf1 \" \"-all\""},{"name":"x.fr","type":46,"TTL":5,"data":"rrsig"}]}"#.utf8))
        XCTAssertEqual(a.records.map(\.value), ["10 mail.x.fr", "v=spf1 -all"])
        XCTAssertTrue(a.authenticated)
        XCTAssertFalse(try DNSClient.parse(Data(#"{"Status":3}"#.utf8)).exists)
        XCTAssertThrowsError(try DNSClient.parse(Data(#"{"Status":2}"#.utf8)))
        XCTAssertThrowsError(try DNSClient.parse(Data("<html>".utf8)))
    }
    func testRDAPIgnoresIndividuals() throws {
        let j = #"{"objectClassName":"domain","ldhName":"X.FR","events":[{"eventAction":"registration","eventDate":"2001-02-03T04:05:06Z"},{"eventAction":"expiration","eventDate":"2030-01-01T00:00:00.123Z"}],"nameservers":[{"ldhName":"NS1.X.FR"}],"secureDNS":{"delegationSigned":false},"entities":[{"roles":["registrar"],"vcardArray":["vcard",[["kind",{},"text","individual"],["fn",{},"text","Jean Dupont"]]]},{"roles":["registrar"],"vcardArray":["vcard",[["fn",{},"text","Gandi"]]]}]}"#
        let d = try RDAPClient.parseDomain(Data(j.utf8))
        XCTAssertEqual(d.registrar, "Gandi")
        XCTAssertEqual(d.nameservers, ["ns1.x.fr"])
        XCTAssertNotNil(d.registeredAt)
        XCTAssertNotNil(d.expiresAt)
        XCTAssertEqual(d.dnssecSigned, false)
    }
    func testInvestigationReportsFailuresAndClimbsToRegisteredDomain() async throws {
        let http = StubHTTP { url in
            if url.host == "rdap.org" {
                if url.path == "/domain/x.fr" { return #"{"ldhName":"x.fr"}"# }
                throw url.path.hasPrefix("/ip") ? CyberError.http(status: 500, host: "rdap.org") : CyberError.notFound("rdap.org")
            }
            if url.query!.hasSuffix("type=MX") { throw CyberError.timeout("dns") }
            return url.query!.hasSuffix("type=A") ? #"{"Status":0,"Answer":[{"name":"www.x.fr","type":1,"TTL":1,"data":"9.9.9.9"}]}"# : #"{"Status":0}"#
        }
        let r = try await OSINTInvestigator(http: http, tls: nil).investigate("www.x.fr")
        XCTAssertEqual(r.registration?.name, "x.fr")
        XCTAssertEqual(Set(r.failures.keys), ["DNS MX", "RDAP 9.9.9.9"])
        XCTAssertEqual(try JSONDecoder().decode(OSINTReport.self, from: JSONEncoder().encode(r)), r)
    }
    func testPrivateAddressRejected() async {
        do { _ = try await OSINTInvestigator(http: StubHTTP { _ in "" }, tls: nil).investigate("192.168.1.1"); XCTFail() } catch {}
    }
    /// Certificat généré par OpenSSL pour ce test (CN=test.exemple.fr, O=Exemple, C=FR).
    func testCertificateParsing() throws {
        let c = try CertificateInfo(der: Data(base64Encoded: Fixtures.certificate)!)
        XCTAssertEqual(c.subject, "CN=test.exemple.fr, O=Exemple, C=FR")
        XCTAssertEqual(c.issuer, c.subject)
        XCTAssertEqual(c.alternativeNames, ["test.exemple.fr", "*.exemple.fr", "10.0.0.1"])
        XCTAssertEqual(c.sha256, Fixtures.certificateSHA256)
        XCTAssertEqual(c.notAfter.timeIntervalSince(c.notBefore), 365 * 86400)
        XCTAssertEqual(c.notBefore.ISO8601Format(), Fixtures.certificateNotBefore)
    }
    func testCertificateGarbageNeverCrashes() {
        let der = Array(Data(base64Encoded: Fixtures.certificate)!)
        for i in stride(from: 0, to: der.count, by: 3) {
            _ = try? CertificateInfo(der: Data(der.prefix(i)))
            var m = der
            m[i] ^= 0xFF
            _ = try? CertificateInfo(der: Data(m))
        }
    }
}

final class VulnerabilityTests: XCTestCase {
    func testVersionComparison() {
        func cmp(_ a: String, _ b: String) -> ComparisonResult? { VersionComparator.compare(a, b) }
        XCTAssertEqual(cmp("1.2.10", "1.2.9"), .orderedDescending)
        XCTAssertEqual(cmp("1.2", "1.2.0"), .orderedSame)
        XCTAssertEqual(cmp("9.6p1", "9.6"), .orderedDescending)
        XCTAssertEqual(cmp("1.0.2a", "1.0.2"), .orderedDescending)
        XCTAssertEqual(cmp("1.0.2k", "1.0.2zg"), .orderedAscending)
        XCTAssertEqual(cmp("2.0-beta9", "2.0"), .orderedAscending)
        XCTAssertEqual(cmp("2.0-rc1", "2.0-rc2"), .orderedAscending)
        XCTAssertEqual(cmp("v3.1", "3.1"), .orderedSame)
        XCTAssertNil(cmp("latest", "1.0"))
        XCTAssertNil(cmp("", "1.0"))
        XCTAssertNil(cmp("99999999999999999999999", "1"))
    }
    func record(_ m: [CPEMatch], conditional: Bool = false) -> VulnerabilityRecord {
        .init(id: "CVE-2024-0001", summary: "", references: [], configurations: [.init(matches: m, conditional: conditional)])
    }
    func testMatchingVerdicts() throws {
        let c = "cpe:2.3:a:openbsd:openssh:*:*:*:*:*:*:*:*"
        func verdict(_ v: String, _ m: [CPEMatch], conditional: Bool = false) throws -> MatchVerdict {
            MatchingEngine.evaluate(try DeclaredSoftware(vendor: "OpenBSD", product: "openssh", version: v), against: record(m, conditional: conditional))
        }
        let range = [CPEMatch(criteria: c, startIncluding: "8.5", endExcluding: "9.8")]
        XCTAssertEqual(try verdict("9.6p1", range), .versionListed)
        XCTAssertEqual(try verdict("9.8", range), .notListed)
        XCTAssertEqual(try verdict("8.4", range), .notListed)
        XCTAssertEqual(try verdict("9.6", range, conditional: true), .conditional)
        XCTAssertEqual(try verdict("", range), .undetermined)
        XCTAssertEqual(try verdict("9.6", [CPEMatch(criteria: "cpe:2.3:a:autre:openssh:9.6:*:*:*:*:*:*:*")]), .undetermined)
        XCTAssertEqual(try verdict("9.6", [CPEMatch(vulnerable: false, criteria: c)]), .undetermined)
        XCTAssertEqual(try verdict("8.5p1", [CPEMatch(criteria: "cpe:2.3:a:openbsd:openssh:8.5:p1:*:*:*:*:*:*")]), .versionListed)
    }
    /// Régression : « 7.7p1 », la forme annoncée par SSH, sortait d'une plage « jusqu'à 7.7 inclus ».
    func testSuffixesDoNotHideVulnerabilities() throws {
        let c = "cpe:2.3:a:openbsd:openssh:*:*:*:*:*:*:*:*"
        func verdict(_ v: String, _ m: CPEMatch, conditional: Bool = false) throws -> MatchVerdict {
            MatchingEngine.evaluate(try DeclaredSoftware(vendor: "openbsd", product: "openssh", version: v), against: record([m], conditional: conditional))
        }
        let upTo = CPEMatch(criteria: c, startIncluding: "5.0", endIncluding: "7.7")
        for v in ["7.7p1", "7.7-3", "7.7p1-4ubuntu0.3", "7.7+dfsg"] { XCTAssertEqual(try verdict(v, upTo), .probable, v) }
        for v in ["7.7", "7.6p1"] { XCTAssertEqual(try verdict(v, upTo), .versionListed, v) }
        // Version suivante, correctif OpenSSL (« 1.0.2k »), plage antérieure : toujours écartés.
        for v in ["7.8p1", "7.7.1", "7.7a", "4.9p1"] { XCTAssertEqual(try verdict(v, upTo), .notListed, v) }
        XCTAssertEqual(try verdict("7.7p1", upTo, conditional: true), .conditional)
        XCTAssertTrue(MatchVerdict.probable.needsReview)
        // « 9.8p1 » corrige : une borne exclue ne doit jamais devenir probable.
        XCTAssertEqual(try verdict("9.8p1", CPEMatch(criteria: c, startIncluding: "8.5", endExcluding: "9.8")), .notListed)
        // Version exacte : « * » accepte toute révision, « - » seulement celle sans révision.
        XCTAssertEqual(try verdict("9.3p2", CPEMatch(criteria: "cpe:2.3:a:openbsd:openssh:9.3:*:*:*:*:*:*:*")), .probable)
        XCTAssertEqual(try verdict("9.3p2", CPEMatch(criteria: "cpe:2.3:a:openbsd:openssh:9.3:-:*:*:*:*:*:*")), .notListed)
        XCTAssertEqual(try verdict("9.3-1", CPEMatch(criteria: "cpe:2.3:a:openbsd:openssh:9.3:-:*:*:*:*:*:*")), .probable)
        XCTAssertEqual(try verdict("9.3p1-2", CPEMatch(criteria: "cpe:2.3:a:openbsd:openssh:9.3:p1:*:*:*:*:*:*")), .probable)
    }
    func testCPEEscapes() {
        let c = CPEName(#"cpe:2.3:a:acme:foo\:bar\!:1.0:*:*:*:*:*:*:*"#)
        XCTAssertEqual(c?.product, "foo:bar!")
        XCTAssertNil(CPEName("cpe:/a:old:format"))
    }
    func testNVDParsing() throws {
        let j = #"{"totalResults":1,"vulnerabilities":[{"cve":{"id":"CVE-2021-44228","published":"2021-12-10T10:15:09.143","vulnStatus":"Analyzed","cisaExploitAdd":"2021-12-10","descriptions":[{"lang":"es","value":"hola"},{"lang":"en","value":"Log4j"}],"metrics":{"cvssMetricV31":[{"type":"Secondary","cvssData":{"version":"3.1","baseScore":9.0,"vectorString":"b"}},{"type":"Primary","cvssData":{"version":"3.1","baseScore":10.0,"vectorString":"a"}}]},"references":[{"url":"https://a"},{"url":"https://a"}],"configurations":[{"operator":"AND","nodes":[{"cpeMatch":[{"vulnerable":true,"criteria":"cpe:2.3:a:apache:log4j:*:*:*:*:*:*:*:*","versionEndExcluding":"2.15.0"}]}]}]}}]}"#
        let r = try NVDClient.parse(Data(j.utf8)).records[0]
        XCTAssertEqual(r.summary, "Log4j")
        XCTAssertEqual(r.cvss?.score, 10)
        XCTAssertEqual(r.severity, .critical)
        XCTAssertNotNil(r.published)
        XCTAssertEqual(r.references, ["https://a"])
        XCTAssertTrue(r.configurations[0].conditional)
    }
    func testEnrichmentFailureDoesNotHideNVD() async throws {
        let http = StubHTTP { url in
            guard url.host == "services.nvd.nist.gov" else { throw CyberError.http(status: 503, host: url.host!) }
            return #"{"totalResults":1,"vulnerabilities":[{"cve":{"id":"CVE-2024-6387","descriptions":[]}}]}"#
        }
        let r = try await VulnerabilityService(http: http).search("cve-2024-6387")
        XCTAssertEqual(r.map(\.id), ["CVE-2024-6387"])
        XCTAssertNil(r[0].epss)
    }
    /// Régression : au-delà de 200 publications, ou de 119 jours, une partie n'était jamais lue.
    func testEveryPageIsReadAndTruncationIsReported() async throws {
        let total = 1200
        let http = StubHTTP { url in
            let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            let from = Int(q["startIndex"] ?? "0")!, size = Int(q["resultsPerPage"]!)!
            let items = (from..<min(total, from + size)).map { #"{"cve":{"id":"CVE-2024-\#(10000 + $0)","descriptions":[]}}"# }
            return #"{"totalResults":\#(q["lastModStartDate"] == nil ? total : 0),"vulnerabilities":[\#(q["lastModStartDate"] == nil ? items.joined(separator: ",") : "")]}"#
        }
        let nvd = NVDClient(http: http, limiter: RateLimiter(limit: 100, per: .seconds(1)), apiKey: { "k" })
        let s = try DeclaredSoftware(vendor: "v", product: "p", version: "1")
        let all = try await nvd.search(software: s)
        XCTAssertEqual(Set(all.records.map(\.id)).count, total); XCTAssertTrue(all.isComplete)
        let some = try await nvd.search(software: s, limit: 600)
        XCTAssertFalse(some.isComplete); XCTAssertTrue(some.records.contains { $0.id == "CVE-2024-11199" }, "les plus récentes sont gardées")
        let recent = try await nvd.search(software: s, modifiedSince: Date().addingTimeInterval(-86400))
        XCTAssertTrue(recent.records.isEmpty)
        let old = try await nvd.search(software: s, modifiedSince: Date().addingTimeInterval(-200 * 86400))
        XCTAssertEqual(old.records.count, total, "au-delà de 119 jours, tout est relu")
    }
    func testIdentifierValidation() {
        XCTAssertEqual(NVDClient.normalizeID(" cve-2024-12345 "), "CVE-2024-12345")
        XCTAssertNil(NVDClient.normalizeID("CVE-24-1"))
        XCTAssertThrowsError(try DeclaredSoftware(vendor: "a:*", product: "b", version: "1"))
    }
}

final class WatchToolsTests: XCTestCase {
    func testSiteInput() throws {
        XCTAssertEqual(try SiteReport.host(from: " https://Www.Exemple.fr/page?x=1 "), "www.exemple.fr")
        for bad in ["", "localhost", "192.168.1.1", "http://"] { XCTAssertThrowsError(try SiteReport.host(from: bad), bad) }
    }
    func testVerdict() throws {
        var leaf = try CertificateInfo(der: Data(base64Encoded: Fixtures.certificate)!)
        let now = Date()
        func site(_ days: Double, trusted: Bool = true, status: Int = 200) -> SiteReport {
            leaf.notAfter = now.addingTimeInterval(days * 86400 + 60)
            return SiteReport(host: "x.fr", date: now, status: status, latencyMS: 40, tls: .init(chain: [leaf], trusted: trusted, trustError: nil, protocolVersion: nil))
        }
        XCTAssertEqual(site(90).verdict, .good)
        XCTAssertEqual(site(10).verdict, .warning)
        XCTAssertEqual(site(10).summary, "Certificat : 10 j restants")
        XCTAssertEqual(site(90, trusted: false).verdict, .bad)
        XCTAssertEqual(site(90, status: 503).verdict, .bad)
        XCTAssertEqual(site(90, status: 403).verdict, .good, "le site répond")
        XCTAssertEqual(SiteReport(host: "x.fr", error: "Délai dépassé").verdict, .bad)
    }
    func testHeaders() {
        XCTAssertEqual(SiteReport.missing(in: [:]), ["HSTS", "CSP", "nosniff", "Anti-cadre"])
        XCTAssertEqual(SiteReport.missing(in: ["Strict-Transport-Security": "max-age=1", "content-security-policy": "frame-ancestors 'none'", "X-Content-Type-Options": "nosniff"]), [])
    }
    func testInternetCheck() async {
        func run(_ page: String) async -> InternetReport {
            await InternetChecker(http: StubHTTP { u in
                if u.host == "www.apple.com" { return page }
                if u.host == "www.cloudflare.com" { return "ip=203.0.113.9\nloc=FR\n" }
                return #"{"Status":0,"Answer":[{"name":"apple.com","type":1,"TTL":5,"data":"17.0.0.1"}]}"#
            }).run(samples: 2)
        }
        let ok = await run("<BODY>Success</BODY>")
        XCTAssertEqual(ok.isDirect, true); XCTAssertEqual(ok.publicIP, "203.0.113.9"); XCTAssertEqual(ok.country, "FR"); XCTAssertTrue(ok.resolves)
        XCTAssertNotNil(ok.latencyMS)
        let captive = await run("<h1>Connexion hôtel</h1>")
        XCTAssertEqual(captive.isDirect, false)
        let offline = await InternetChecker(http: StubHTTP { _ in throw CyberError.timeout("x") }).run(samples: 1)
        XCTAssertNil(offline.isDirect); XCTAssertNil(offline.latencyMS); XCTAssertNotNil(offline.error)
    }
    func testRedaction() {
        let s = Redactor.scrub("« iPhone de Camille » à 192.168.1.20:22, srv.exemple.fr, root@srv.exemple.fr, AA:BB:CC:DD:EE:FF, fe80:1:2:3::9, 3F2504E0-4F89-11D3-9A0C-0305E82C3301")
        for secret in ["Camille", "192.168", "exemple", "root", "AA:BB", "fe80", "3F2504E0"] { XCTAssertFalse(s.contains(secret), "\(secret) dans \(s)") }
        XCTAssertEqual(Redactor.scrub("Échec sur Mercure", names: ["mercure"]), "Échec sur [nom]")
        XCTAssertEqual(Redactor.scrub("3 services, 2 informations"), "3 services, 2 informations")
    }
}
