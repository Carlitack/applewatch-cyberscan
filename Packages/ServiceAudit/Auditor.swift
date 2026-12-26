import CyberCore
import Foundation
import OSINT
import PentestManager

/// Audit non destructif d'une machine du périmètre : identifie les services par leur réponse et relève leur configuration.
/// Aucun exploit, aucun essai de mot de passe, aucune écriture. Une à quelques connexions par port.
public struct ServiceAuditor: Sendable {
    /// Imprimantes : tout octet reçu y est imprimé. On n'y envoie rien.
    static let silentPorts: Set<UInt16> = Set(9100...9107).union([515])
    static let httpFirst: Set<UInt16> = [80, 631, 2375, 5984, 3000, 5000, 8000, 8080, 8081, 8123, 8888, 9200, 32400]
    static let tlsFirst: Set<UInt16> = [443, 636, 993, 995, 5001, 8006, 8009, 8443, 9443]
    public static let maxPorts = 64

    let transport: any AuditTransport
    let timeout: Duration
    public init(transport: any AuditTransport, timeout: Duration = .seconds(3)) { self.transport = transport; self.timeout = timeout }

    /// `accessChecks` : demande si FTP, MQTT et Redis répondent sans identifiants.
    public func audit(host: String, ports: [UInt16], accessChecks: Bool, policy: ScopePolicy,
                      progress: @escaping @Sendable (Double) async -> Void = { _ in }) async throws -> AuditReport {
        try policy.authorize(host: host)
        let ports = Array(Set(ports)).sorted()
        guard !ports.isEmpty else { throw CyberError.invalidInput("Aucun port ouvert connu : testez d'abord les ports.") }
        guard ports.count <= Self.maxPorts else { throw CyberError.invalidInput("\(Self.maxPorts) ports au maximum par audit.") }
        let start = Date()
        var results: [(AuditedService, [AuditFinding])] = []
        try await withThrowingTaskGroup(of: (AuditedService, [AuditFinding]).self) { group in
            var it = ports.makeIterator()
            func enqueue() {
                if let p = it.next() {
                    group.addTask { try Task.checkCancellation(); return await Session(auditor: self, host: host, port: p, accessChecks: accessChecks).run() }
                }
            }
            // Ménage les équipements fragiles (box, objets connectés).
            for _ in 0..<4 { enqueue() }
            while let r = try await group.next() {
                try Task.checkCancellation()
                results.append(r)
                await progress(Double(results.count) / Double(ports.count))
                enqueue()
            }
        }
        // Ne rien trouver sur une machine éteinte n'est pas un bon résultat.
        let contacted = results.compactMap(\.0.reached)
        guard contacted.isEmpty || contacted.contains(true) else {
            throw CyberError.unavailable("\(host) ne répond plus sur aucun des \(contacted.count) port(s) à auditer. Machine éteinte ou hors de portée : aucun résultat n'est conservé.")
        }
        return AuditReport(host: host, startedAt: start, finishedAt: Date(), accessChecks: accessChecks,
                           services: results.map(\.0).sorted { $0.port < $1.port },
                           findings: results.flatMap(\.1).sorted { ($1.severity, $0.port, $0.check) < ($0.severity, $1.port, $1.check) })
    }
}

private struct Session {
    let auditor: ServiceAuditor
    let host: String, port: UInt16, accessChecks: Bool
    var service: AuditedService
    var findings: [AuditFinding] = []

    init(auditor: ServiceAuditor, host: String, port: UInt16, accessChecks: Bool) {
        self.auditor = auditor; self.host = host; self.port = port; self.accessChecks = accessChecks
        service = AuditedService(port: port)
    }

    func run() async -> (AuditedService, [AuditFinding]) {
        var s = self
        await s.identify()
        return (s.service, s.findings)
    }

    // MARK: Identification

