import CoreBluetooth
import SwiftUI

final class DistoConnection: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let service = CBUUID(string: "3ab10100-f831-4395-b29d-570977d5bf94")
    private static let distance = CBUUID(string: "3ab10101-f831-4395-b29d-570977d5bf94")

    @Published private(set) var status = ""
    @Published private(set) var devices: [CBPeripheral] = []
    @Published private(set) var latest: Double?
    private var central: CBCentralManager?
    private var connected: CBPeripheral?

    func search() {
        latest = nil
        devices = []
        if let central {
            if let connected { central.cancelPeripheralConnection(connected) }
            start(central)
        } else {
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    func connect(_ device: CBPeripheral) {
        guard let central else { return }
        central.stopScan()
        connected = device
        devices = []
        status = "Connessione al DISTO…"
        central.connect(device)
    }

    func stop() {
        central?.stopScan()
        if let connected { central?.cancelPeripheralConnection(connected) }
        connected = nil
        devices = []
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) { start(central) }

    private func start(_ central: CBCentralManager) {
        central.stopScan()
        switch central.state {
        case .poweredOn:
            status = "Cerca un DISTO acceso con Bluetooth in modalità App."
            central.scanForPeripherals(withServices: [Self.service])
        case .poweredOff: status = "Attiva Bluetooth nelle impostazioni di iPhone."
        case .unauthorized: status = "Consenti a ReKit Foto di usare Bluetooth nelle impostazioni."
        case .unsupported: status = "Bluetooth LE non disponibile."
        default: status = "Avvio Bluetooth…"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if !devices.contains(where: { $0.identifier == peripheral.identifier }) { devices.append(peripheral) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        status = "Lettura del servizio DISTO…"
        peripheral.delegate = self
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        status = error?.localizedDescription ?? "Connessione al DISTO non riuscita."
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if connected?.identifier == peripheral.identifier { connected = nil; status = "DISTO scollegato." }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }), error == nil else {
            status = "Servizio di misura DISTO non disponibile."; return
        }
        peripheral.discoverCharacteristics([Self.distance], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let distance = service.characteristics?.first(where: { $0.uuid == Self.distance }), error == nil else {
            status = "Caratteristica di misura DISTO non disponibile."; return
        }
        peripheral.setNotifyValue(true, for: distance)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        status = characteristic.isNotifying && error == nil
            ? "DISTO collegato. Esegui la misura sul distanziometro." : "Ricezione delle misure non disponibile."
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.distance, error == nil, let bytes = characteristic.value, bytes.count == 4 else { return }
        let bits = bytes.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
        let meters = Double(Float(bitPattern: bits))
        guard meters.isFinite, (0.09...35).contains(meters) else { return }
        latest = meters
    }
}

struct DistoControls: View {
    @ObservedObject var connection: DistoConnection
    let use: (Double) -> Void

    var body: some View {
        Button { connection.search() } label: { Label("Collega DISTO Bluetooth", systemImage: "ruler") }
        if !connection.status.isEmpty { Text(connection.status).font(.footnote).foregroundStyle(.secondary) }
        ForEach(connection.devices, id: \.identifier) { device in
            Button(device.name ?? "Leica DISTO") { connection.connect(device) }
        }
        if let meters = connection.latest {
            Button("Usa misura DISTO \(meters.formatted(.number.precision(.fractionLength(3)))) m") { use(meters) }
        }
    }
}
