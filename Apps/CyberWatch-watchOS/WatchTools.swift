import CyberCore
import Foundation
import OSINT
import VulnerabilityMonitor
import WatchKit

/// Outils exécutés par la montre elle-même. HTTPS uniquement : watchOS bloque les connexions directes (scan de ports, SSH).
@Observable
final class WatchTools {
    struct Site: Codable, Identifiable, Equatable {
        var id: String { host }
        let host: String
        var report: SiteReport?
    }
    static let shared = WatchTools()
    static let maxSites = 12

    private(set) var sites: [Site]
    private(set) var checking: Set<String> = []
    private(set) var internet: InternetReport?
    private(set) var isTestingInternet = false
    private(set) var domains: [String: OSINTReport] = [:]
    private(set) var vulnerabilities: [VulnerabilityRecord] = []
    private(set) var exploited: [KEVEntry] = []
    private(set) var isSearching = false
    var message: String?

    @ObservationIgnored private let http = SecureHTTPClient()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private lazy var nvd = NVDClient(http: http)
    @ObservationIgnored private lazy var kev = KEVClient(http: http)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sites = defaults.data(forKey: "sites").flatMap { try? JSONDecoder().decode([Site].self, from: $0) } ?? []
    }
    private func save() { defaults.set(try? JSONEncoder().encode(sites), forKey: "sites") }
    func site(_ host: String) -> Site? { sites.first { $0.host == host } }
    var sitesInTrouble: Int { sites.count { $0.report.map { $0.verdict != .good } ?? false } }

    /// Ajoute le site et le vérifie. Renvoie son nom normalisé.
    func add(_ input: String) -> String? {
        do {
            let host = try SiteReport.host(from: input)
            if site(host) == nil {
                guard sites.count < Self.maxSites else { throw CyberError.invalidInput("\(Self.maxSites) sites au maximum : supprimez-en un.") }
                sites.append(Site(host: host))
                save()
            }
            Task { await check([host]) }
            return host
        } catch { message = error.localizedDescription; return nil }
    }
    func remove(at offsets: IndexSet) { sites.remove(atOffsets: offsets); save() }

    func checkAll() async { await check(sites.map(\.host)) }
    func check(_ hosts: [String]) async {
        let todo = hosts.filter { !checking.contains($0) }
        guard !todo.isEmpty else { return }
        checking.formUnion(todo)
        let reports = await withTaskGroup(of: (String, SiteReport?).self) { group in
            for h in todo { group.addTask { (h, try? await SiteChecker().check(h)) } }
            var out: [String: SiteReport] = [:]
            for await (h, r) in group { out[h] = r }
            return out
        }
        for (h, r) in reports { if let i = sites.firstIndex(where: { $0.host == h }) { sites[i].report = r } }
        checking.subtract(todo)
        save()
        WKInterfaceDevice.current().play(reports.values.contains { $0.verdict != .good } ? .failure : .success)
    }

    func testInternet() async {
        guard !isTestingInternet else { return }
        isTestingInternet = true
        let r = await InternetChecker(http: http).run()
        internet = r
        isTestingInternet = false
        WKInterfaceDevice.current().play(r.isDirect == true ? .success : .failure)
    }

    func investigate(_ host: String) async {
        await search { domains[host] = try await OSINTInvestigator(http: http, tls: nil).investigate(host) }
    }
    /// Résultats limités : lisibles au poignet et légers à télécharger.
    func findVulnerabilities(_ text: String) async {
        await search {
            vulnerabilities = []
            vulnerabilities = NVDClient.normalizeID(text) != nil ? [try await nvd.cve(text)] : try await nvd.search(keyword: text, limit: 10)
            if vulnerabilities.isEmpty { throw CyberError.notFound(text) }
        }
    }
    func loadExploited() async { await search { exploited = Array(try await kev.catalog().prefix(15)) } }

    private func search(_ body: () async throws -> Void) async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false }
        do { try await body(); WKInterfaceDevice.current().play(.success) }
        catch is CancellationError {}
        catch { message = error.localizedDescription; WKInterfaceDevice.current().play(.failure) }
    }
}
