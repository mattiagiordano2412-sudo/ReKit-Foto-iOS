import CoreBluetooth
import Combine
import SwiftUI

final class DistoConnection: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let service = CBUUID(string: "3ab10100-f831-4395-b29d-570977d5bf94")
    private static let distance = CBUUID(string: "3ab10101-f831-4395-b29d-570977d5bf94")

    @Published private(set) var status = ""
    @Published private(set) var devices: [CBPeripheral] = []
    @Published private(set) var latest: Double?
    @Published private(set) var isReady = false
    @Published private(set) var isConnecting = false
    let measurements = PassthroughSubject<Double, Never>()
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
        guard let central, central.state == .poweredOn, !isConnecting, !isReady else { return }
        searching = false
        central.stopScan()
        connected = device
        latest = nil
        isConnecting = true
        status = "Connessione Bluetooth a \(device.name ?? "DISTO")…"
        monitor(device, message: "Connessione Bluetooth scaduta. Controlla che il DISTO sia in modalità App e riprova.")
        if device.state == .connected { readService(device) }
        else { central.connect(device) }
    }

    func stop() {
        searching = false
        timeout?.cancel()
        central?.stopScan()
        if let connected { central?.cancelPeripheralConnection(connected) }
        connected = nil
        devices = []
        latest = nil
        isReady = false
        isConnecting = false
    }

    private func fail(_ peripheral: CBPeripheral, message: String) {
        guard connected?.identifier == peripheral.identifier else { return }
        timeout?.cancel()
        connected = nil
        isConnecting = false
        isReady = false
        latest = nil
        central?.cancelPeripheralConnection(peripheral)
        status = message
    }

    private func monitor(_ peripheral: CBPeripheral, message: String) {
        scheduleTimeout { [weak self, weak peripheral] in
            guard let peripheral else { return }
            self?.fail(peripheral, message: message)
        }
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
        status = "Bluetooth collegato. Ricerca del servizio di misura…"
        monitor(peripheral, message: "Collegato via Bluetooth, ma il servizio di misura non risponde. Controlla la modalità App sul DISTO.")
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        fail(peripheral, message: "Connessione al DISTO non riuscita. " + (error?.localizedDescription ?? "Riprova."))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        timeout?.cancel()
        connected = nil
        latest = nil
        isReady = false
        isConnecting = false
        status = "DISTO scollegato. Selezionalo per ricollegarlo."
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }), error == nil else {
            fail(peripheral, message: "Il dispositivo non espone il servizio di misura DISTO. Verifica la modalità App, oppure usa la modalità tastiera Bluetooth se supportata.")
            return
        }
        status = "Servizio di misura trovato. Attivazione della ricezione…"
        monitor(peripheral, message: "Il DISTO non ha attivato la ricezione. Verifica la modalità App e l’eventuale richiesta di abbinamento su iPhone.")
        peripheral.discoverCharacteristics([Self.distance], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard connected?.identifier == peripheral.identifier else { return }
        guard let distance = service.characteristics?.first(where: { $0.uuid == Self.distance }), error == nil else {
            fail(peripheral, message: "Il servizio DISTO non espone la lettura delle distanze.")
            return
        }
        guard distance.properties.contains(.notify) || distance.properties.contains(.indicate) else {
            fail(peripheral, message: "Questo profilo DISTO non espone le notifiche di misura.")
            return
        }
        peripheral.setNotifyValue(true, for: distance)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard connected?.identifier == peripheral.identifier, characteristic.uuid == Self.distance else { return }
        guard characteristic.isNotifying && error == nil else {
            fail(peripheral, message: "Ricezione DISTO rifiutata. Verifica la modalità App e l’abbinamento Bluetooth su iPhone.")
            return
        }
        timeout?.cancel()
        isConnecting = false
        isReady = true
        status = peripheral.name?.localizedCaseInsensitiveContains("D810") == true
            ? "DISTO D810 pronto. Esegui una nuova misura o premi = per inviare il risultato sul display."
            : "DISTO pronto. Esegui una nuova misura di distanza."
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard connected?.identifier == peripheral.identifier, characteristic.uuid == Self.distance else { return }
        guard error == nil, let bytes = characteristic.value, bytes.count == 4 else {
            latest = nil
            status = "ReKit non è riuscito a leggere il dato ricevuto dal DISTO."
            return
        }
        let bits = bytes.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
        let meters = Double(Float(bitPattern: bits))
        guard meters.isFinite, (0.01...302).contains(meters) else {
            latest = nil
            status = "ReKit ha ricevuto un valore fuori intervallo. Esegui una misura di distanza semplice."
            return
        }
        latest = meters
        status = "Ricevuti \(meters.formatted(.number.precision(.fractionLength(3)))) m dal DISTO."
        measurements.send(meters)
    }
}

