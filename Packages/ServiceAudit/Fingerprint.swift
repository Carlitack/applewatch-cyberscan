import Foundation

/// Reconnaît produit et version dans les bannières. La bannière est déclarative : elle peut être modifiée.
public enum Fingerprint {
    /// motif (groupe 1 = version), éditeur et produit CPE, nom lisible.
    private static let rules: [(String, String, String, String)] = [
        (#"OpenSSH_([0-9][0-9.]*(?:p[0-9]+)?)"#, "openbsd", "openssh", "OpenSSH"),
        (#"dropbear_([0-9]{4}\.[0-9]+|[0-9.]+)"#, "dropbear_ssh_project", "dropbear_ssh", "Dropbear"),
        (#"vsFTPd ([0-9.]+)"#, "vsftpd_project", "vsftpd", "vsftpd"),
        (#"ProFTPD ([0-9.]+[a-z]?)"#, "proftpd", "proftpd", "ProFTPD"),
        (#"Apache/([0-9.]+)"#, "apache", "http_server", "Apache"),
        (#"\bnginx/([0-9.]+)"#, "f5", "nginx", "nginx"),
        (#"lighttpd/([0-9.]+)"#, "lighttpd", "lighttpd", "lighttpd"),
        (#"Microsoft-IIS/([0-9.]+)"#, "microsoft", "internet_information_services", "IIS"),
        (#"PHP/([0-9.]+)"#, "php", "php", "PHP"),
        (#"OpenSSL/([0-9.]+[a-z]?)"#, "openssl", "openssl", "OpenSSL"),
        (#"Exim ([0-9.]+)"#, "exim", "exim", "Exim"),
        (#"redis_version:([0-9.]+)"#, "redis", "redis", "Redis"),
        (#"([0-9]+\.[0-9]+\.[0-9]+)-MariaDB"#, "mariadb", "mariadb", "MariaDB"),
    ]
    private static let distributions = ["ubuntu", "debian", "raspbian", "deb9", "deb10", "deb11", "deb12", "deb13", "el7", "el8", "el9", "centos", "red hat", "fedora", "freebsd", "alpine"]

    public static func software(in text: String) -> [DetectedSoftware] {
        let lower = text.lowercased()
        let packaged = distributions.contains { lower.contains($0) }
        return rules.compactMap { pattern, vendor, product, title in
            first(pattern, in: text).map { DetectedSoftware(vendor: vendor, product: product, version: $0, title: "\(title) \($0)", isDistributionBuild: packaged) }
        }
    }
    static func first(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
    /// Texte affichable : les caractères de contrôle d'un service hostile ne doivent pas atteindre l'interface ni le rapport.
    static func printable(_ d: Data, limit: Int = 200) -> String {
        let s = String(decoding: d.prefix(limit * 4), as: UTF8.self).unicodeScalars
            .map { $0 == "\n" || $0 == "\r" || $0 == "\t" ? " " : $0.properties.generalCategory == .control || $0.properties.generalCategory == .format || $0.value == 0xFFFD ? "·" : String($0) }.joined()
        return String(s.split(separator: " ").joined(separator: " ").prefix(limit))
    }
}