    private mutating func identify() async {
        if ServiceAuditor.silentPorts.contains(port) { service.name = "Impression (non sollicitée)"; return }
        switch port {
        case 445: await smb(); return
        case 3389: await rdp(); return
        case 1883: if accessChecks { await mqtt() }; return
        case 6379: if accessChecks { await redis() }; return
        case 11211: if accessChecks { await memcached() }; return
        case 53: await dns(); return
        case 554, 8554: await rtsp(); return
        case _ where ServiceAuditor.tlsFirst.contains(port): if await tls() { return }; _ = await http(tls: false); return
        case _ where ServiceAuditor.httpFirst.contains(port): if await http(tls: false) { return }; _ = await tls(); return
        default: break
        }
        // Écoute d'abord : beaucoup de services se présentent d'eux-mêmes.
        let greeting = await talk([Step { d in d.contains(0x0A) || d.count > 200 }]).first ?? Data()
        if greeting.isEmpty {
            if await http(tls: false) { return }
            _ = await tls()
            return
        }
        await greeted(greeting)
    }

    private mutating func greeted(_ d: Data) async {
        let text = String(decoding: d, as: UTF8.self)
        describe(d)
        if text.contains("SSH-") { await ssh() }
        else if text.hasPrefix("RFB ") { await vnc(text) }
        else if text.hasPrefix("220") {
            if port == 21 || (text.uppercased().contains("FTP") && !text.uppercased().contains("SMTP")) { await ftp() } else { await smtp() }
        }
        else if text.hasPrefix("* OK") { await mail("IMAP", ask: "a CAPABILITY\r\n", end: "a OK", upgrade: "STARTTLS") }
        else if text.hasPrefix("+OK") { await mail("POP3", ask: "CAPA\r\n", end: "\r\n.\r\n", upgrade: "STLS") }
        else if d.first == 0xFF {
            service.name = "Telnet"
            add("telnet", "Administration Telnet en clair", .networkExposure, .high, "Négociation Telnet reçue", "Désactiver Telnet et utiliser SSH.", "CWE-319")
        }
        else if d.count > 5, Array(d)[4] == 0x0A { mysql(d) }
        else if port == 23 {
            service.name = "Telnet"
            add("telnet", "Administration Telnet en clair", .networkExposure, .high, service.banner ?? "", "Désactiver Telnet et utiliser SSH.", "CWE-319")
        }
    }

    // MARK: Outils

    private mutating func talk(_ steps: [Step], tls: Bool = false) async -> [Data] {
        guard !Task.isCancelled else { return [] }
        guard let r = try? await auditor.transport.exchange(host: host, port: port, tls: tls, steps: steps, timeout: auditor.timeout) else {
            if service.reached == true { service.incomplete = true }
            service.reached = service.reached ?? false
            return []
        }
        service.reached = true
        return r
    }
    private mutating func fetch(_ path: String, _ tls: Bool) async -> HTTPReply? {
        await talk([HTTPReply.request(host, port, path: path)], tls: tls).first.flatMap(HTTPReply.init)
    }
    private mutating func describe(_ d: Data) {
        guard !d.isEmpty else { return }
        service.banner = Fingerprint.printable(d)
        merge(Fingerprint.software(in: String(decoding: d, as: UTF8.self)))
    }
    private mutating func merge(_ list: [DetectedSoftware]) { for s in list where !service.software.contains(s) { service.software.append(s) } }
    private mutating func add(_ check: String, _ title: String, _ c: PentestCategory, _ s: Severity, _ evidence: String, _ fix: String, _ ref: String) {
        findings.append(AuditFinding(check, port: port, title, c, s, evidence: evidence, recommendation: fix, reference: ref))
    }
    private static func line(_ d: Data) -> Bool { d.last == 0x0A }
    /// Fin d'une réponse FTP/SMTP : « 250 texte », sans tiret après le code.
    private static func reply(_ d: Data) -> Bool {
        guard line(d), let l = String(decoding: d, as: UTF8.self).split(whereSeparator: \.isNewline).last, l.utf8.count >= 3 else { return false }
        return l.prefix(3).allSatisfy(\.isNumber) && !l.dropFirst(3).hasPrefix("-")
    }

    // MARK: Protocoles