struct DistoControls: View {
    @ObservedObject var connection: DistoConnection
    var fillsAutomatically = false
    let use: (Double) -> Void

    var body: some View {
        Button { connection.search() } label: { Label("Cerca DISTO Bluetooth", systemImage: "ruler") }
            .buttonStyle(.borderless).foregroundStyle(.primary).disabled(connection.isConnecting)
            .onReceive(connection.measurements) { meters in
                if fillsAutomatically { use(meters) }
            }
        if !connection.status.isEmpty { Text(connection.status).font(.footnote).foregroundStyle(.primary) }
        ForEach(connection.devices, id: \.identifier) { device in
            Button { connection.connect(device) } label: {
                Label("Collega " + (device.name ?? "Leica DISTO"), systemImage: "link")
            }.buttonStyle(.borderless).foregroundStyle(.primary).disabled(connection.isConnecting || connection.isReady)
        }
        if !fillsAutomatically, let meters = connection.latest {
            Button("Usa misura DISTO \(meters.formatted(.number.precision(.fractionLength(3)))) m") { use(meters) }
        }
    }
}


struct DistoMeasureSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var connection: DistoConnection
    let title: String
    let use: (Double) -> Void
    @State private var received = false
    @State private var keyboardValue = ""
    @State private var keyboardMode = false
    @FocusState private var keyboardFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if connection.isReady {
                        Text("Esegui una misura sul DISTO. ReKit inserirà il prossimo valore nella quota selezionata.")
                    }
                    DistoControls(connection: connection, fillsAutomatically: true, use: accept)
                }
                if !connection.isReady {
                    Section {
                        Toggle("DISTO come tastiera Bluetooth", isOn: $keyboardMode)
                        if keyboardMode {
                            Text("Sul DISTO seleziona la modalità numerica, con unità in metri, e collegalo nelle impostazioni Bluetooth dell’iPhone.")
                                .font(.footnote)
                            TextField("Valore ricevuto in metri", text: $keyboardValue)
                                .keyboardType(.decimalPad).focused($keyboardFocused)
                                .onSubmit(useKeyboardValue)
                            Button("Usa valore ricevuto", action: useKeyboardValue)
                                .disabled(keyboardDistance(keyboardValue) == nil)
                        }
                    }
                    .onChange(of: keyboardMode) { keyboardFocused = $0 }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func accept(_ value: Double) {
        guard !received else { return }
        received = true
        use(value)
        dismiss()
    }

    private func useKeyboardValue() {
        if let value = keyboardDistance(keyboardValue) { accept(value) }
    }

    private func keyboardDistance(_ input: String) -> Double? {
        guard let value = SurveyRecord.meters(input), (0.01...302).contains(value) else { return nil }
        return value
    }
}

struct DistoDistanceField: View {
    let title: String
    @Binding var text: String
    @ObservedObject var connection: DistoConnection
    var signed = false
    var identifier = ""
    @State private var measuring = false
    @FocusState private var editing: Bool

    var body: some View {
        HStack {
            TextField(title, text: $text)
                .keyboardType(signed ? .numbersAndPunctuation : .decimalPad)
                .focused($editing)
                .accessibilityIdentifier(identifier)
            Button("Misura DISTO", action: startMeasurement).buttonStyle(.borderless).foregroundStyle(.primary)
                .accessibilityLabel("Misura DISTO, " + title)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if editing {
                    Spacer()
                    Button("Misura DISTO", action: startMeasurement)
                }
            }
        }
        .sheet(isPresented: $measuring) {
            DistoMeasureSheet(connection: connection, title: title) {
                text = $0.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
            }
        }
    }

    private func startMeasurement() {
        editing = false
        measuring = true
    }
}
