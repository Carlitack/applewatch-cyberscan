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

#if canImport(CoreBluetooth)
import CoreBluetooth
import CyberCore

/// Se connecte à VOTRE Flipper Zero, lit ses informations (GATT standard puis RPC) et se déconnecte.
/// N'écrit que des requêtes de lecture (device info, énergie, espace) ; ne modifie rien sur l'appareil.
public final class FlipperLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    // UUID du service série, confirmés dans le firmware (serial_service_uuid.inc).
    static var serial: CBUUID { CBUUID(string: "8FE5B3D5-2E7F-4A98-2A48-7ACC60FE0000") }
    static var rxWrite: CBUUID { CBUUID(string: "19ED82AE-ED21-4C9D-4145-228E62FE0000") } // le téléphone écrit
    static var txNotify: CBUUID { CBUUID(string: "19ED82AE-ED21-4C9D-4145-228E61FE0000") } // le Flipper indique
    static var dis: CBUUID { CBUUID(string: "180A") }
    static var battery: CBUUID { CBUUID(string: "180F") }

    private let queue = DispatchQueue(label: "cyberwatch.flipper")
    private let id: UUID
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var continuation: CheckedContinuation<FlipperReport, any Error>?
    private var report = FlipperReport()
    private var decoder = FlipperFrameDecoder()
    private var connected = false
    private var hasSerial = false
    private var gattOutstanding = 0
    private var commandID: UInt32 = 0
    private enum Phase { case deviceInfo, powerInfo, storage, done }
    private var phase = Phase.deviceInfo

    private init(_ id: UUID) { self.id = id }

    public static func read(_ id: UUID, timeout: Duration = .seconds(20)) async throws -> FlipperReport {
        let link = FlipperLink(id)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                link.queue.async {
                    link.continuation = c
                    link.central = CBCentralManager(delegate: link, queue: link.queue)
                }
                link.queue.asyncAfter(deadline: .now() + Double(timeout.components.seconds)) {
                    link.connected ? link.finish() : link.fail(CyberError.unavailable("Le Flipper n'a pas accepté la connexion. Activez le Bluetooth sur le Flipper et restez sur l'écran d'appairage."))
                }
            }
        } onCancel: { link.queue.async { link.fail(CancellationError()) } }
    }

    private func finish() { report.name = peripheral?.name ?? report.name; end { $0.resume(returning: report) } }
    private func fail(_ e: any Error) { end { $0.resume(throwing: e) } }
    private func end(_ body: (CheckedContinuation<FlipperReport, any Error>) -> Void) {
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

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let services = p.services ?? []
        hasSerial = services.contains { $0.uuid == Self.serial }
        for s in services { p.discoverCharacteristics(nil, for: s) }
        if services.isEmpty { finish() }
    }
    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: (any Error)?) {
        let chars = s.characteristics ?? []
        if s.uuid == Self.serial {
            if let tx = chars.first(where: { $0.uuid == Self.txNotify }) { p.setNotifyValue(true, for: tx) }
            rx = chars.first { $0.uuid == Self.rxWrite }
            sendCurrentPhaseRequest()
        } else if s.uuid == Self.dis || s.uuid == Self.battery {
            for c in chars where c.properties.contains(.read) { gattOutstanding += 1; p.readValue(for: c) }
        }
        maybeFinishGATTOnly()
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: (any Error)?) {
        if c.uuid == Self.txNotify {
            guard error == nil, let v = c.value else { return }
            for m in decoder.feed([UInt8](v)) { handle(m) }
            return
        }
        // Caractéristiques GATT standard.
        if error == nil, let v = c.value { addStandard(uuid: c.uuid.uuidString.uppercased(), data: v) }
        gattOutstanding -= 1
        maybeFinishGATTOnly()
    }

    private func maybeFinishGATTOnly() {
        // Sans service série : on termine dès que toutes les lectures GATT sont revenues.
        if !hasSerial, gattOutstanding == 0, connected, peripheral?.services != nil { finish() }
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

    private func sendCurrentPhaseRequest() {
        commandID += 1
        let bytes: [UInt8]
        switch phase {
        case .deviceInfo: bytes = FlipperRPC.deviceInfo(commandID)
        case .powerInfo: bytes = FlipperRPC.powerInfo(commandID)
        case .storage: bytes = FlipperRPC.storageInfo(commandID, path: "/ext")
        case .done: return finish()
        }
        write(bytes)
    }
    private func write(_ bytes: [UInt8]) {
        guard let rx, let p = peripheral else { return }
        let max = p.maximumWriteValueLength(for: .withoutResponse)
        var i = 0
        while i < bytes.count {
            let chunk = Array(bytes[i..<Swift.min(i + Swift.max(1, max), bytes.count)])
            p.writeValue(Data(chunk), for: rx, type: .withoutResponse)
            i += chunk.count
        }
    }
    private func advance() {
        switch phase {
        case .deviceInfo: phase = .powerInfo
        case .powerInfo: phase = .storage
        case .storage, .done: phase = .done
        }
        phase == .done ? finish() : sendCurrentPhaseRequest()
    }
    private func handle(_ m: FlipperRPC.Message) {
        report.reachedRPC = true
        switch m.contentField {
        case 33: if m.isOK, let kv = FlipperRPC.keyValue(m.contentBytes) { report.info.append(kv) }
        case 45: if m.isOK, let kv = FlipperRPC.keyValue(m.contentBytes) { report.power.append(kv) }
        case 29: if m.isOK, let s = FlipperRPC.storage(m.contentBytes) { report.storageTotal = s.0; report.storageFree = s.1 }
        default: break
        }
        // Une réponse sans suite (ou un statut d'erreur, ou la fin du stockage) fait passer à l'étape suivante.
        if !m.hasNext || m.contentField == 29 || !m.isOK { advance() }
    }
}
#endif
