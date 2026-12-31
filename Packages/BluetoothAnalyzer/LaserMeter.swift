import Foundation

/// Mesure envoyée par un télémètre laser Leica DISTO.
/// Leica ne publie pas ce format : il vient de relevés de particuliers sur les DISTO D2 et X3. L'app écoute, et n'envoie jamais d'ordre à l'appareil.
public enum LaserReading {
    public static let service = "3AB10100-F831-4395-B29D-570977D5BF94"
    /// Selon le modèle, la distance arrive par l'une ou par l'autre.
    public static let distances = ["3AB10101-F831-4395-B29D-570977D5BF94", "3AB1010D-F831-4395-B29D-570977D5BF94"]

    /// Distance en mètres : un nombre à virgule sur quatre octets, le plus petit d'abord. Vide si ce n'est pas une distance qu'un télémètre peut mesurer.
    public static func metres(_ d: Data) -> Double? {
        guard d.count >= 4 else { return nil }
        let bits = d.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }, v = Double(Float(bitPattern: bits))
        return v.isFinite && v >= 0.03 && v <= 300 ? (v * 10_000).rounded() / 10_000 : nil
    }
    public static func isMeter(name: String?, services: [String]) -> Bool { name?.uppercased().hasPrefix("DISTO") == true || services.contains { $0.uppercased() == service } }
}

#if canImport(CoreBluetooth)
import CoreBluetooth

/// Écoute le premier télémètre allumé à proximité, et se reconnecte s'il s'éteint.
public final class LaserMeter: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    public enum Event: Sendable, Equatable { case searching, connecting(String), ready(String), reading(Double), unavailable(String) }
    // Tout l'état est confiné à cette file.
    private let queue = DispatchQueue(label: "cyberwatch.laser")
    private var central: CBCentralManager?
    private var meter: CBPeripheral?
    private var last: (value: Double, at: Date)?
    private let sink: AsyncStream<Event>.Continuation
    private init(_ c: AsyncStream<Event>.Continuation) { sink = c }

    /// Le Bluetooth s'arrête avec la lecture de ce flux.
    public static func events() -> AsyncStream<Event> {
        AsyncStream { c in
            let m = LaserMeter(c)
            c.onTermination = { _ in m.queue.async { m.stop() } }
            m.queue.async { m.central = CBCentralManager(delegate: m, queue: m.queue) }
        }
    }
    private func stop() {
        if let meter, central?.state == .poweredOn { central?.cancelPeripheralConnection(meter) }
        if central?.state == .poweredOn { central?.stopScan() }
        central?.delegate = nil
        central = nil; meter = nil
    }
    private func search() {
        meter = nil
        sink.yield(.searching)
        central?.scanForPeripherals(withServices: nil)
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: search()
        case .unknown, .resetting: break
        case .poweredOff: meter = nil; sink.yield(.unavailable("Le Bluetooth de l'iPhone est éteint."))
        case .unauthorized: sink.yield(.unavailable("Le Bluetooth est refusé à l'app. Autorisez-le dans Réglages."))
        default: sink.yield(.unavailable("Bluetooth indisponible."))
        }
    }
    public func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData a: [String: Any], rssi: NSNumber) {
        let name = a[CBAdvertisementDataLocalNameKey] as? String ?? p.name, services = (a[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        guard meter == nil, LaserReading.isMeter(name: name, services: services) else { return }
        meter = p
        p.delegate = self
        central.stopScan()
        sink.yield(.connecting(name ?? "Télémètre"))
        central.connect(p)
    }
    public func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([CBUUID(string: LaserReading.service)]) }
    public func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: (any Error)?) { search() }
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: (any Error)?) { if central.state == .poweredOn { search() } }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard let s = p.services?.first(where: { $0.uuid.uuidString.uppercased() == LaserReading.service }) else { sink.yield(.unavailable("Ce télémètre ne parle pas la langue attendue.")); return }
        p.discoverCharacteristics(LaserReading.distances.map { CBUUID(string: $0) }, for: s)
    }
    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: (any Error)?) {
        let useful = (s.characteristics ?? []).filter { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        guard !useful.isEmpty else { sink.yield(.unavailable("Ce télémètre ne parle pas la langue attendue.")); return }
        for c in useful { p.setNotifyValue(true, for: c) }
        sink.yield(.ready(p.name ?? "Télémètre"))
    }
    public func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: (any Error)?) {
        guard error == nil, let v = c.value.flatMap(LaserReading.metres) else { return }
        // La même mesure peut arriver par les deux chemins.
        if let last, last.value == v, Date().timeIntervalSince(last.at) < 1 { return }
        last = (v, Date())
        sink.yield(.reading(v))
    }
}
#endif
