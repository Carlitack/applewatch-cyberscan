import CyberCore
import Foundation

/// Catalogue fermé : la montre et l'app n'envoient jamais de texte libre au shell.
public struct ServerCommand: Identifiable, Sendable, Equatable {
    public enum Risk: String, Sendable { case readOnly, sensitive }
    public let id: String
    public let title: String
    public let symbol: String
    public let risk: Risk
    /// Exige un nom de service.
    public let takesService: Bool
    let template: String

    public func render(service: String? = nil) throws -> String {
        guard takesService else { return template }
        guard let s = service, s.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9@._\-]{0,99}/) != nil else {
            throw CyberError.invalidInput("Nom de service invalide.")
        }
        return template.replacingOccurrences(of: "{service}", with: s)
    }

    /// Dernier verrou avant exécution : une action sensible sans confirmation est refusée.
    public func render(service: String?, confirmed: Bool) throws -> String {
        guard risk == .readOnly || confirmed else { throw CyberError.confirmationRequired(title) }
        return try render(service: service)
    }

    public static let catalog: [ServerCommand] = [
        .init(id: "uptime", title: "Charge et disponibilité", symbol: "clock", risk: .readOnly, takesService: false, template: "uptime"),
        .init(id: "logs", title: "Journal système (100 lignes)", symbol: "doc.text", risk: .readOnly, takesService: false,
              template: "journalctl -n 100 --no-pager -o short-iso 2>/dev/null || tail -n 100 /var/log/syslog"),
        .init(id: "errors", title: "Erreurs du jour", symbol: "exclamationmark.triangle", risk: .readOnly, takesService: false,
              template: "journalctl -p err --since today -n 100 --no-pager -o short-iso"),
        .init(id: "auth", title: "Connexions récentes", symbol: "person.badge.key", risk: .readOnly, takesService: false, template: "last -n 20"),
        .init(id: "ports", title: "Ports en écoute", symbol: "point.3.connected.trianglepath.dotted", risk: .readOnly, takesService: false, template: "ss -tuln"),
        .init(id: "failed", title: "Services en échec", symbol: "xmark.octagon", risk: .readOnly, takesService: false, template: "systemctl --failed --no-pager --plain"),
        .init(id: "service.status", title: "État d'un service", symbol: "gearshape", risk: .readOnly, takesService: true, template: "systemctl status --no-pager -n 30 -- {service}"),
        .init(id: "service.logs", title: "Journal d'un service", symbol: "doc.text.magnifyingglass", risk: .readOnly, takesService: true, template: "journalctl -u {service} -n 100 --no-pager -o short-iso"),
        .init(id: "service.restart", title: "Redémarrer un service", symbol: "arrow.clockwise", risk: .sensitive, takesService: true, template: "sudo -n systemctl restart -- {service}"),
        .init(id: "reboot", title: "Redémarrer le serveur", symbol: "power", risk: .sensitive, takesService: false, template: "sudo -n systemctl reboot"),
    ]
    public static func find(_ id: String) -> ServerCommand? { catalog.first { $0.id == id } }
}

public struct ServerHealth: Codable, Sendable, Equatable {
    public struct Disk: Codable, Sendable, Equatable, Identifiable {
        public var id: String { mount }
        public let mount: String
        public let totalKB: Int
        public let usedPercent: Int
    }
    public var hostname: String?
    public var cpuPercent: Double?
    public var memoryPercent: Double?
    public var memoryTotalMB: Int?
    public var load1: Double?
    public var uptimeSeconds: Double?
    public var disks: [Disk] = []
    /// nil si systemd est absent.
    public var failedUnits: [String]?

    /// Une seule commande en lecture seule ; chaque section est délimitée pour une analyse sans ambiguïté.
    public static let probeCommand = """
    export LC_ALL=C; echo '#host'; hostname; echo '#cpu1'; head -n1 /proc/stat; sleep 1; echo '#cpu2'; head -n1 /proc/stat; \
    echo '#mem'; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo; echo '#load'; cat /proc/loadavg; echo '#uptime'; cat /proc/uptime; \
    echo '#disk'; df -Pk 2>/dev/null; \
    if [ -d /run/systemd/system ]; then echo '#units'; systemctl --failed --no-legend --plain 2>/dev/null; fi; true
    """

