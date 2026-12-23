#if canImport(CoreBluetooth)
@preconcurrency import CoreBluetooth
import CyberCore
import Foundation

/// Écoute passive des annonces BLE : aucune connexion n'est initiée.
/// En arrière-plan, iOS n'autorise pas la recherche sans filtre de service : le radar fonctionne au premier plan.
public final class BLEScanner: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    public enum Event: Sendable {
        case ready
        case unavailable(String)
        case advertisement(BLEAdvertisement)
    }
    // Tout l'état est confiné à cette file.
    private let queue = DispatchQueue(label: "cyberwatch.ble")
    private var central: CBCentralManager?
    private var continuation: AsyncStream<Event>.Continuation?

    public override init() { super.init() }

    public func events() -> AsyncStream<Event> {
        AsyncStream(bufferingPolicy: .bufferingNewest(512)) { c in
            queue.async {
                self.stop()
                self.continuation = c
                // La création du gestionnaire déclenche la demande d'autorisation système.
                self.central = CBCentralManager(delegate: self, queue: self.queue, options: [CBCentralManagerOptionShowPowerAlertKey: true])
            }
            // Capture forte voulue : CoreBluetooth ne retient pas son délégué. Le flux garde donc le scanner en vie,
            // même créé à la volée (« BLEScanner().events() »), et le libère à la fin de l'écoute.
            c.onTermination = { _ in self.queue.async { self.stop() } }
        }
    }

    private func stop() {
        if central?.state == .poweredOn { central?.stopScan() }
        central?.delegate = nil
        central = nil
        continuation = nil
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            continuation?.yield(.ready)
            // Périphériques déjà connectés au système exposant des services courants.
            let known = ["180F", "180A", "180D", "1812", "1800", "1801"].map { CBUUID(string: $0) }
            for p in central.retrieveConnectedPeripherals(withServices: known) {
                continuation?.yield(.advertisement(BLEAdvertisement(id: p.identifier, name: p.name, rssi: 127, isConnected: true, date: Date())))
            }
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .unauthorized: continuation?.yield(.unavailable("Accès Bluetooth refusé. Activez-le dans Réglages › Confidentialité › Bluetooth."))
        case .poweredOff: continuation?.yield(.unavailable("Le Bluetooth est désactivé."))
        case .unsupported: continuation?.yield(.unavailable("Bluetooth LE indisponible sur cet appareil (cas du simulateur)."))
        case .resetting, .unknown: break
        @unknown default: break
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData d: [String: Any], rssi: NSNumber) {
        continuation?.yield(.advertisement(BLEAdvertisement(
            id: p.identifier,
            name: d[CBAdvertisementDataLocalNameKey] as? String ?? p.name,
            rssi: rssi.intValue,
            // Beaucoup d'objets n'annoncent leur service que dans les « données de service ».
            serviceUUIDs: ((d[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
                + (d[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]).keys).map(\.uuidString),
            manufacturerData: d[CBAdvertisementDataManufacturerDataKey] as? Data,
            isConnectable: (d[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? false,
            isConnected: p.state == .connected,
            date: Date())))
    }
}
#endif
