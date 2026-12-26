import Charts
import CryptoSecurity
import CyberCore
import CyberDesign
import Database
import SecurityEngine
import SSHManager
import SwiftData
import SwiftUI
import UIKit
import WiFiAnalyzer

@Observable
final class ServersModel {
    enum Origin { case phone, watch }
    struct TrustRequest: Identifiable { let id = UUID(); let server: ServerRecord; let fingerprint: String; let previous: String? }

    private let services: AppServices
    @ObservationIgnored private let client: any RemoteExecuting = SSHClient()
    /// Sorties des commandes récentes, en mémoire uniquement (elles peuvent contenir des données sensibles).
    private(set) var output: [UUID: String] = [:]
    var trustRequest: TrustRequest?

    init(_ s: AppServices) { services = s }

    func server(_ id: UUID) throws -> ServerRecord {
        guard let s = try services.repository.fetch(#Predicate<ServerRecord> { $0.uuid == id }, limit: 1).first else { throw CyberError.notFound("serveur") }
        return s
    }

    /// Crée le serveur, sa clé (trousseau) et l'entrée de périmètre correspondante.
    func add(name: String, host: String, port: Int, user: String, importedKey: String?) throws -> ServerRecord {
        let host = host.trimmingCharacters(in: .whitespaces).lowercased()
        _ = try SSHEndpoint(host: host, port: port, user: user, trustedFingerprint: nil)
        let key = try importedKey.map { try SSHKeyPair(openSSHPrivateKey: $0) } ?? SSHKeyPair()
        let r = services.repository, s = ServerRecord(name: name.isEmpty ? host : name, host: host, port: port, user: user)
        try services.secrets.save(key.rawRepresentation, for: SecretKey.sshKey(s.uuid))
        if (try? r.policy().authorize(host: host)) == nil {
            r.context.insert(ScopeRecord(try AuthorizedScope(label: s.name, target: .init(parsing: host), justification: "Serveur administré par l'utilisateur")))
        }
        r.context.insert(s)
        try r.save()
        services.onDataChange?()
        return s
    }
    func delete(_ s: ServerRecord) {
        services.attempt {
            try services.secrets.delete(SecretKey.sshKey(s.uuid))
            services.repository.context.delete(s)
            try services.repository.save()
        }
    }
    func publicKey(of s: ServerRecord) throws -> String { try key(s).authorizedKeysLine(comment: "cyberwatch") }

    private func key(_ s: ServerRecord) throws -> SSHKeyPair {
        guard let raw = try services.secrets.load(SecretKey.sshKey(s.uuid)) else { throw CyberError.unavailable("Clé SSH absente du trousseau : supprimez puis recréez le serveur.") }
        return try SSHKeyPair(rawRepresentation: raw)
    }

    private func execute(_ command: String, on s: ServerRecord) async throws -> CommandOutput {
        let policy = try services.repository.policy(), target = try AuthorizedScope.Target(parsing: s.host)
        let presence = try await services.presence(for: target)
        if let presence, presence == .elsewhere || presence == .offline { throw services.absent(presence) }
        guard s.modelContext != nil else { throw CyberError.notFound("serveur") }
        let endpoint = try SSHEndpoint(host: s.host, port: s.port, user: s.user, trustedFingerprint: s.trustedFingerprint)
        do {
            let o = try await client.run(command, on: endpoint, key: key(s), policy: policy, timeout: .seconds(20))
            // La clé d'hôte épinglée a répondu : c'est la preuve que ce réseau est le bon.
            if case .undeclared(let scope) = presence, let here = await ConnectionMonitor.current(), here.interface == .wifi { services.bindings.bind(here.identity, to: scope) }
            return o
        }
        catch let e as SSHError {
            switch e {
            case .unknownHostKey(let f): trustRequest = .init(server: s, fingerprint: f, previous: nil)
            case .hostKeyChanged(let old, let new):
                services.raise(SecurityEvent(module: .servers, severity: .critical, title: "Clé d'hôte modifiée : \(s.name)",
                                             detail: "Interception possible ou serveur réinstallé. Reçu \(new), attendu \(old).", key: "hostkey|\(s.uuid)|\(new)"))
                trustRequest = .init(server: s, fingerprint: new, previous: old)
            default: break
            }
            throw e
        }
    }

    func trust(_ r: TrustRequest) {
        services.attempt { r.server.trustedFingerprint = r.fingerprint; r.server.updatedAt = Date(); try services.repository.save() }
        let id = r.server.uuid
        Task { await check(id) }
    }

    @discardableResult
    func check(_ id: UUID, id operation: UUID = UUID()) async -> CyberOperation {
        let name = (try? server(id))?.name
        return await services.operations.run(id: operation, module: .servers, action: "État du serveur", scope: name) { [self] _ in
            let s = try server(id)
            let health: ServerHealth
            do { health = try ServerHealth(parsing: await execute(ServerHealth.probeCommand, on: s).standardOutput) }
            catch {
                await recordFailure(error, of: s)
                throw error
            }
            guard s.modelContext != nil else { throw CyberError.notFound("serveur") } // supprimé pendant le contrôle
            try services.repository.store(health, for: s)
            for i in health.issues where i.severity >= .high {
                // Clé sans la valeur mesurée, pour ne pas répéter l'alerte à chaque variation.
                services.raise(SecurityEvent(module: .servers, severity: i.severity, title: s.name, detail: i.message, key: "server|\(s.uuid)|\(i.key)"))
            }
            services.onDataChange?()
            func percent(_ v: Double?) -> String { v.map { String(format: "%.0f %%", $0) } ?? "—" }
            return health.issues.first?.message ?? "CPU \(percent(health.cpuPercent)), RAM \(percent(health.memoryPercent))"
        }
    }
    /// Un serveur muet n'est pas un serveur sain. Rien n'est retenu quand l'échec ne vient pas de lui :
    /// opération arrêtée, iPhone hors ligne ou sur un autre réseau, empreinte qui attend d'être approuvée.
    private func recordFailure(_ error: any Error, of s: ServerRecord) async {
        switch error {
        case is CancellationError, SSHError.unknownHostKey: return
        case is SSHError, CyberError.malformedResponse: break
        default: return
        }
        guard !Task.isCancelled, await ConnectionMonitor.current()?.interface != ConnectionSnapshot.Interface.none, s.modelContext != nil else { return }
        let reason = error.localizedDescription
        if services.attempt({ try services.repository.storeFailure(reason, for: s) }) == true {
            services.raise(SecurityEvent(module: .servers, severity: .high, title: "\(s.name) ne répond plus", detail: reason, key: "server|\(s.uuid)|unreachable"))
        }
    }
    /// En arrière-plan, personne ne voit où est l'iPhone : un serveur local n'est interrogé que sur son réseau reconnu.
    func checkAll(inBackground: Bool = false) async {
        let list = ((try? services.repository.fetch(#Predicate<ServerRecord> { $0.trustedFingerprint != nil })) ?? []).map { ($0.uuid, $0.host) }
        for (id, host) in list where !Task.isCancelled {
            if inBackground, let target = try? AuthorizedScope.Target(parsing: host), let p = try? await services.presence(for: target) {
                guard case .confirmed = p else { continue }
            }
            await check(id)
        }
    }

    @discardableResult
    func run(_ commandID: String, service: String?, on id: UUID, confirmed: Bool, origin: Origin, id operation: UUID = UUID()) async -> CyberOperation {
        let command = ServerCommand.find(commandID), name = (try? server(id))?.name
        return await services.operations.run(id: operation, module: .servers, action: (command?.title ?? commandID) + (service.map { " : \($0)" } ?? ""), scope: name) { [self] _ in
            guard let command else { throw CyberError.notFound("commande") }
            let line = try command.render(service: service, confirmed: confirmed)
            if command.risk == .sensitive {
                switch origin {
                case .phone: try await services.gate.authenticate(reason: "\(command.title) sur \(name ?? "le serveur")")
                case .watch: guard try services.repository.settings().allowSensitiveFromWatch else { throw CyberError.permissionDenied("Actions sensibles depuis la montre désactivées dans Réglages.") }
                }
            }
            let s = try server(id), o = try await execute(line, on: s)
            let text = o.standardOutput + (o.standardError.isEmpty ? "" : "\n[stderr]\n" + o.standardError)
            if output.count >= 20 { output.removeAll() }
            output[operation] = text
            // Sans code de sortie (redémarrage), l'exécution ne peut être confirmée.
            guard let status = o.exitStatus else { return "Connexion fermée sans code de sortie : résultat à vérifier" }
            // `systemctl status` renvoie 3 pour un service arrêté : la sortie reste utile.
            return "Code de sortie \(status), \(text.split(separator: "\n").count) ligne(s)"
        }
    }
}

struct ServersView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \ServerRecord.name) private var servers: [ServerRecord]
    @State private var adding = false
    var body: some View {
        List {
            ForEach(servers) { s in
                NavigationLink { ServerView(server: s) } label: {
                    HStack {
                        let state = s.condition()
                        Image(systemName: state == .never || state == .stale ? "questionmark.circle" : state == .good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(state == .never || state == .stale ? CW.secondary : state == .good ? CW.green : CW.orange)
                        VStack(alignment: .leading) {
                            Text(s.name).font(.headline)
                            Text(state.issue ?? "\(s.user)@\(s.host):\(String(s.port))").font(.caption).foregroundStyle(CW.secondary)
                        }
                    }
                }.cyberRow()
            }
            RunningRow(module: .servers)
        }
        .overlay { if servers.isEmpty { ContentUnavailableView("Aucun serveur", systemImage: "server.rack", description: Text("Ajoutez un serveur Linux que vous administrez.")) } }
        .navigationTitle("Serveurs").cyberScreen()
        .refreshable { await app.servers.checkAll() }
        .toolbar { Button("Ajouter", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { ServerEditor() }
    }
}

struct ServerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let server: ServerRecord
    @State private var service = ""
    @State private var confirming: ServerCommand?
    @State private var result: CyberOperation?
    @State private var confirmDelete = false

    var body: some View {
        @Bindable var model = app.servers
        let metrics = server.metrics.sorted { $0.date < $1.date }.suffix(50)
        let health = metrics.last.flatMap { try? JSONDecoder().decode(ServerHealth.self, from: $0.health) }
        let busy = app.services.operations.isRunning(.servers)
        List {
            Section("État") {
                if let f = server.lastFailure {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Injoignable\(server.lastFailureAt.map { " " + $0.formatted(.relative(presentation: .named)) } ?? "")", systemImage: "exclamationmark.triangle.fill").foregroundStyle(CW.orange)
                        Text(f + (health == nil ? "" : " Les mesures ci-dessous datent du dernier contrôle réussi.")).font(.caption).foregroundStyle(CW.secondary)
                    }.cyberRow()
                }
                if let h = health {
                    if let c = h.cpuPercent { gauge("Processeur", c) }
                    if let m = h.memoryPercent { gauge("Mémoire", m) }
                    ForEach(h.disks) { gauge("Disque \($0.mount)", Double($0.usedPercent)) }
                    if let l = h.load1 { LabeledContent("Charge (1 min)", value: String(format: "%.2f", l)).cyberRow() }
                    if let u = h.uptimeSeconds { LabeledContent("En ligne depuis", value: Duration.seconds(u).formatted(.units(allowed: [.days, .hours, .minutes], maximumUnitCount: 2))).cyberRow() }
                    LabeledContent("Services en échec", value: h.failedUnits.map { $0.isEmpty ? "Aucun" : $0.joined(separator: ", ") } ?? "systemd absent").cyberRow()
                    LabeledContent("Mesuré", value: metrics.last!.date.formatted(.relative(presentation: .named))).cyberRow()
                } else { Text("Jamais interrogé").foregroundStyle(CW.secondary).cyberRow() }
                RunningRow(module: .servers)
                Button("Actualiser", systemImage: "arrow.clockwise") { Task { let o = await model.check(server.uuid); if o.status == .failed, model.trustRequest == nil { app.services.message = o.result } } }.disabled(busy).cyberRow()
            }
            if metrics.count > 1 {
                Section("Évolution") {
                    Chart(Array(metrics)) { m in
                        if let c = m.cpu { LineMark(x: .value("Date", m.date), y: .value("%", c), series: .value("Mesure", "CPU")).foregroundStyle(by: .value("Mesure", "CPU")) }
                        if let c = m.memory { LineMark(x: .value("Date", m.date), y: .value("%", c), series: .value("Mesure", "RAM")).foregroundStyle(by: .value("Mesure", "RAM")) }
                    }.chartForegroundStyleScale(["CPU": CW.green, "RAM": CW.orange]).chartYScale(domain: 0...100).frame(height: 160).cyberRow()
                }
            }
            Section("Commandes") {
                ForEach(ServerCommand.catalog.filter { !$0.takesService }) { command($0, busy) }
            }
            Section("Service") {
                TextField("Nom (ex. nginx)", text: $service).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced()).cyberRow()
                ForEach(ServerCommand.catalog.filter(\.takesService)) { command($0, busy || service.isEmpty) }
            }
            Section {
                Button("Copier la clé publique", systemImage: "key") {
                    app.services.attempt { UIPasteboard.general.string = try model.publicKey(of: server); app.services.message = "Clé publique copiée. Ajoutez-la à ~/.ssh/authorized_keys sur le serveur." }
                }.cyberRow()
                LabeledContent("Empreinte approuvée") { Text(server.trustedFingerprint ?? "Aucune").font(.caption.monospaced()) }.cyberRow()
                Button("Supprimer le serveur", systemImage: "trash", role: .destructive) { confirmDelete = true }.cyberRow()
            } header: { Text("Connexion") } footer: { Text("Les actions sensibles utilisent « sudo -n » : autorisez-les explicitement dans sudoers.") }
        }
        .navigationTitle(server.name).cyberScreen()
        .confirmationDialog(confirming.map { "\($0.title) sur \(server.name) ?" } ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming) { c in
            Button("Confirmer", role: .destructive) { run(c, confirmed: true) }
        } message: { c in Text((try? c.render(service: c.takesService ? service : nil)) ?? "Nom de service invalide") }
        .confirmationDialog("Supprimer \(server.name) et sa clé ?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { dismiss(); model.delete(server) }
        }
        .sheet(item: $model.trustRequest) { TrustView(request: $0) }
        .sheet(item: $result) { o in
            NavigationStack {
                ScrollView([.vertical, .horizontal]) {
                    Text(model.output[o.id] ?? o.result ?? "").font(.caption2.monospaced()).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(CW.background).navigationTitle(o.action).navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) { Label(o.result ?? "", systemImage: o.status.symbol).font(.caption).foregroundStyle(o.status.color).padding() }
            }
        }
    }
    private func gauge(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: String(format: "%.0f %%", value))
            ProgressView(value: min(value, 100), total: 100).tint(value >= 90 ? CW.red : value >= 75 ? CW.orange : CW.green)
        }.cyberRow().accessibilityElement(children: .combine)
    }
    private func command(_ c: ServerCommand, _ disabled: Bool) -> some View {
        Button { if c.risk == .sensitive { confirming = c } else { run(c, confirmed: false) } } label: {
            HStack { Label(c.title, systemImage: c.symbol); Spacer(); if c.risk == .sensitive { Text("Sensible").font(.caption2).foregroundStyle(CW.red) } }
        }.disabled(disabled).cyberRow()
    }
    private func run(_ c: ServerCommand, confirmed: Bool) {
        let s = c.takesService ? service : nil
        Task {
            let o = await app.servers.run(c.id, service: s, on: server.uuid, confirmed: confirmed, origin: .phone)
            if app.servers.trustRequest == nil && o.status != .cancelled { result = o }
        }
    }
}