    private mutating func ssh() async {
        service.name = "SSH"
        let d = await talk([Step(SSHProbe.ident) { SSHProbe.algorithms($0) != nil }]).first ?? Data()
        let ident = String(decoding: d, as: UTF8.self).components(separatedBy: "\n").first { $0.hasPrefix("SSH-") }
        if ident?.hasPrefix("SSH-1.") == true, ident?.hasPrefix("SSH-1.99") == false {
            add("ssh-v1", "Protocole SSH 1 obsolète", .configuration, .high, Fingerprint.printable(Data((ident ?? "").utf8)), "Imposer SSH 2.", "CWE-327")
        }
        guard let a = SSHProbe.algorithms(d) else { service.incomplete = true; return }
        if SSHProbe.terrapin(a) {
            add("ssh-terrapin", "SSH sans protection Terrapin", .configuration, .medium, "« kex-strict-s-v00@openssh.com » absent avec un chiffrement concerné (CVE-2023-48795)", "Mettre à jour le serveur SSH, ou retirer ChaCha20-Poly1305 et les couples CBC avec MAC « etm ».", "CWE-354")
        }
        let weak = SSHProbe.weak(a)
        if !weak.isEmpty {
            add("ssh-weak", "Algorithmes SSH affaiblis acceptés", .configuration, weak.contains { $0.contains("group1-") || $0.hasPrefix("arcfour") || $0 == "none" || $0 == "ssh-dss" } ? .medium : .low,
                "Proposés par le serveur : " + weak.joined(separator: ", "), "Les retirer de KexAlgorithms, HostKeyAlgorithms, Ciphers et MACs dans sshd_config.", "CWE-327")
        }
    }

    private mutating func vnc(_ greeting: String) async {
        service.name = "VNC"
        let old = greeting.hasPrefix("RFB 003.003")
        let r = await talk([Step { Self.line($0) }, Step(old ? "RFB 003.003\n" : "RFB 003.008\n") { d in
            old ? d.count >= 4 : d.first.map { d.count > Int($0) } ?? false
        }])
        guard r.count > 1, let first = r[1].first else { service.incomplete = true; return }
        let b = Array(r[1])
        // On lit les méthodes proposées sans en choisir aucune.
        let types = old ? (b.count >= 4 ? [b[3]] : []) : Array(b.dropFirst().prefix(Int(first)))
        if types.contains(1) {
            add("vnc-open", "Écran partagé sans mot de passe", .authentication, .critical, "Le serveur VNC propose la méthode « None »", "Exiger une authentification et n'ouvrir VNC qu'à travers SSH ou un VPN.", "CWE-306")
        } else if types.contains(2) {
            add("vnc-weak", "Authentification VNC historique", .authentication, .medium, "Méthode « VNC Authentication » (DES, 8 caractères), session non chiffrée", "Faire passer VNC par SSH ou un VPN.", "CWE-326")
        }
    }

    private mutating func ftp() async {
        service.name = "FTP"
        var steps = [Step(until: Self.reply), Step("AUTH TLS\r\n", until: Self.reply)]
        let secure = await talk(steps)
        // Sans réponse à AUTH TLS, rien ne permet de conclure dans un sens ni dans l'autre.
        if secure.count < 2 || !Self.reply(secure[1]) { service.incomplete = true }
        else if !secure[1].starts(with: Data("234".utf8)) {
            add("ftp-clear", "FTP sans chiffrement", .networkExposure, .medium, "AUTH TLS : " + Fingerprint.printable(secure[1]), "Remplacer par SFTP, ou activer FTPS et refuser les connexions en clair.", "CWE-319")
        }
        guard accessChecks else { return }
        steps = [Step(until: Self.reply), Step("USER anonymous\r\n", until: Self.reply), Step("PASS audit@example.invalid\r\n", until: Self.reply), Step("QUIT\r\n", until: Self.reply)]
        let r = await talk(steps)
        if r.count < 2 { service.incomplete = true }
        if r.dropFirst().prefix(2).contains(where: { $0.starts(with: Data("230".utf8)) }) {
            add("ftp-anon", "Accès FTP anonyme", .authentication, .high, "Connexion « anonymous » acceptée (230). Aucun fichier listé.", "Désactiver le compte anonyme, ou vérifier que le contenu est public et en lecture seule.", "CWE-306")
        }
    }

