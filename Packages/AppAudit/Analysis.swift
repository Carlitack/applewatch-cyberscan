import CyberCore
import Foundation
import PentestManager

/// Constat d'analyse statique, rattaché au référentiel OWASP MASVS / MASTG.
public struct AppFinding: Codable, Sendable, Identifiable, Equatable {
    public var id: String { check }
    public let check: String
    public let title: String
    public let category: PentestCategory
    public let severity: Severity
    public let detail: String
    public let recommendation: String
    /// Identifiant MASVS et test MASTG associés.
    public let masvs: String
    public init(_ check: String, _ title: String, _ category: PentestCategory, _ severity: Severity, _ detail: String, _ recommendation: String, _ masvs: String) {
        self.check = check; self.title = title; self.category = category; self.severity = severity
        self.detail = detail; self.recommendation = recommendation; self.masvs = masvs
    }
}

public struct AppReport: Codable, Sendable, Equatable {
    public let name: String
    public let bundleID: String
    public let version: String
    public let minimumOS: String
    public let architectures: [String]
    public let isEncrypted: Bool
    public let isPIE: Bool
    public let hasStackProtection: Bool
    public let usesARC: Bool
    public let isCodeSigned: Bool
    public let linkedDylibs: [String]
    public let instrumentation: [String]
    public let permissions: [String: String]
    public let urlSchemes: [String]
    public let findings: [AppFinding]
    public let date: Date
    public init(name: String, bundleID: String, version: String, minimumOS: String, architectures: [String], isEncrypted: Bool,
                isPIE: Bool, hasStackProtection: Bool, usesARC: Bool, isCodeSigned: Bool, linkedDylibs: [String],
                instrumentation: [String], permissions: [String: String], urlSchemes: [String], findings: [AppFinding], date: Date) {
        self.name = name; self.bundleID = bundleID; self.version = version; self.minimumOS = minimumOS; self.architectures = architectures
        self.isEncrypted = isEncrypted; self.isPIE = isPIE; self.hasStackProtection = hasStackProtection; self.usesARC = usesARC
        self.isCodeSigned = isCodeSigned; self.linkedDylibs = linkedDylibs; self.instrumentation = instrumentation
        self.permissions = permissions; self.urlSchemes = urlSchemes; self.findings = findings; self.date = date
    }
}

