import CyberCore
import CyberDesign
import Security
import Survey
import SwiftUI
import UIKit

/// Ce que l'app savait à la fin d'un scan, joint à la surface. Ni nom, ni endroit, ni photo.
struct ScanNote: Codable {
    var app: String, system: String, seconds: Double, finish: String
    var items: [String] = [], seen: Double? = nil, holes: Int? = nil, isHot: Bool
}

/// Envoi automatique des scans terminés vers le dépôt GitHub privé de la personne. Éteint tant qu'elle ne l'a pas réglé.
/// Un scan attend sur l'iPhone jusqu'à ce que GitHub l'ait reçu.
@Observable
final class Outbox {
    private struct Item: Codable { var id: UUID, note: ScanNote? }

    private(set) var repository: String?
    private(set) var isSending = false
    private(set) var problem: String?
    private(set) var lastSent: Date?
    private var waiting: [Item] = []
    private var sent: Set<UUID> = []
    var isFrugal: Bool { didSet { defaults.set(!isFrugal, forKey: "drop.mobile") } }
    var isOn: Bool { repository != nil }
    var count: Int { waiting.count }
    /// Scans jamais envoyés, ni en attente.
    var others: Int { survey.captures.count { c in !sent.contains(c.id) && !waiting.contains { $0.id == c.id } } }

    @ObservationIgnored private let survey: SurveyModel
    @ObservationIgnored private let http: any HTTPClient
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let defaults: UserDefaults
    private var list: URL { folder.appending(path: "attente.json") }
    private func picture(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).png") }

    init(_ survey: SurveyModel, http: any HTTPClient, testing: Bool) {
        self.survey = survey; self.http = http
        folder = testing ? .temporaryDirectory.appending(path: "Envoi-\(UUID())") : .applicationSupportDirectory.appending(path: "Envoi")
        defaults = testing ? UserDefaults(suiteName: "envoi-\(UUID())") ?? .standard : .standard
        isFrugal = !defaults.bool(forKey: "drop.mobile")
        repository = defaults.string(forKey: "drop.repository")
        lastSent = defaults.object(forKey: "drop.last") as? Date
        sent = Set((defaults.stringArray(forKey: "drop.sent") ?? []).compactMap(UUID.init))
        waiting = (try? JSONDecoder().decode([Item].self, from: Data(contentsOf: list))) ?? []
    }

    /// Vérifie tout avant d'activer : dépôt privé, clé acceptée, droit d'écrire.
    func turnOn(_ name: String, key: String) async -> Bool {
        problem = nil
        do {
            let d = try PrivateDrop(repository: name, key: key, http: http)
            try await d.checkPrivate()
            try await d.checkWriting()
            try DropKey.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
            repository = d.repository
            defaults.set(d.repository, forKey: "drop.repository")
            return true
        } catch { problem = Self.words(error); return false }
    }
    func turnOff() {
        DropKey.erase()
        repository = nil; problem = nil; waiting = []
        defaults.removeObject(forKey: "drop.repository")
        try? FileManager.default.removeItem(at: folder)
    }

    /// Un scan vient d'être terminé.
    func add(_ c: Capture, _ note: ScanNote, picture data: Data?) {
        guard isOn, !waiting.contains(where: { $0.id == c.id }) else { return }
        waiting.append(Item(id: c.id, note: note))
        keep()
        if let data { try? data.write(to: picture(c.id), options: [.atomic, .completeFileProtection]) }
        flush()
    }
    func addOthers() {
        for c in survey.captures where !sent.contains(c.id) && !waiting.contains(where: { $0.id == c.id }) { waiting.append(Item(id: c.id, note: nil)) }
        keep(); flush()
    }
    private func keep() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(waiting).write(to: list, options: .atomic)
        } catch { problem = Self.words(error) }
    }

    /// Envoie ce qui attend. Rappelé à chaque retour dans l'app.
    func flush() {
        guard isOn, !isSending, !waiting.isEmpty else { return }
        isSending = true; problem = nil
        // iOS laisse environ trente secondes à une app quittée ; la suite partira au retour.
        let work = Task { await self.sendAll(); self.isSending = false }
        var pass = UIBackgroundTaskIdentifier.invalid
        pass = UIApplication.shared.beginBackgroundTask { work.cancel() }
        Task { _ = await work.value; if pass != .invalid { UIApplication.shared.endBackgroundTask(pass) } }
    }
    private func sendAll() async {
        do {
            guard let repository, let key = DropKey.read() else { throw CyberError.permissionDenied("La clé GitHub n'est plus sur cet iPhone. Collez-la de nouveau.") }
            let drop = try PrivateDrop(repository: repository, key: key, http: http, isFrugal: isFrugal)
            // À chaque fois : le dépôt a pu devenir public depuis.
            try await drop.checkPrivate()
            var refused: Set<UUID> = []
            while let i = waiting.first(where: { !refused.contains($0.id) }), isOn {
                try Task.checkCancellation()
                // Supprimé entre-temps : rien à envoyer.
                do { if let c = survey.capture(i.id) { try await send(c, i.note, drop) } }
                catch CyberError.http(let status, let host) {
                    // Un scan refusé attend le prochain essai, sans bloquer les suivants.
                    refused.insert(i.id); problem = "Un scan n'est pas passé. " + Self.words(CyberError.http(status: status, host: host))
                    continue
                }
                // L'envoi a pu être éteint pendant ce temps.
                guard isOn else { return }
                waiting.removeAll { $0.id == i.id }; sent.insert(i.id); lastSent = Date()
                try? FileManager.default.removeItem(at: picture(i.id))
                defaults.set(sent.map(\.uuidString), forKey: "drop.sent"); defaults.set(lastSent, forKey: "drop.last")
                keep()
            }
        } catch is CancellationError {} catch { problem = Self.words(error) }
    }
    private func send(_ c: Capture, _ note: ScanNote?, _ drop: PrivateDrop) async throws {
        let archive = survey.archive, id = c.id, shape = c.shape
        // Un gros scan part compressé, et en plusieurs fichiers s'il le faut : aucun détail n'est perdu.
        let (surface, isPacked) = try await Task.detached(priority: .utility) { () throws -> ([Data], Bool) in
            let d = try Data(contentsOf: archive.skin(id, shape))
            return d.count <= PrivateDrop.limit ? ([d], false) : (PrivateDrop.parts(try Gzip.packed(d)), true)
        }.value
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd_HHmm"
        let name = "scans/\(day.string(from: c.createdAt))_\(id.uuidString.prefix(8).lowercased())"
        for (i, d) in surface.enumerated() { try await drop.put(d, at: name + (isPacked ? ".ply.gz" : ".ply") + (surface.count > 1 ? ".\(i + 1)" : "")) }
        if let p = try? Data(contentsOf: picture(id)) { try await drop.put(p, at: name + "-maquette.png") }
        struct Sheet: Encodable { var size: [Double], area: Double, points: Int, voxel: Double, scale: Double, note: ScanNote? }
        let s = Sheet(size: [c.size.x, c.size.y, c.size.z], area: c.area, points: c.points, voxel: c.voxel, scale: c.factor, note: note)
        try await drop.put(JSONEncoder.export.encode(s), at: name + ".json")
    }
    private static func words(_ e: any Error) -> String {
        if let u = e as? URLError, [.notConnectedToInternet, .dataNotAllowed, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost].contains(u.code) { return "Pas de réseau autorisé pour l'instant. L'envoi reprendra tout seul au prochain retour dans l'app." }
        return e.localizedDescription
    }
}