    private mutating func smtp() async {
        service.name = "SMTP"
        let r = await talk([Step(until: Self.reply), Step("EHLO audit.invalid\r\n", until: Self.reply), Step("QUIT\r\n", until: Self.reply)])
        guard r.count > 1, r[1].starts(with: Data("250".utf8)) else { service.incomplete = true; return }
        let caps = String(decoding: r[1], as: UTF8.self).uppercased()
        if !caps.contains("STARTTLS") {
            add("smtp-clear", "Messagerie sans chiffrement", .networkExposure, caps.contains("AUTH ") ? .high : .medium, "STARTTLS absent des capacités EHLO", "Activer STARTTLS et le rendre obligatoire avant authentification.", "CWE-319")
        }
    }

    private mutating func mail(_ name: String, ask: String, end: String, upgrade: String) async {
        service.name = name
        let r = await talk([Step { Self.line($0) }, Step(ask) { String(decoding: $0, as: UTF8.self).contains(end) }])
        guard r.count > 1, !r[1].isEmpty else { service.incomplete = true; return }
        if !String(decoding: r[1], as: UTF8.self).uppercased().contains(upgrade) {
            add("mail-clear", "\(name) sans chiffrement", .networkExposure, .medium, "\(upgrade) absent des capacités annoncées", "Activer \(upgrade) ou n'exposer que la version TLS.", "CWE-319")
        }
    }

    private mutating func mysql(_ d: Data) {
        let version = d.dropFirst(5).prefix { $0 != 0 }
        guard let v = String(bytes: version, encoding: .utf8), v.first?.isNumber == true else { return }
        service.name = "MySQL / MariaDB"
        if !v.contains("MariaDB"), let n = Fingerprint.first(#"^([0-9]+\.[0-9]+\.[0-9]+)"#, in: v) {
            merge([DetectedSoftware(vendor: "oracle", product: "mysql", version: n, title: "MySQL \(n)", isDistributionBuild: v.contains("ubuntu") || v.contains("deb"))])
        }
        add("db-exposed", "Base de données joignable depuis le réseau", .networkExposure, .medium, "MySQL répond : \(Fingerprint.printable(Data(version), limit: 60))", "Écouter sur 127.0.0.1 ou filtrer par pare-feu.", "CWE-668")
    }

    private mutating func redis() async {
        let d = await talk([Step("PING\r\n", until: Self.line)]).first ?? Data()
        let t = String(decoding: d, as: UTF8.self)
        guard t.hasPrefix("+PONG") || t.hasPrefix("-") else { return }
        service.name = "Redis"
        describe(d)
        guard t.hasPrefix("+PONG") else { return }
        describe(await talk([Step("INFO server\r\n") { $0.count > 400 && Self.line($0) }]).first ?? Data())
        add("redis-open", "Redis sans authentification", .authentication, .critical, "PING accepté sans mot de passe", "Activer requirepass ou les ACL, protected-mode, et écouter sur 127.0.0.1.", "CWE-306")
    }

    private mutating func memcached() async {
        let t = String(decoding: await talk([Step("version\r\n", until: Self.line)]).first ?? Data(), as: UTF8.self)
        guard t.hasPrefix("VERSION ") else { return }
        service.name = "Memcached"
        service.banner = Fingerprint.printable(Data(t.utf8))
        add("memcached-open", "Memcached sans authentification", .authentication, .high, service.banner ?? "", "Écouter sur 127.0.0.1 et filtrer le port 11211.", "CWE-306")
    }

    private mutating func dns() async {
        guard let v = await talk([Step(DNSProbe.versionQuery, until: DNSProbe.isComplete)]).first.flatMap(DNSProbe.version) else { return }
        service.name = "DNS"
        guard !v.isEmpty else { return }
        service.banner = v
        add("dns-version", "Version du serveur DNS divulguée", .reconnaissance, .info, "version.bind : \(v)", "Masquer la version (option « version » de BIND, « hide-version » d'Unbound).", "CWE-200")
    }