public enum AppAnalyzer {
    /// Analyse un .ipa : en-têtes Mach-O, Info.plist, droits. Aucune exécution, aucune modification.
    public static func analyze(_ data: [UInt8], date: Date = Date()) throws -> AppReport {
        let app = try IPA.extract(data)
        let info = app.infoPlist
        let images = MachO.images(app.executable)
        let main = images.first { $0.architecture.hasPrefix("arm64") } ?? images.first
        var findings: [AppFinding] = []
        func add(_ f: AppFinding) { findings.append(f) }

        // MASVS-RESILIENCE : protections de compilation.
        if let m = main {
            if !m.isPIE { add(.init("pie", "Exécutable sans PIE", .application, .medium, "L'ASLR complète suppose un binaire PIE (MH_PIE absent).", "Compiler avec -fPIE / Generate Position-Dependent Code = No.", "MASVS-CODE · MASTG-TEST-0228")) }
            if !m.hasStackProtection { add(.init("canary", "Protection de pile non détectée", .application, .low, "Aucun symbole « stack_chk ». Attendu si l'app est écrite uniquement en Swift ; un défaut si elle contient du C, C++ ou Objective-C.", "Activer -fstack-protector-all pour le code C et Objective-C.", "MASVS-CODE · MASTG-TEST-0229")) }
            if !m.usesARC { add(.init("arc", "ARC non détecté", .application, .low, "Aucun symbole de comptage de références automatique : gestion mémoire manuelle, source d'usage-après-libération.", "Compiler en ARC.", "MASVS-CODE · MASTG-TEST-0230")) }
            if m.allowsStackExecution { add(.init("nx", "Pile exécutable", .application, .high, "MH_ALLOW_STACK_EXECUTION présent.", "Retirer -allow_stack_execute.", "MASVS-CODE")) }
            if !m.isEncrypted { add(.init("fairplay", "Binaire non chiffré", .reconnaissance, .info, "cryptid = 0 : le code peut être lu et désassemblé (normal hors App Store).", "Information de reconnaissance ; pas une faille pour un build de test.", "—")) }
            if m.hasGetenvOrSystem { add(.init("libc", "Appels système sensibles liés", .application, .low, "Importe system/popen/getenv : à auditer s'ils reçoivent des entrées externes.", "Vérifier qu'aucune donnée non fiable n'atteint ces appels.", "MASVS-CODE")) }
            if !m.instrumentation.isEmpty { add(.init("gadget", "Outil d'instrumentation embarqué", .application, .high, "Dépendances : \(m.instrumentation.joined(separator: ", ")). Normal pour un build de test, à proscrire en production.", "Retirer Frida/Substrate des builds distribués.", "MASVS-RESILIENCE")) }
        }
        if images.isEmpty { add(.init("macho", "Exécutable illisible", .application, .info, "L'en-tête Mach-O n'a pas pu être lu : les protections de compilation n'ont pas été vérifiées.", "Vérifier que le fichier est bien une app iOS.", "—")) }

        // MASVS-NETWORK : App Transport Security.
        let ats = info["NSAppTransportSecurity"] as? [String: Any] ?? [:]
        // iOS 10 et suivants ignorent la clé globale dès qu'une de ces clés plus précises est présente, quelle que soit sa valeur.
        let precise = ["NSAllowsArbitraryLoadsForMedia", "NSAllowsArbitraryLoadsInWebContent", "NSAllowsLocalNetworking"].filter { ats[$0] != nil }
        if ats["NSAllowsArbitraryLoads"] as? Bool == true {
            if precise.isEmpty {
                add(.init("ats", "HTTP en clair autorisé partout", .networkExposure, .high, "NSAllowsArbitraryLoads = true : ATS est désactivé globalement.", "Retirer cette clé et n'ajouter que des exceptions par domaine, justifiées.", "MASVS-NETWORK-1"))
            } else {
                add(.init("ats-ignored", "Clé ATS globale sans effet", .networkExposure, .info, "NSAllowsArbitraryLoads = true, mais iOS 10 et suivants l'ignorent car \(precise.joined(separator: ", ")) est présent.", "Retirer la clé inutile.", "MASVS-NETWORK-1"))
            }
        }
        let open = [("NSAllowsArbitraryLoadsInWebContent", "les pages web affichées"), ("NSAllowsArbitraryLoadsForMedia", "l'audio et la vidéo")].filter { ats[$0.0] as? Bool == true }.map(\.1)
        if !open.isEmpty { add(.init("ats-partial", "HTTP en clair permis pour certains contenus", .networkExposure, .low, "Autorisé pour \(open.joined(separator: " et ")).", "Vérifier que ces contenus ne sont pas sensibles, ou passer en HTTPS.", "MASVS-NETWORK-1")) }
        if let domains = ats["NSExceptionDomains"] as? [String: Any], !domains.isEmpty {
            let weak = domains.filter { ($0.value as? [String: Any])?["NSExceptionAllowsInsecureHTTPLoads"] as? Bool == true }.map(\.key)
            if !weak.isEmpty { add(.init("ats-domain", "Exceptions HTTP en clair", .networkExposure, .medium, "Connexions non chiffrées permises vers : \(weak.sorted().joined(separator: ", ")).", "Justifier chaque exception ou passer en HTTPS.", "MASVS-NETWORK-1")) }
        }

        // MASVS-PLATFORM : surface exposée.
        let schemes = (info["CFBundleURLTypes"] as? [[String: Any]] ?? []).flatMap { ($0["CFBundleURLSchemes"] as? [String]) ?? [] }
        if !schemes.isEmpty { add(.init("url-scheme", "Schémas d'URL personnalisés", .application, .low, "Points d'entrée : \(schemes.joined(separator: ", ")). Toute app peut les appeler.", "Valider les paramètres reçus ; préférer les Universal Links.", "MASVS-PLATFORM-1")) }
        if info["UIFileSharingEnabled"] as? Bool == true { add(.init("file-sharing", "Partage de fichiers iTunes activé", .application, .medium, "UIFileSharingEnabled = true : le dossier Documents est exposé.", "Désactiver, sauf besoin explicite.", "MASVS-STORAGE-2")) }

        // Déclarations de permissions : utile au rapport, risque seulement si injustifié.
        let perms = info.filter { $0.key.hasPrefix("NS") && $0.key.hasSuffix("UsageDescription") }
            .reduce(into: [String: String]()) { $0[String($1.key.dropFirst(2).dropLast(14))] = $1.value as? String ?? "" }
        if let empty = perms.filter({ $0.value.trimmingCharacters(in: .whitespaces).isEmpty }).keys.sorted().first {
            add(.init("perm-empty", "Permission sans justification", .application, .low, "Texte d'usage vide : \(empty). iOS peut rejeter l'app, et l'utilisateur n'est pas informé.", "Renseigner un motif clair.", "MASVS-PLATFORM"))
        }

        // Les droits signés dans le binaire font foi ; le profil ne dit que ce qui est permis.
        let signed = main?.entitlements.flatMap { (try? PropertyListSerialization.propertyList(from: $0, format: nil)) as? [String: Any] }
        var allowed: [String: Any]?
        if let p = app.provisioning.flatMap(IPA.provisioningPlist) {
            if let devs = p["ProvisionedDevices"] as? [String] { add(.init("profile", "Profil de développement", .reconnaissance, .info, "Profil ad hoc / développement : \(devs.count) appareil(s) autorisé(s).", "Normal pour un test ; un build de production utilise un profil de distribution.", "—")) }
            if let d = p["ExpirationDate"] as? Date, d < date { add(.init("profile-expired", "Profil expiré", .reconnaissance, .info, "Expiré le \(d.formatted(date: .numeric, time: .omitted)) : l'app ne peut plus être installée avec ce profil.", "Signer de nouveau l'app.", "—")) }
            allowed = p["Entitlements"] as? [String: Any]
        }
        if (signed ?? allowed)?["get-task-allow"] as? Bool == true {
            add(.init("debuggable", "Débogage autorisé (get-task-allow)", .application, .medium,
                      (signed != nil ? "Droit signé dans le binaire." : "Droit permis par le profil ; les droits signés du binaire n'ont pas pu être lus.") + " L'app peut être attachée par un débogueur et sa mémoire lue.",
                      "À retirer pour un build de production (profil de distribution).", "MASVS-RESILIENCE · MASTG-TEST-0261"))
        }

        return AppReport(
            name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? app.bundleName,
            bundleID: info["CFBundleIdentifier"] as? String ?? "?",
            version: "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))",
            minimumOS: info["MinimumOSVersion"] as? String ?? "?",
            architectures: images.map(\.architecture),
            isEncrypted: main?.isEncrypted ?? false, isPIE: main?.isPIE ?? false,
            hasStackProtection: main?.hasStackProtection ?? false, usesARC: main?.usesARC ?? false,
            isCodeSigned: main?.isCodeSigned ?? false, linkedDylibs: main?.linkedDylibs ?? [],
            instrumentation: main?.instrumentation ?? [], permissions: perms, urlSchemes: schemes,
            findings: findings.sorted { ($1.severity, $0.check) < ($0.severity, $1.check) }, date: date)
    }
}