    public init(parsing output: String) throws {
        var sections: [String: [String]] = [:], current = ""
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#") { current = String(line.dropFirst()); sections[current] = [] } else { sections[current, default: []].append(line) }
        }
        func fields(_ s: String?) -> [Substring] { s?.split(separator: " ", omittingEmptySubsequences: true) ?? [] }
        /// Mesure annoncée par le serveur : écartée si elle est négative, infinie ou démesurée.
        func number(_ s: Substring?, limit: Double = 1e15) -> Double? { s.flatMap { Double($0) }.flatMap { (0...limit).contains($0) ? $0 : nil } }
        guard sections["mem"]?.isEmpty == false || sections["cpu1"]?.isEmpty == false else {
            throw CyberError.malformedResponse("serveur (Linux avec /proc requis)")
        }
        hostname = sections["host"]?.first

        // user nice system idle iowait irq softirq steal
        let a = fields(sections["cpu1"]?.first).dropFirst().prefix(8).compactMap { number($0) }
        let b = fields(sections["cpu2"]?.first).dropFirst().prefix(8).compactMap { number($0) }
        if a.count >= 5, a.count == b.count {
            let total = b.reduce(0, +) - a.reduce(0, +), idle = (b[3] + b[4]) - (a[3] + a[4])
            if total > 0 { cpuPercent = min(max((total - idle) / total * 100, 0), 100) }
        }
        var mem: [String: Double] = [:]
        for l in sections["mem"] ?? [] {
            let f = fields(l)
            if f.count >= 2, let v = number(f[1]) { mem[String(f[0].dropLast())] = v }
        }
        if let t = mem["MemTotal"], t > 0 {
            memoryTotalMB = Int(t / 1024)
            if let av = mem["MemAvailable"] { memoryPercent = min(max((t - av) / t * 100, 0), 100) }
        }
        load1 = number(fields(sections["load"]?.first).first)
        uptimeSeconds = number(fields(sections["uptime"]?.first).first, limit: 1e10)
        // `df` sort en erreur dès qu'un seul montage est illisible, alors que le reste est bon : son code de retour est ignoré.
        var seen: Set<String> = []
        disks = (sections["disk"] ?? []).compactMap { l in
            let f = fields(l)
            guard f.count >= 6, let total = Int(f[1]), total > 0, let p = Int(f[4].dropLast()), (0...100).contains(p) else { return nil }
            let mount = f[5...].joined(separator: " ")
            guard Self.isStorage(device: String(f[0]), mount: mount), seen.insert(mount).inserted else { return nil }
            return Disk(mount: mount, totalKB: total, usedPercent: p)
        }
        failedUnits = sections["units"].map { $0.compactMap { fields($0).first.map(String.init) } }
    }

    /// Un vrai volume, ZFS (« rpool/ROOT ») et réseau compris. Ni mémoire, ni image en lecture seule, toujours pleine par nature.
    static func isStorage(device: String, mount: String) -> Bool {
        if device == "overlay" { return mount == "/" }                    // conteneur : son seul volume
        if ["tmpfs", "devtmpfs", "udev", "none", "shm", "squashfs", "efivarfs", "ramfs", "Filesystem"].contains(device) { return false }
        if device.hasPrefix("/dev/loop") || device.hasPrefix("/dev/sr") { return false }
        return !["/snap/", "/var/lib/snapd/", "/dev/", "/proc/", "/sys/", "/run/"].contains { (mount + "/").hasPrefix($0) }
    }

    /// Seuils documentés dans SPECIFICATIONS.md.
    /// `key` désigne la même anomalie d'un contrôle à l'autre, même si la valeur mesurée change.
    public var issues: [(key: String, severity: Severity, message: String)] {
        var out: [(String, Severity, String)] = []
        for d in disks where d.usedPercent >= 85 { out.append(("disk|\(d.mount)", d.usedPercent >= 95 ? .critical : .high, "Disque \(d.mount) rempli à \(d.usedPercent) %")) }
        if let m = memoryPercent, m >= 90 { out.append(("memory", .high, String(format: "Mémoire utilisée à %.0f %%", m))) }
        if let c = cpuPercent, c >= 95 { out.append(("cpu", .medium, String(format: "Processeur à %.0f %%", c))) }
        if let u = failedUnits, !u.isEmpty { out.append(("units", .high, "Services en échec : \(u.prefix(3).joined(separator: ", "))\(u.count > 3 ? "…" : "")")) }
        return out
    }
}