struct TrustView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let request: ServersModel.TrustRequest
    var body: some View {
        NavigationStack {
            List {
                if let old = request.previous {
                    Section { Label("La clé de ce serveur a CHANGÉ. N'approuvez que si vous l'avez réinstallé vous-même.", systemImage: "exclamationmark.octagon.fill").foregroundStyle(CW.red) }
                    Section("Ancienne empreinte") { Text(old).font(.callout.monospaced()) }
                }
                Section { Text(request.fingerprint).font(.callout.monospaced()).textSelection(.enabled) } header: { Text("Empreinte reçue") } footer: {
                    Text("Comparez-la avec celle affichée sur la console du serveur par :\nssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub")
                }
                Button("Les empreintes correspondent, approuver", role: request.previous == nil ? nil : .destructive) { app.servers.trust(request); dismiss() }
            }
            .navigationTitle(request.server.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Refuser") { dismiss() } } }
        }
    }
}

struct ServerEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var user = ""
    @State private var importing = false
    @State private var pem = ""
    @State private var attested = false
    @State private var created: ServerRecord?
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                if let created {
                    Section { Text((try? app.servers.publicKey(of: created)) ?? "Clé indisponible").font(.caption.monospaced()).textSelection(.enabled) } header: { Text("Clé publique à installer") } footer: { Text("Ajoutez cette ligne à ~/.ssh/authorized_keys de \(created.user), puis actualisez le serveur.") }
                    Button("Copier", systemImage: "doc.on.doc") { UIPasteboard.general.string = try? app.servers.publicKey(of: created) }
                } else {
                    Section("Serveur") {
                        TextField("Nom", text: $name)
                        TextField("Adresse IP ou nom d'hôte", text: $host).keyboardType(.URL)
                        TextField("Port", text: $port).keyboardType(.numberPad)
                        TextField("Utilisateur", text: $user)
                    }.textInputAutocapitalization(.never).autocorrectionDisabled()
                    Section {
                        Toggle("Importer une clé existante", isOn: $importing)
                        if importing { TextField("-----BEGIN OPENSSH PRIVATE KEY-----", text: $pem, axis: .vertical).lineLimit(4...8).font(.caption2.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    } header: { Text("Clé") } footer: { Text("Par défaut, une clé Ed25519 dédiée est générée et conservée dans le trousseau de cet iPhone. Les mots de passe ne sont pas pris en charge.") }
                    Section { Toggle("J'administre ce serveur ou j'y suis explicitement autorisé", isOn: $attested) }
                }
                if let error { Text(error).foregroundStyle(CW.red) }
            }
            .navigationTitle("Nouveau serveur").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(created == nil ? "Annuler" : "Terminé") { dismiss() } }
                if created == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Créer") {
                            do {
                                created = try app.servers.add(name: name, host: host, port: Int(port) ?? 0, user: user, importedKey: importing ? pem : nil)
                                pem = ""; error = nil
                            } catch { self.error = error.localizedDescription }
                        }.disabled(!attested || host.isEmpty || user.isEmpty)
                    }
                }
            }
        }
    }
}
