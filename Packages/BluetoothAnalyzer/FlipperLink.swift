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

    public enum Job: Sendable { case device, list(String), read(String) }

    private let queue = DispatchQueue(label: "cyberwatch.flipper")
    private let id: UUID
    private let job: Job
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var continuation: CheckedContinuation<FlipperResult, any Error>?
    private var decoder = FlipperFrameDecoder()
    private var connected = false
    private var gattOutstanding = 0
    private var commandID: UInt32 = 0

    // Accumulateurs.
    private var report = FlipperReport()
    private var entries: [FlipperRPC.FileEntry] = []
    private var fileBytes: [UInt8] = []
    private enum DevicePhase { case deviceInfo, powerInfo, storage }
    private var devicePhase = DevicePhase.deviceInfo

    private init(_ id: UUID, _ job: Job) { self.id = id; self.job = job }

    // API publique
    public static func read(_ id: UUID, timeout: Duration = .seconds(20)) async throws -> FlipperReport {
        if case .device(let r) = try await run(id, .device, timeout) { return r }
        throw CyberError.unavailable("Lecture impossible.")
    }
    public static func list(_ id: UUID, path: String = "/ext", timeout: Duration = .seconds(20)) async throws -> [FlipperRPC.FileEntry] {
        if case .files(let f) = try await run(id, .list(path), timeout) { return f }
        throw CyberError.unavailable("Dossier illisible.")
    }
    public static func download(_ id: UUID, path: String, timeout: Duration = .seconds(40)) async throws -> [UInt8] {
        if case .data(let d) = try await run(id, .read(path), timeout) { return d }
        throw CyberError.unavailable("Fichier illisible.")
    }

    private static func run(_ id: UUID, _ job: Job, _ timeout: Duration) async throws -> FlipperResult {
        let link = FlipperLink(id, job)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                link.queue.async { link.continuation = c; link.central = CBCentralManager(delegate: link, queue: link.queue) }
                link.queue.asyncAfter(deadline: .now() + Double(timeout.components.seconds)) {
                    link.connected ? link.finish() : link.fail(CyberError.unavailable("Le Flipper n'a pas accepté la connexion. Activez le Bluetooth sur le Flipper et restez sur l'écran d'appairage."))
                }
            }
        } onCancel: { link.queue.async { link.fail(CancellationError()) } }
    }

    private func finish() {
        let result: FlipperResult
        switch job {
        case .device: report.name = peripheral?.name ?? report.name; result = .device(report)
        case .list: result = .files(entries)
        case .read: result = .data(fileBytes)
        }
        end { $0.resume(returning: result) }
    }
    private func fail(_ e: any Error) { end { $0.resume(throwing: e) } }
    private func end(_ body: (CheckedContinuation<FlipperResult, any Error>) -> Void) {
        guard let c = continuation else { return }
        continuation = nil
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
    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { connected = true; p.discoverServices([Self.dis, Self.battery, Self.serial]) }
    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: (any Error)?) { fail(CyberError.unavailable(error?.localizedDescription ?? "Connexion refusée.")) }
    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: (any Error)?) { finish() }

    private var wantsGATT: Bool { if case .device = job { return true } else { return false } }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let services = p.services ?? []
        guard services.contains(where: { $0.uuid == Self.serial }) || wantsGATT else { return finish() }
        for s in services { p.discoverCharacteristics(nil, for: s) }
        if services.isEmpty { finish() }
    }
    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: (any Error)?) {
        let chars = s.characteristics ?? []
        if s.uuid == Self.serial {
            if let tx = chars.first(where: { $0.uuid == Self.txNotify }) { p.setNotifyValue(true, for: tx) }
            rx = chars.first { $0.uuid == Self.rxWrite }
            sendFirstRequest()
        } else if wantsGATT, s.uuid == Self.dis || s.uuid == Self.battery {
            for c in chars where c.properties.contains(.read) { gattOutstanding += 1; p.readValue(for: c) }
        }
    }
    public func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: (any Error)?) {
        if c.uuid == Self.txNotify {
            guard error == nil, let v = c.value else { return }
            for m in decoder.feed([UInt8](v)) { handle(m) }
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
        case .read(let path): send(FlipperRPC.storageRead(nextID(), path: path))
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
        case .list:
            if m.isOK, m.contentField == 8 { entries += FlipperRPC.files(m.contentBytes) }
            if !m.hasNext || !m.isOK { finish() }
        case .read:
            if m.isOK, m.contentField == 10 { fileBytes += FlipperRPC.readChunk(m.contentBytes) }
            if !m.hasNext || !m.isOK { finish() }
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