    private mutating func rtsp() async {
        let end: @Sendable (Data) -> Bool = { $0.firstRange(of: Data("\r\n\r\n".utf8)) != nil }
        var steps = [Step("OPTIONS rtsp://\(host):\(port)/ RTSP/1.0\r\nCSeq: 1\r\n\r\n", until: end)]
        if accessChecks { steps.append(Step("DESCRIBE rtsp://\(host):\(port)/ RTSP/1.0\r\nCSeq: 2\r\nAccept: application/sdp\r\n\r\n", until: end)) }
        let r = await talk(steps)
        guard let first = r.first, first.starts(with: Data("RTSP/".utf8)) else { return }
        service.name = "RTSP (vidéo)"
        describe(first)
        if r.count > 1, String(decoding: r[1].prefix(12), as: UTF8.self).hasPrefix("RTSP/1.0 200") {
            add("rtsp-open", "Flux vidéo décrit sans mot de passe", .authentication, .high, "DESCRIBE accepté (200). Aucune image lue.", "Exiger une authentification sur la caméra et l'isoler du réseau principal.", "CWE-306")
        }
    }

    private mutating func mqtt() async {
        let r = await talk([Step(MQTTProbe.connect) { $0.count >= 4 }, Step(MQTTProbe.disconnect) { _ in true }])
        guard let c = r.first.flatMap(MQTTProbe.code) else { return }
        service.name = "MQTT"
        add("mqtt-clear", "MQTT sans chiffrement", .networkExposure, .medium, "Le courtier répond en clair", "Utiliser MQTT sur TLS (8883).", "CWE-319")
        if c == 0 { add("mqtt-anon", "Courtier MQTT ouvert sans identifiants", .authentication, .high, "CONNECT anonyme accepté (code 0). Aucun abonnement effectué.", "Désactiver allow_anonymous et créer des comptes avec ACL.", "CWE-306") }
    }

    private mutating func smb() async {
        if let s = await talk([Step(SMBProbe.smb2, until: SMBProbe.isComplete)]).first.flatMap(SMBProbe.smb2) {
            service.name = "SMB \(String(s.dialect >> 8, radix: 16)).\(String(s.dialect >> 4 & 0xF, radix: 16))"
            if !s.signingRequired {
                add("smb-signing", "Signature SMB non exigée", .configuration, .medium, "Signature proposée mais facultative (négociation SMB2)", "Exiger la signature SMB pour empêcher le relais NTLM.", "CWE-347")
            }
        }
        if let d = await talk([Step(SMBProbe.smb1, until: SMBProbe.isComplete)]).first, SMBProbe.acceptsSMB1(d) {
            service.name = service.name ?? "SMB"
            add("smb1", "SMB 1 activé", .configuration, .high, "Dialecte « NT LM 0.12 » accepté", "Désactiver SMB 1, abandonné par Microsoft.", "CWE-477")
        }
    }

    private mutating func rdp() async {
        guard let a = await talk([Step(RDPProbe.request) { $0.count >= 4 && $0.count >= Int(Array($0)[3]) }]).first.flatMap(RDPProbe.parse) else { return }
        service.name = "RDP"
        switch a {
        case .nlaRequired: break
        case .tlsWithoutNLA: add("rdp-nla", "Bureau à distance sans authentification préalable (NLA)", .authentication, .medium, "TLS accepté sans CredSSP", "Exiger l'authentification au niveau du réseau.", "CWE-306")
        case .legacy: add("rdp-legacy", "Bureau à distance avec chiffrement historique", .configuration, .high, "Le serveur refuse TLS ou ne le négocie pas", "Imposer TLS et NLA.", "CWE-326")
        }
    }

