import CyberCore
import Database
import LabScreens
import NetworkScanner
import PentestManager
import SecurityEngine
import SSHManager
import SwiftData
import UIKit
import VulnerabilityMonitor
import WatchBridge

/// Exécute les commandes de la montre et lui renvoie des états confirmés par le moteur.
@Observable
final class WatchCoordinator {
    let link = WatchLink()
    private let services: AppServices
    private let network: NetworkModel, osint: OSINTModel, vulnerabilities: VulnerabilityModel, servers: ServersModel, map: MapModel, survey: SurveyModel, lab: Lab
    @ObservationIgnored private var ledger: CommandLedger
    @ObservationIgnored private var fromWatch: Set<UUID> = []
    @ObservationIgnored private var lastPosture: Posture?
    private static let ledgerKey = "watch.ledger"

    init(_ s: AppServices, network: NetworkModel, osint: OSINTModel, vulnerabilities: VulnerabilityModel, servers: ServersModel, map: MapModel, survey: SurveyModel, lab: Lab) {
        services = s; self.network = network; self.osint = osint; self.vulnerabilities = vulnerabilities; self.servers = servers; self.map = map; self.survey = survey; self.lab = lab
        ledger = UserDefaults.standard.data(forKey: Self.ledgerKey).flatMap { try? JSONDecoder().decode(CommandLedger.self, from: $0) } ?? CommandLedger()
    }

    func start() {
        link.onMessage = { [weak self] in await self?.handle($0) }
        link.onFile = { [weak self] in self?.map.receive($0) }
        link.onStateChange = { [weak self] in self?.republish() }
        survey.onStatus = { [weak self] s in
            guard let link = self?.link else { return }
            // `send` vérifie lui-même la liaison. État instantané : inutile de le livrer plus tard, la montre le redemande.
            Task { _ = try? await link.send(WatchMessage(module: .securityCenter, payload: .survey(s))) }
        }
        lab.onChange { [weak self] in self?.link.publish(lab: $0) }
        link.activate()
    }