/// La clé GitHub, dans le trousseau : chiffrée, jamais dans une sauvegarde ni sur un autre appareil.
private enum DropKey {
    private static let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.carlitack.cyberwatch.envoi", kSecAttrAccount: "github"]
    static func read() -> String? {
        var q = base, out: CFTypeRef?
        q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func save(_ s: String) throws {
        erase()
        var q = base
        q[kSecValueData] = Data(s.utf8); q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let r = SecItemAdd(q as CFDictionary, nil)
        guard r == errSecSuccess else { throw CyberError.unavailable("Le trousseau de l'iPhone refuse la clé (code \(r)).") }
    }
    static func erase() { SecItemDelete(base as CFDictionary) }
}

// MARK: Réglage

struct OutboxView: View {
    let outbox: Outbox
    @State private var name = ""
    @State private var key = ""
    @State private var isChecking = false
    /// GitHub remplit le nom et le droit demandé ; la personne choisit le dépôt.
    private static let page = URL(string: "https://github.com/settings/personal-access-tokens/new?name=CYBER%20WATCH&contents=write")!

    var body: some View {
        @Bindable var outbox = outbox
        List {
            if let r = outbox.repository {
                Section {
                    LabeledContent("Dépôt", value: r).cyberRow()
                    LabeledContent("En attente", value: outbox.isSending ? "\(outbox.count), envoi…" : "\(outbox.count)").cyberRow()
                    if let d = outbox.lastSent { LabeledContent("Dernier envoi", value: d.formatted(date: .abbreviated, time: .shortened)).cyberRow() }
                    problem
                } footer: { Text("Chaque scan 3D terminé part tout seul : la surface, l'image de la maquette et une fiche. Ni les photos, ni l'endroit, ni le nom du scan.") }
                Section { Toggle("Wi-Fi seulement", isOn: $outbox.isFrugal).cyberRow() }
                Section {
                    if outbox.count > 0 { Button("Envoyer maintenant", systemImage: "arrow.up.circle") { outbox.flush() }.disabled(outbox.isSending).cyberRow() }
                    if outbox.others > 0 { Button("Envoyer aussi mes \(outbox.others) scans déjà faits", systemImage: "square.stack.3d.up") { outbox.addOthers() }.disabled(outbox.isSending).cyberRow() }
                    Button("Arrêter l'envoi automatique", systemImage: "xmark.circle", role: .destructive) { outbox.turnOff() }.cyberRow()
                } footer: { Text("Arrêter efface la clé de cet iPhone. Les scans déjà envoyés restent sur GitHub.") }
            } else {
                Section {
                    TextField("compte/depot", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).cyberRow()
                    SecureField("Clé GitHub", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled().cyberRow()
                    problem
                } header: { Text("Dépôt GitHub privé") } footer: { Text("Un dépôt public est refusé. La clé reste dans le trousseau de cet iPhone.") }
                Section {
                    Link(destination: Self.page) { Label("Créer la clé sur GitHub", systemImage: "key") }.cyberRow()
                } footer: { Text("Choisissez « Only select repositories » et votre dépôt, puis la permission « Contents : Read and write ». Rien d'autre.") }
                Section {
                    Button { check() } label: { if isChecking { ProgressView() } else { Label("Vérifier et activer", systemImage: "checkmark.circle") } }
                        .disabled(isChecking || name.isEmpty || key.isEmpty).cyberRow()
                }
            }
        }
        .navigationTitle("Envoi des scans").navigationBarTitleDisplayMode(.inline).cyberScreen()
    }
    @ViewBuilder private var problem: some View {
        if let p = outbox.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(CW.orange).cyberRow() }
    }
    private func check() {
        isChecking = true
        Task { if await outbox.turnOn(name, key: key) { key = "" }; isChecking = false }
    }
}