    private mutating func tls() async -> Bool {
        var answered = false
        for v in TLSProbe.versions {
            let hello = TLSProbe.hello(version: v.code, ciphers: TLSProbe.common, host: host)
            let r = TLSProbe.parse(await talk([Step(hello) { let p = TLSProbe.parse($0); return p.alert || p.finished }]).first ?? Data())
            answered = answered || r.isTLS
            if r.version == v.code {
                service.tls.append(v.name)
                if let c = r.certificate.flatMap({ try? CertificateInfo(der: $0) }) { service.certificate = c }
            }
        }
        let modern = TLSProbe.parse(await talk([Step(TLSProbe.hello13(host: host)) { let p = TLSProbe.parse($0); return p.alert || p.version != nil }]).first ?? Data())
        if modern.selected == 0x0304 { service.tls.append("TLS 1.3") }
        guard answered || modern.isTLS else { return false }
        service.name = "TLS"
        // Que des refus : c'est bien du TLS, mais aucune version n'est prouvée.
        if service.tls.isEmpty { service.incomplete = true }
        let old = service.tls.filter { $0 != "TLS 1.2" && $0 != "TLS 1.3" }
        if !old.isEmpty {
            add("tls-old", "Versions TLS obsolètes acceptées", .configuration, old.contains("SSL 3.0") ? .high : .medium, "Négociées : " + old.joined(separator: ", "), "N'autoriser que TLS 1.2 et 1.3 (RFC 8996).", "CWE-327")
        }
        let weak = TLSProbe.parse(await talk([Step(TLSProbe.hello(version: 0x0303, ciphers: TLSProbe.weak, host: host)) { let p = TLSProbe.parse($0); return p.alert || p.version != nil }]).first ?? Data())
        if let c = weak.cipher, TLSProbe.weak.contains(c) {
            add("tls-weak", "Chiffrement TLS faible accepté", .configuration, .medium, String(format: "Suite 0x%04X choisie parmi NULL, export, anonyme, RC4, DES et 3DES", c), "Retirer ces suites de la configuration.", "CWE-327")
        }
        if let c = service.certificate {
            let days = c.daysRemaining()
            if days < 0 { add("cert-expired", "Certificat expiré", .configuration, .medium, "Expiré depuis \(-days) jour(s) : \(Fingerprint.printable(Data(c.subject.utf8)))", "Renouveler le certificat.", "CWE-298") }
            else if days < 30 { add("cert-soon", "Certificat bientôt expiré", .configuration, .low, "\(days) jour(s) restants", "Automatiser le renouvellement.", "CWE-298") }
            if c.subject == c.issuer { add("cert-self", "Certificat auto-signé", .configuration, .low, Fingerprint.printable(Data(c.subject.utf8)), "Utiliser une autorité reconnue ou interne déployée sur les postes.", "CWE-295") }
        }
        if ![636, 993, 995].contains(port) { _ = await http(tls: true) }
        return true
    }