    func handle(_ message: WatchMessage) async -> WatchMessage? {
        if case .lab = message.payload {
            // Le labo tient son propre registre : un ordre exécuté une fois, jamais en retard.
            let background = BackgroundTime(name: "Labo")
            defer { background.end() }
            return await lab.answer(message)
        }
        // Simple lecture, redemandée toutes les deux secondes : elle n'a rien à faire dans le registre des commandes.
        if case .action(.survey(.status)) = message.payload { return WatchMessage(module: .securityCenter, payload: .survey(survey.status)) }
        let decision = ledger.receive(message)
        // Persisté avant exécution : en cas d'arrêt brutal, la commande ne sera pas rejouée.
        UserDefaults.standard.set(try? JSONEncoder().encode(ledger), forKey: Self.ledgerKey)
        switch decision {
        case .reject(let reason):
            return reply(message, .failed, reason)
        case .duplicate:
            if case .action(.refresh) = message.payload, let s = snapshot() { return WatchMessage(module: .securityCenter, payload: .snapshot(s.trimmed())) }
            // Le journal garde aussi les réponses immédiates (arrêt d'urgence, acquittement) et survit à un redémarrage.
            if let o = services.operations.operation(message.id) ?? services.attempt({ try services.repository.loggedOperation(message.id) }) ?? nil {
                return WatchMessage(module: o.module, payload: .operation(o))
            }
            guard fromWatch.contains(message.id) else { return reply(message, .failed, "Interrompue : l'app iPhone a été fermée. Résultat inconnu.") }
            return reply(message, .pending, nil)
        case .execute(.refresh):
            guard let s = snapshot() else { return reply(message, .failed, "Données indisponibles") }
            return WatchMessage(module: .securityCenter, payload: .snapshot(s.trimmed()))
        case .execute(.survey(let command)):
            // Un geste, pas une opération : rien au journal, et jamais en retard.
            guard message.date.timeIntervalSinceNow > -SurveyStatus.timeToLive else { return WatchMessage(module: .securityCenter, payload: .failure("Geste arrivé trop tard. Recommencez.")) }
            return WatchMessage(module: .securityCenter, payload: .survey(survey.answer(command)))
        case .execute(.stopAll):
            return reply(message, .completed, "\(services.operations.stopAll()) opération(s) interrompue(s)")
        case .execute(.cancel(let id)):
            services.operations.cancel(id)
            return reply(message, .completed, "Annulation demandée")
        case .execute(.acknowledgeAlert(let id)):
            let done = services.attempt { () -> Bool in
                guard let a = try services.repository.fetch(#Predicate<SecurityAlertRecord> { $0.uuid == id }, limit: 1).first else { return false }
                a.isAcknowledged = true
                try services.repository.save()
                return true
            }
            return reply(message, done == true ? .completed : .failed, done == true ? "Alerte acquittée" : "Alerte introuvable")
        case .execute(let action):
            fromWatch.insert(message.id)
            // La montre a pu réveiller l'app : demander à iOS le temps de terminer (environ 30 s).
            let background = BackgroundTime(name: action.title)
            Task {
                await perform(action, id: message.id)
                background.end()
            }
            // Seulement « en attente » : les états suivants viendront du moteur.
            return reply(message, .pending, nil)
        }
    }

    private func perform(_ action: WatchAction, id: UUID) async {
        switch action {
        case .scanNetwork(let scope): await network.scan(scopeID: scope, profile: .discovery, id: id, origin: .watch)
        case .lookup(let domain): await osint.lookup(domain, id: id)
        case .refreshVulnerabilities: await vulnerabilities.refreshDeclared(id: id)
        case .checkServer(let server): await servers.check(server, id: id)
        case .runCommand(let server, let command, let confirmed): await servers.run(command, service: nil, on: server, confirmed: confirmed, origin: .watch, id: id)
        case .refresh, .stopAll, .cancel, .acknowledgeAlert, .survey: break // traités de façon synchrone ci-dessus
        }
    }

    private func reply(_ m: WatchMessage, _ status: OperationStatus, _ result: String?) -> WatchMessage {
        var action = "Commande"
        if case .action(let a) = m.payload { action = a.title }
        var o = CyberOperation(id: m.id, createdAt: m.date, module: m.module, action: action, scope: "Apple Watch")
        if status == .completed { try? o.transition(to: .running) }
        if status != .pending {
            try? o.transition(to: status, result: result)
            services.attempt { try services.repository.log(o) }
        }
        return WatchMessage(module: m.module, payload: .operation(o))
    }

    func operationChanged(_ o: CyberOperation) {
        guard fromWatch.contains(o.id) else { return }
        var o = o
        if o.status.isFinal {
            fromWatch.remove(o.id)
            o.output = servers.output[o.id].map { String($0.suffix(1500)) }
        }
        let m = WatchMessage(module: o.module, payload: .operation(o))
        Task {
            do { _ = try await link.send(m) }
            // Un résultat final est livré plus tard si la montre est injoignable ; un état intermédiaire serait périmé.
            catch { if o.status.isFinal { link.queue(m) } }
        }
    }

    func alertRaised(_ a: SecurityAlertRecord) {
        link.queue(WatchMessage(module: a.moduleID, payload: .alert(a.watchAlert)))
    }

    func publish(_ posture: Posture) { lastPosture = posture; republish() }
    func republish() { if let s = snapshot() { link.publish(s) } }

    private func snapshot() -> DashboardSnapshot? {
        do {
            let r = services.repository, n = DashboardSnapshot.listLimit
            var s = DashboardSnapshot()
            s.date = Date()
            s.score = lastPosture?.score
            s.coverage = lastPosture?.coveragePercent ?? 0
            // Un seul réseau, nommé et daté : mélanger les réseaux rendrait « aucun inconnu » invérifiable.
            let network = try r.fetch(nil as Predicate<NetworkRecord>?, sort: [SortDescriptor(\.updatedAt, order: .reverse)], limit: 1).first
            let present = (network?.devices ?? []).filter(\.respondedLastScan).sorted { ($0.isAcknowledged ? 1 : 0, $0.sortKey) < ($1.isAcknowledged ? 1 : 0, $1.sortKey) }
            s.networkName = network?.label
            s.networkDate = network?.updatedAt
            s.unknownDevices = network == nil ? nil : present.count { !$0.isAcknowledged }
            s.deviceCount = present.count
            s.alertCount = try r.count(#Predicate<SecurityAlertRecord> { !$0.isAcknowledged })
            s.vulnerabilityCount = try r.count(#Predicate<VulnerabilityEntry> { !$0.isDismissed && ($0.verdict != nil || $0.isFavorite) })
            s.lastAnalysis = network?.updatedAt
            s.scopes = try r.policy().scopes.compactMap { x in
                guard case .network(let net) = x.target, !x.isExpired(at: Date()) else { return nil }
                return .init(id: x.id, label: x.label, network: net.description)
            }
            // Les inconnus d'abord : ce sont eux que la liste tronquée ne doit pas perdre.
            s.devices = present.prefix(n).map {
                .init(id: $0.key, title: $0.displayName, detail: $0.ip, severity: $0.isAcknowledged ? nil : .medium)
            }
            s.vulnerabilities = try r.fetch(#Predicate<VulnerabilityEntry> { !$0.isDismissed && ($0.verdict != nil || $0.isFavorite) },
                                            sort: [SortDescriptor(\.published, order: .reverse)], limit: n).map {
                .init(id: $0.cveID, title: $0.cveID, detail: $0.matchedSoftware.map { "\($0) · à vérifier" } ?? $0.summary, severity: $0.score.map(Severity.init(cvssScore:)))
            }
            s.projects = try r.fetch(#Predicate<PentestProjectRecord> { !$0.isArchived }, sort: [SortDescriptor(\.updatedAt, order: .reverse)], limit: n).map { p in
                let open = p.findings.filter { $0.status == FindingStatus.open.rawValue }
                return .init(id: p.uuid.uuidString, title: p.name, detail: "\(open.count) constat(s) ouvert(s)", severity: open.compactMap { Severity(rawValue: $0.severity) }.max())
            }
            s.lookups = try r.fetch(nil as Predicate<DomainRecord>?, sort: [SortDescriptor(\.updatedAt, order: .reverse)], limit: n).map {
                .init(id: $0.name, title: $0.name, detail: $0.decodedReport?.watchSummary ?? "")
            }
            s.alerts = try r.fetch(#Predicate<SecurityAlertRecord> { !$0.isAcknowledged }, sort: [SortDescriptor(\.date, order: .reverse)], limit: n).map(\.watchAlert)
            s.servers = try r.fetch(nil as Predicate<ServerRecord>?, sort: [SortDescriptor(\.name)], limit: n).map { x in
                let m = x.metrics.max { $0.date < $1.date }
                return .init(id: x.uuid, name: x.name, checkedAt: x.lastCheckedAt, cpu: m?.cpu, memory: m?.memory, disk: m?.disk, issue: x.condition().issue)
            }
            // Risque réseau : reconstruit depuis les appareils présents (ports ouverts stockés).
            let risk = NetworkRisk.assess(hosts: present.compactMap(\.lastObservation))
            s.networkRiskCount = risk.count
            s.networkRisk = risk.isEmpty ? nil : NetworkRisk.level(risk)
            s.flipper = FlipperStatus.load()?.item
            s.places = map.watchPlaces
            s.destination = map.watchDestination
            let sensitive = try r.settings().allowSensitiveFromWatch
            s.commands = ServerCommand.catalog.filter { !$0.takesService && ($0.risk == .readOnly || sensitive) }.map {
                .init(id: $0.id, title: $0.title, symbol: $0.symbol, sensitive: $0.risk == .sensitive)
            }
            return s
        } catch { services.message = error.localizedDescription; return nil }
    }
}

/// Assertion d'arrière-plan, libérée exactement une fois.
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init(name: String) { id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

extension SecurityAlertRecord {
    var watchAlert: WatchAlert { WatchAlert(id: uuid, date: date, module: moduleID, severity: level, title: title, detail: detail) }
}
