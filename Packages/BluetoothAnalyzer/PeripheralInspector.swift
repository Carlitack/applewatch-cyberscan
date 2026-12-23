import Foundation

/// Informations standard lues sur un appareil, avec l'accord de l'utilisateur.
public struct PeripheralReport: Sendable, Equatable {
    public struct Value: Sendable, Equatable, Identifiable {
        public var id: String { label }
        public let label: String
        public let text: String
        public init(label: String, text: String) { self.label = label; self.text = text }
    }
    /// Nom complet, qu'iOS n'obtient souvent qu'après connexion.
    public var name: String?
    public var services: [String] = []
    public var values: [Value] = []
    public init() {}

    /// Caractéristiques lues. Le numéro de série (2A25) est volontairement exclu : il identifie son propriétaire.
    static let readable: [String: String] = [
        "2A19": "Batterie", "2A29": "Fabricant", "2A24": "Modèle", "2A26": "Micrologiciel", "2A27": "Matériel", "2A28": "Logiciel",
    ]
    mutating func add(characteristic: String, data: Data) {
        guard let label = Self.readable[characteristic.uppercased()], !values.contains(where: { $0.label == label }) else { return }
        let text: String? = characteristic.uppercased() == "2A19"
            ? data.first.flatMap { $0 <= 100 ? "\($0) %" : nil }
            : String(data: data.prefix { $0 != 0 }, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, !text.isEmpty { values.append(Value(label: label, text: String(text.prefix(80)))) }
    }
}

#if canImport(CoreBluetooth)
import CoreBluetooth
import CyberCore

/// Se connecte à un appareil, lit ses informations standard puis se déconnecte. N'écrit jamais rien.
public final class PeripheralInspector: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    // Tout l'état est confiné à cette file.
    private let queue = DispatchQueue(label: "cyberwatch.gatt")
    private let id: UUID
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var continuation: CheckedContinuation<PeripheralReport, any Error>?
    private var report = PeripheralReport()
    private var isConnected = false
    private var outstanding = 0

    private init(_ id: UUID) { self.id = id }

    public static func read(_ id: UUID, timeout: Duration = .seconds(12)) async throws -> PeripheralReport {
        let i = PeripheralInspector(id)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                i.queue.async {
                    i.continuation = c
                    i.central = CBCentralManager(delegate: i, queue: i.queue)
                }
                // Cette attente retient aussi l'inspecteur jusqu'à la fin de la lecture.
                i.queue.asyncAfter(deadline: .now() + Double(timeout.components.seconds)) {
                    i.isConnected ? i.finish() : i.fail(CyberError.unavailable("L'appareil n'a pas accepté la connexion."))
                }
            }
        } onCancel: { i.queue.async { i.fail(CancellationError()) } }
    }

    private func finish() { report.name = peripheral?.name; end { $0.resume(returning: report) } }
    private func fail(_ e: any Error) { end { $0.resume(throwing: e) } }
    private func end(_ body: (CheckedContinuation<PeripheralReport, any Error>) -> Void) {
        guard let c = continuation else { return }
        continuation = nil
        if let peripheral, central?.state == .poweredOn { central?.cancelPeripheralConnection(peripheral) }
        body(c)
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            guard let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return fail(CyberError.notFound("appareil Bluetooth")) }
            peripheral = p
            p.delegate = self
            central.connect(p)
        case .unknown, .resetting: break
        default: fail(CyberError.unavailable("Bluetooth indisponible ou refusé."))
        }
    }
    public func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        isConnected = true
        p.discoverServices(nil)
    }
    public func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: (any Error)?) {
        fail(CyberError.unavailable(error?.localizedDescription ?? "Connexion refusée."))
    }
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: (any Error)?) { finish() }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let services = p.services ?? []
        report.services = services.map { BLEAssignedNumbers.service($0.uuid.uuidString) }
        let useful = services.filter { ["180A", "180F"].contains($0.uuid.uuidString) }
        outstanding = useful.count
        if useful.isEmpty { finish() }
        for s in useful { p.discoverCharacteristics(PeripheralReport.readable.keys.map { CBUUID(string: $0) }, for: s) }
    }
    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: (any Error)?) {
        for c in s.characteristics ?? [] where c.properties.contains(.read) { outstanding += 1; p.readValue(for: c) }
        completeOne()
    }
    public func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: (any Error)?) {
        if error == nil, let v = c.value { report.add(characteristic: c.uuid.uuidString, data: v) }
        completeOne()
    }
    private func completeOne() {
        outstanding -= 1
        if outstanding <= 0 { finish() }
    }
}
#endif