    private mutating func http(tls: Bool) async -> Bool {
        guard let d = await talk([HTTPReply.request(host, port)], tls: tls).first, let r = HTTPReply(d) else { return false }
        // Un port HTTPS répond souvent « 400 » en clair à une requête HTTP : sans ce second essai, son TLS ne serait jamais audité.
        if !tls, r.status == 400, await self.tls() { return true }
        service.name = tls ? "HTTPS" : "HTTP"
        let server = r.values("server") + r.values("x-powered-by")
        service.banner = Fingerprint.printable(Data((["HTTP \(r.status)"] + server + [r.title ?? ""]).filter { !$0.isEmpty }.joined(separator: " · ").utf8))
        merge(Fingerprint.software(in: server.joined(separator: " ")))
        if !service.software.isEmpty {
            add("http-version", "Version du serveur divulguée", .reconnaissance, .info, server.joined(separator: " · "), "Masquer la version (server_tokens off, ServerTokens Prod, expose_php Off).", "CWE-200")
        }
        if r.body.contains("You Know, for Search"), let v = Fingerprint.first(#""number"\s*:\s*"([0-9.]+)""#, in: r.body) {
            service.name = "Elasticsearch"
            merge([DetectedSoftware(vendor: "elastic", product: "elasticsearch", version: v, title: "Elasticsearch \(v)", isDistributionBuild: false)])
            add("elastic-open", "Elasticsearch sans authentification", .authentication, .critical, "L'API répond sans identifiants (version \(v))", "Activer la sécurité X-Pack et filtrer le port.", "CWE-306")
            return true
        }
        if port == 2375, let v = await fetch("/version", tls), v.status == 200, v.body.contains("\"ApiVersion\"") {
            service.name = "API Docker"
            add("docker-open", "API Docker ouverte", .authentication, .critical, "GET /version accepté sans certificat client. Cette API donne le contrôle de la machine.", "Ne pas exposer l'API, ou imposer TLS mutuel (2376).", "CWE-306")
            return true
        }
        if r.body.contains("\"couchdb\":\"Welcome\"") {
            service.name = "CouchDB"
            add("db-exposed", "Base de données joignable depuis le réseau", .networkExposure, .medium, "CouchDB répond à la racine", "Écouter sur 127.0.0.1 ou filtrer par pare-feu.", "CWE-668")
        }
        // Le contenu est vérifié : beaucoup d'applications répondent 200 à toute adresse.
        let git = await fetch("/.git/HEAD", tls), status = await fetch("/server-status", tls)
        if git == nil || status == nil { service.incomplete = true }
        if let g = git, g.status == 200, g.body.hasPrefix("ref: refs/") {
            add("http-git", "Dépôt Git exposé", .configuration, .high, "GET /.git/HEAD : " + Fingerprint.printable(Data(g.body.utf8), limit: 80), "Bloquer l'accès à /.git et renouveler les secrets présents dans l'historique.", "CWE-527")
        }
        if let s = status, s.status == 200, s.body.contains("Apache Server Status") {
            add("http-status", "Page d'état Apache publique", .configuration, .medium, "GET /server-status accepté : requêtes et adresses des clients visibles", "Restreindre mod_status à l'administration (Require local).", "CWE-200")
        }
        let basic = r.values("www-authenticate").contains { $0.lowercased().hasPrefix("basic") }
        let form = Fingerprint.first(#"<input[^>]*type\s*=\s*["']?(password)"#, in: r.body) != nil
        if !tls && (basic || form) {
            add("http-login", "Identifiants transmis en clair", .authentication, .high, basic ? "HTTP 401, authentification Basic sans TLS" : "Formulaire avec mot de passe servi en HTTP", "Servir l'interface en HTTPS et rediriger HTTP.", "CWE-319")
        }
        if r.title?.hasPrefix("Index of") == true || r.body.contains("Directory listing for /") {
            add("http-listing", "Contenu du dossier listé", .configuration, .low, "Titre : \(Fingerprint.printable(Data((r.title ?? "").utf8)))", "Désactiver l'index automatique (autoindex off, Options -Indexes).", "CWE-548")
        }
        let cookies = r.values("set-cookie").filter { c in let l = c.lowercased(); return !l.contains("httponly") || (tls && !l.contains("; secure") && !l.contains(";secure")) }
        if !cookies.isEmpty {
            // Le nom seulement : la valeur peut être une session.
            let names = cookies.map { String($0.prefix { $0 != "=" }) }
            add("http-cookie", "Cookies insuffisamment protégés", .application, .low, "Sans HttpOnly ou Secure : " + Fingerprint.printable(Data(names.joined(separator: ", ").utf8)), "Ajouter HttpOnly, Secure et SameSite.", "CWE-1004")
        }
        if r.status == 200, r.body.lowercased().contains("<html") {
            var missing: [String] = []
            let csp = r.values("content-security-policy").joined().lowercased()
            if tls, r.values("strict-transport-security").isEmpty { missing.append("Strict-Transport-Security") }
            if csp.isEmpty { missing.append("Content-Security-Policy") }
            if r.values("x-content-type-options").isEmpty { missing.append("X-Content-Type-Options") }
            if r.values("x-frame-options").isEmpty, !csp.contains("frame-ancestors") { missing.append("X-Frame-Options") }
            if !missing.isEmpty { add("http-headers", "En-têtes de protection absents", .application, .low, missing.joined(separator: ", "), "Les ajouter à la configuration du serveur.", "CWE-693") }
        }
        return true
    }
}
