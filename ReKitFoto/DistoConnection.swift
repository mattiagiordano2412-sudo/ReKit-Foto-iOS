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
    private var searching = false
    private var timeout: DispatchWorkItem?

    func search() {
        stop()
        searching = true
        latest = nil
        if let central {
            start(central)
        } else {
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    func connect(_ device: CBPeripheral) {
        guard let central else { return }
        timeout?.cancel()
        searching = false
        central.stopScan()
        connected = device
        devices = []
        status = "Connessione al DISTO…"
        if device.state == .connected { readService(device) }
        else { central.connect(device) }
        scheduleTimeout { [weak self] in
            guard let self, self.connected?.identifier == device.identifier else { return }
            self.stop()
            self.status = "Il DISTO non ha risposto. Controlla la modalità Bluetooth del dispositivo e riprova."
        }
    }

    func stop() {
        searching = false
        timeout?.cancel()
        central?.stopScan()
        if let connected { central?.cancelPeripheralConnection(connected) }
        connected = nil
        devices = []
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if searching { start(central) }
        else if central.state != .poweredOn, connected != nil {
            stop()
            status = "Connessione Bluetooth interrotta."
        }
    }

    private func scheduleTimeout(_ action: @escaping () -> Void) {
        timeout?.cancel()
        let task = DispatchWorkItem(block: action)
        timeout = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 14, execute: task)
    }

    private func start(_ central: CBCentralManager) {
        central.stopScan()
        switch central.state {
        case .poweredOn:
            status = "Ricerca di un DISTO acceso con Bluetooth in modalità App…"
            devices = central.retrieveConnectedPeripherals(withServices: [Self.service])
            central.scanForPeripherals(withServices: nil)
            scheduleTimeout { [weak self] in
                guard let self, self.searching else { return }
                central.stopScan()
                self.searching = false
                self.status = self.devices.isEmpty
                    ? "Nessun DISTO trovato. Attiva il Bluetooth sul distanziometro e ripeti la ricerca."
                    : "Seleziona il distanziometro trovato."
            }
        case .poweredOff: status = "Attiva Bluetooth nelle impostazioni di iPhone."
        case .unauthorized: status = "Consenti a ReKit Foto di usare Bluetooth nelle impostazioni."
        case .unsupported: status = "Bluetooth LE non disponibile."
        default: status = "Avvio Bluetooth…"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard searching else { return }
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard localName.localizedCaseInsensitiveContains("DISTO") || services.contains(Self.service),
              !devices.contains(where: { $0.identifier == peripheral.identifier }) else { return }
        devices.append(peripheral)
        status = "Seleziona il distanziometro trovato." 
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard connected?.identifier == peripheral.identifier else { return }
        readService(peripheral)
    }

    private func readService(_ peripheral: CBPeripheral) {
        status = "Lettura del servizio DISTO…"
        peripheral.delegate = self
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        timeout?.cancel()
        connected = nil
        status = error?.localizedDescription ?? "Connessione al DISTO non riuscita."
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        timeout?.cancel()
        connected = nil
        status = "DISTO scollegato."
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }), error == nil else {
            timeout?.cancel()
            status = "Servizio di misura DISTO non disponibile."; return
        }
        peripheral.discoverCharacteristics([Self.distance], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        guard let distance = service.characteristics?.first(where: { $0.uuid == Self.distance }), error == nil else {
            timeout?.cancel()
            status = "Caratteristica di misura DISTO non disponibile."; return
        }
        guard distance.properties.contains(.notify) || distance.properties.contains(.indicate) else {
            timeout?.cancel()
            status = "Questo DISTO non espone le notifiche di misura."
            return
        }
        peripheral.setNotifyValue(true, for: distance)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard connected?.identifier == peripheral.identifier, characteristic.uuid == Self.distance else { return }
        timeout?.cancel()
        status = characteristic.isNotifying && error == nil
            ? "DISTO collegato. Esegui la misura sul distanziometro." : "Ricezione delle misure non disponibile."
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard connected?.identifier == peripheral.identifier, characteristic.uuid == Self.distance,
              error == nil, let bytes = characteristic.value, bytes.count == 4 else { return }
        let bits = bytes.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
        let meters = Double(Float(bitPattern: bits))
        guard meters.isFinite, (0.01...302).contains(meters) else { return }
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
