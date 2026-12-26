import Foundation

public enum FlipperID {
    /// Un appareil est-il probablement un Flipper Zero ? (nom « Flipper … » ou service série/variantes de couleur annoncées)
    public static func isFlipper(name: String?, services: [String]) -> Bool {
        if let n = name, n.hasPrefix("Flipper ") { return true }
        let short = Set(services.map(BLEAssignedNumbers.short))
        if !short.isDisjoint(with: ["3081", "3082", "3083"]) { return true }
        return services.contains { $0.lowercased().hasPrefix("8fe5b3d5") }
    }
}

/// Résultat d'une tâche Flipper.
public enum FlipperResult: Sendable {
    case device(FlipperReport)
    case files([FlipperRPC.FileEntry])
    case data([UInt8])
}

#if canImport(CoreBluetooth)
import CoreBluetooth
import CyberCore

/// Se connecte à VOTRE Flipper Zero en BLE et exécute une tâche de LECTURE : infos appareil, lister un dossier,
/// ou télécharger un fichier de la carte SD. N'envoie que des requêtes de lecture ; ne modifie rien sur l'appareil.
public final class FlipperLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    static var serial: CBUUID { CBUUID(string: "8FE5B3D5-2E7F-4A98-2A48-7ACC60FE0000") }
    static var rxWrite: CBUUID { CBUUID(string: "19ED82AE-ED21-4C9D-4145-228E62FE0000") }
    static var txNotify: CBUUID { CBUUID(string: "19ED82AE-ED21-4C9D-4145-228E61FE0000") }
    static var dis: CBUUID { CBUUID(string: "180A") }
    static var battery: CBUUID { CBUUID(string: "180F") }

    public enum Job: Sendable { case device, list(String), read(String, size: Int?) }

    private let queue = DispatchQueue(label: "cyberwatch.flipper")
    private let id: UUID
    private let job: Job
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var continuation: CheckedContinuation<FlipperResult, any Error>?
    private var decoder = FlipperFrameDecoder()
    private var connected = false
    private var cancelled = false
    private var watchdog = 0
    /// Le premier échange laisse le temps de saisir le code d'appairage ; ensuite, un silence signale une coupure.
    private static let pairing = 45.0, silence = 15.0
    private var commandID: UInt32 = 0

    // Accumulateurs.
    private var report = FlipperReport()
    private var transfer: FlipperTransfer
    private let onProgress: (@Sendable (Double) -> Void)?
    private enum DevicePhase { case deviceInfo, powerInfo, storage }
    private var devicePhase = DevicePhase.deviceInfo

    private init(_ id: UUID, _ job: Job, _ onProgress: (@Sendable (Double) -> Void)?) {
        self.id = id; self.job = job; self.onProgress = onProgress
        transfer = if case .read(_, let size) = job { FlipperTransfer(.read(expected: size)) } else { FlipperTransfer(.list) }
    }

    // API publique
    public static func read(_ id: UUID) async throws -> FlipperReport {
        if case .device(let r) = try await run(id, .device) { return r }
        throw CyberError.unavailable("Lecture impossible.")
    }
    public static func list(_ id: UUID, path: String = "/ext") async throws -> [FlipperRPC.FileEntry] {
        if case .files(let f) = try await run(id, .list(path)) { return f }
        throw CyberError.unavailable("Dossier illisible.")
    }
    /// `size` : taille annoncée par la liste du dossier. Un fichier plus court est refusé.
    public static func download(_ id: UUID, path: String, size: Int? = nil, onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> [UInt8] {
        if let why = FlipperTransfer.refusal(expected: size) { throw CyberError.unavailable(why) }
        if case .data(let d) = try await run(id, .read(path, size: size), onProgress) { return d }
        throw CyberError.unavailable("Fichier illisible.")
    }

    private static func run(_ id: UUID, _ job: Job, _ onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> FlipperResult {
        let link = FlipperLink(id, job, onProgress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                link.queue.async {
                    link.continuation = c
                    guard !link.cancelled else { return link.fail(CancellationError()) }
                    link.central = CBCentralManager(delegate: link, queue: link.queue)
                    link.expect(within: 20)
                }
            }
        } onCancel: { link.queue.async { link.cancelled = true; link.fail(CancellationError()) } }
    }

    /// Repousse l'échéance : seul un silence interrompt, jamais la durée totale d'un long transfert.
    private func expect(within seconds: Double) {
        watchdog += 1
        let n = watchdog
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in if let self, self.watchdog == n { self.interrupted("Le Flipper ne répond plus") } }
    }

    /// Fin sans réponse complète : coupure, silence ou service absent.
    private func interrupted(_ why: String) {
        guard connected else {
            return fail(CyberError.unavailable("Le Flipper n'a pas accepté la connexion. Activez le Bluetooth sur le Flipper et restez sur l'écran d'appairage."))
        }
        guard case .device = job else { return fail(CyberError.unavailable(transfer.interruption(why))) }
        // Les informations sont indépendantes les unes des autres : celles reçues restent exactes.
        report.info.isEmpty && report.power.isEmpty ? fail(CyberError.unavailable("\(why), sans avoir donné d'information. Validez l'appairage et réessayez.")) : finish()
    }

    private func finish() {
        let result: FlipperResult
        switch job {
        case .device: report.name = peripheral?.name ?? report.name; result = .device(report)
        case .list: result = .files(transfer.entries)
        case .read: result = .data(transfer.bytes)
        }
        end { $0.resume(returning: result) }
    }
    private func fail(_ e: any Error) { end { $0.resume(throwing: e) } }
    private func end(_ body: (CheckedContinuation<FlipperResult, any Error>) -> Void) {
        guard let c = continuation else { return }
        continuation = nil
        watchdog += 1
        if let peripheral, central?.state == .poweredOn { central?.cancelPeripheralConnection(peripheral) }
        body(c)
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            guard let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return fail(CyberError.notFound("Flipper Zero")) }
            peripheral = p; p.delegate = self; central.connect(p)
        case .unknown, .resetting: break
        default: fail(CyberError.unavailable("Bluetooth indisponible ou refusé."))
        }
    }
    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { connected = true; expect(within: Self.pairing); p.discoverServices([Self.dis, Self.battery, Self.serial]) }
    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: (any Error)?) { fail(CyberError.unavailable(error?.localizedDescription ?? "Connexion refusée.")) }
    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: (any Error)?) { interrupted("Connexion coupée") }

    private var wantsGATT: Bool { if case .device = job { return true } else { return false } }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let services = p.services ?? []
        guard services.contains(where: { $0.uuid == Self.serial }) || wantsGATT, !services.isEmpty else { return interrupted("Le Flipper n'expose pas son port série Bluetooth") }
        for s in services { p.discoverCharacteristics(nil, for: s) }
    }
    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: (any Error)?) {
        let chars = s.characteristics ?? []
        if s.uuid == Self.serial {
            if let tx = chars.first(where: { $0.uuid == Self.txNotify }) { p.setNotifyValue(true, for: tx) }
            rx = chars.first { $0.uuid == Self.rxWrite }
            guard rx != nil else { return interrupted("Le Flipper n'expose pas son port série Bluetooth") }
            sendFirstRequest()
        } else if wantsGATT, s.uuid == Self.dis || s.uuid == Self.battery {
            for c in chars where c.properties.contains(.read) { p.readValue(for: c) }
        }
    }
    public func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: (any Error)?) {
        if c.uuid == Self.txNotify {
            guard error == nil, let v = c.value else { return }
            expect(within: Self.silence)
            for m in decoder.feed([UInt8](v)) where continuation != nil { handle(m) }
            // Octets perdus en route : la suite serait illisible.
            if decoder.isCorrupted { interrupted("Réponse illisible") }
            return
        }
        if error == nil, let v = c.value { addStandard(uuid: c.uuid.uuidString.uppercased(), data: v) }
    }

    private func addStandard(uuid: String, data: Data) {
        let text = String(data: data.prefix { $0 != 0 }, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch uuid {
        case "2A26": if let t = text { report.info.append(("firmware_version", t)) }
        case "2A28": if let t = text { report.info.append(("software_version", t)) }
        case "2A27": if let t = text { report.info.append(("hardware_rev", t)) }
        case "2A24": if let t = text { report.info.append(("hardware_model", t)) }
        case "2A29": if let t = text { report.info.append(("manufacturer", t)) }
        case "2A19": if let b = data.first, b <= 100 { report.power.append(("charge_level", "\(b) %")) }
        default: break
        }
    }

    // MARK: RPC

    private func sendFirstRequest() {
        switch job {
        case .device: devicePhase = .deviceInfo; send(FlipperRPC.deviceInfo(nextID()))
        case .list(let path): send(FlipperRPC.storageList(nextID(), path: path))
        case .read(let path, _): send(FlipperRPC.storageRead(nextID(), path: path))
        }
    }
    private func nextID() -> UInt32 { commandID += 1; return commandID }
    private func send(_ bytes: [UInt8]) {
        guard let rx, let p = peripheral else { return }
        let max = Swift.max(1, p.maximumWriteValueLength(for: .withoutResponse))
        var i = 0
        while i < bytes.count {
            let chunk = Array(bytes[i..<Swift.min(i + max, bytes.count)])
            p.writeValue(Data(chunk), for: rx, type: .withoutResponse)
            i += chunk.count
        }
    }
    private func handle(_ m: FlipperRPC.Message) {
        report.reachedRPC = true
        switch job {
        case .device: handleDevice(m)
        case .list, .read:
            switch transfer.receive(m) {
            case .more: if let p = transfer.progress { onProgress?(p) }
            case .done: finish()
            case .failed(let why): fail(CyberError.unavailable(why))
            }
        }
    }
    private func handleDevice(_ m: FlipperRPC.Message) {
        switch m.contentField {
        case 33: if m.isOK, let kv = FlipperRPC.keyValue(m.contentBytes) { report.info.append(kv) }
        case 45: if m.isOK, let kv = FlipperRPC.keyValue(m.contentBytes) { report.power.append(kv) }
        case 29: if m.isOK, let s = FlipperRPC.storage(m.contentBytes) { report.storageTotal = s.0; report.storageFree = s.1 }
        default: break
        }
        if m.hasNext, m.isOK, m.contentField != 29 { return }   // suite d'un flux en cours
        switch devicePhase {
        case .deviceInfo: devicePhase = .powerInfo; send(FlipperRPC.powerInfo(nextID()))
        case .powerInfo: devicePhase = .storage; send(FlipperRPC.storageInfo(nextID(), path: "/ext"))
        case .storage: finish()
        }
    }
}
#endif
