import Foundation
import CoreBluetooth
import Combine

struct NearbyCuff: Identifiable {
    let id: UUID
    let name: String
    let signal: Int
}

struct SavedCuff: Equatable {
    let id: UUID
    let name: String
    var model: String? = nil
}

@MainActor
// CoreBluetooth delegates run on the main queue supplied when creating the central.
final class CuffConnection: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    @Published private(set) var status = "Not connected"
    @Published private(set) var detail = "Connect your A&D UA-651BLE to get started."
    @Published private(set) var nearby: [NearbyCuff] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isReady = false
    @Published private(set) var battery: Int?
    @Published private(set) var clockStatus = "Clock not checked"
    @Published private(set) var events: [String] = []
    @Published private(set) var rememberedCuff: SavedCuff?
    @Published private(set) var pairingIssue: PairingIssue?
    var onMeasurement: ((Data, UUID, String) -> Void)?
    var onPairingIssue: ((PairingIssue) -> Void)?
    var onWillConnect: ((UUID) -> Bool)?

    private let pressureService = CBUUID(string: "1810")
    private let measurementID = CBUUID(string: "2A35")
    private let dateTimeID = CBUUID(string: "2A08")
    private let defaults: UserDefaults
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var current: CBPeripheral?
    private var measurement: CBCharacteristic?
    private var deadline: Task<Void, Never>?
    private var pendingAction: Action?
    private var automaticReconnectPaused = false
    private enum Action { case scan(Bool), reconnect }

    var hasRememberedCuff: Bool { rememberedCuff != nil }
    var isActive: Bool { isScanning || isConnecting || isReady }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let text = defaults.string(forKey: "cuffID"), let id = UUID(uuidString: text) {
            rememberedCuff = SavedCuff(id: id, name: defaults.string(forKey: "cuffName") ?? "Blood pressure cuff", model: defaults.string(forKey: "cuffModel"))
        }
        if let data = defaults.data(forKey: "pairingIssue") { pairingIssue = try? JSONDecoder().decode(PairingIssue.self, from: data) }
        super.init()
    }

    func scan(byName: Bool = false) {
        // Leave time to choose a different cuff without an automatic attempt intervening.
        automaticReconnectPaused = true
        prepare(.scan(byName))
    }

    func reconnect() {
        automaticReconnectPaused = false
        prepare(.reconnect)
    }

    func beginHomeVisit() { automaticReconnectPaused = false }

    func reconnectIfIdle() {
        guard pairingIssue == nil, hasRememberedCuff, !automaticReconnectPaused, !isActive, pendingAction == nil else { return }
        // Automatic retries never ask for Bluetooth permission or interrupt an unavailable radio.
        guard CBManager.authorization == .allowedAlways else { return }
        if let central, central.state != .poweredOn { return }
        prepare(.reconnect)
    }

    func disconnectForNow() {
        automaticReconnectPaused = true
        stop()
    }

    private func prepare(_ action: Action) {
        stop()
        pendingAction = action
        if let central { runPendingAction(central) }
        else { central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
    }

    private func runPendingAction(_ central: CBCentralManager) {
        guard central.state == .poweredOn, let action = pendingAction else { return }
        pendingAction = nil
        switch action {
        case .scan(let byName):
            nearby = []
            peripherals = [:]
            isScanning = true
            status = "Looking for your cuff"
            detail = "Hold START on the cuff until Pr appears, then release. Select it below."
            central.scanForPeripherals(withServices: byName ? nil : [pressureService], options: nil)
            record(byName ? "Scanning by advertised name" : "Scanning for Blood Pressure Service")
            setDeadline(seconds: 45) { [weak self] in
                guard let self else { return }
                self.central?.stopScan()
                self.isScanning = false
                self.status = self.nearby.isEmpty ? "No cuff found" : "Choose your cuff"
                self.detail = self.nearby.isEmpty ? "Enter pairing mode again and retry. If needed, use Find by name." : "Select your UA-651BLE below."
            }
        case .reconnect:
            guard let saved = rememberedCuff,
                  let peripheral = central.retrievePeripherals(withIdentifiers: [saved.id]).first else {
                status = "Scan to find your cuff"
                detail = "The previous cuff is not available. Put it in pairing mode and scan again."
                return
            }
            peripherals[peripheral.identifier] = peripheral
            connect(id: peripheral.identifier)
        }
    }

    func connect(id: UUID) {
        guard let central, central.state == .poweredOn, let peripheral = peripherals[id] else { return }
        guard onWillConnect?(id) != false else { return }
        automaticReconnectPaused = false
        central.stopScan()
        deadline?.cancel()
        isScanning = false
        isConnecting = true
        isReady = false
        battery = nil
        clockStatus = "Checking cuff clock"
        current = peripheral
        peripheral.delegate = self
        status = "Connecting"
        detail = "Keep the cuff nearby and awake. Accept the iPhone pairing prompt if shown."
        record("Connecting to selected cuff")
        central.connect(peripheral, options: [CBConnectPeripheralOptionEnableAutoReconnect: true])
        setDeadline(seconds: 30) { [weak self] in
            self?.fail("Connection timed out", detail: "Wake the cuff or enter pairing mode, then reconnect.")
        }
    }

    func stop() {
        pendingAction = nil
        deadline?.cancel()
        central?.stopScan()
        if let current { central?.cancelPeripheralConnection(current) }
        current = nil
        measurement = nil
        isScanning = false
        isConnecting = false
        isReady = false
        status = "Not connected"
        detail = "Keep Sanguine open when you want to receive readings."
    }

    func forget() {
        stop()
        defaults.removeObject(forKey: "cuffID")
        defaults.removeObject(forKey: "cuffName")
        defaults.removeObject(forKey: "cuffModel")
        defaults.removeObject(forKey: "pairingIssue")
        pairingIssue = nil
        rememberedCuff = nil
        nearby = []
        peripherals = [:]
        record("Forgot selected cuff; iOS Bluetooth bonding is managed in Settings")
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: runPendingAction(central)
        case .unknown, .resetting:
            status = "Bluetooth is starting"
            detail = "Please wait a moment."
        case .poweredOff:
            stop()
            status = "Bluetooth is off"
            detail = "Turn on Bluetooth in Settings, then scan again."
        case .unauthorized:
            stop()
            status = "Bluetooth access needed"
            detail = "Allow Sanguine to use Bluetooth in Settings, then scan again."
        case .unsupported:
            stop()
            status = "Bluetooth is unavailable"
            detail = "A physical iPhone is required to connect to the cuff."
        @unknown default:
            stop()
            status = "Bluetooth is unavailable"
        }
        record("Bluetooth state: \(central.state.rawValue)")
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard isScanning else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "Blood pressure cuff"
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let normalized = name.uppercased().filter { $0.isLetter || $0.isNumber }
        guard services.contains(pressureService) || normalized.contains("UA651") else { return }
        peripherals[peripheral.identifier] = peripheral
        let candidate = NearbyCuff(id: peripheral.identifier, name: name, signal: RSSI.intValue)
        nearby.removeAll { $0.id == candidate.id }
        nearby.append(candidate)
        nearby.sort { $0.signal > $1.signal }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === current else { return }
        status = "Preparing cuff"
        record("Connected; discovering services")
        // A reconnect may have waited much longer than an initial connection attempt.
        // Bound service setup from this new connection, not from the previous reading.
        setDeadline(seconds: 30) { [weak self] in
            self?.fail("Cuff setup timed out", detail: "The cuff connected but did not finish preparing. Please reconnect.")
        }
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === current else { return }
        if handlePairingFailure(error) { return }
        fail("Could not connect", detail: error?.localizedDescription ?? "Enter pairing mode and try again.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        handleDisconnection(central, peripheral: peripheral, isReconnecting: false, error: error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        timestamp: CFAbsoluteTime, isReconnecting: Bool, error: Error?) {
        handleDisconnection(central, peripheral: peripheral, isReconnecting: isReconnecting, error: error)
    }

    private func handleDisconnection(_ central: CBCentralManager, peripheral: CBPeripheral,
                                     isReconnecting: Bool, error: Error?) {
        // Explicit Disconnect, Forget and app-background actions clear current, so they
        // never restart a connection. Keep an unexpected remote disconnect recoverable.
        guard peripheral === current else { return }
        if handlePairingFailure(error) { return }
        deadline?.cancel()
        measurement = nil
        isReady = false
        isConnecting = true
        status = "Waiting for cuff"
        detail = "The cuff ended its connection. Sanguine will reconnect automatically when it is available for your next reading. Keep the app open."
        if let error {
            let reason = error as NSError
            record("Remote disconnect: \(reason.domain) code \(reason.code)")
        } else {
            record("Cuff ended connection without an error")
        }
        if isReconnecting {
            record("iOS is automatically reconnecting to the cuff")
        } else {
            // CoreBluetooth connection requests can remain pending until the cuff
            // advertises again. Do not impose a timeout and create gaps between readings.
            central.connect(peripheral, options: [CBConnectPeripheralOptionEnableAutoReconnect: true])
            record("Waiting for the cuff with a pending reconnect request")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === current else { return }
        if handlePairingFailure(error) { return }
        guard error == nil, let services = peripheral.services else {
            fail("Could not read cuff services", detail: error?.localizedDescription ?? "Reconnect and try again.")
            return
        }
        guard services.contains(where: { $0.uuid == pressureService }) else {
            fail("Unsupported cuff", detail: "This device does not expose the standard Blood Pressure Service.")
            return
        }
        for service in services {
            record("Service \(service.uuid.uuidString)")
            if [pressureService, CBUUID(string: "180F"), CBUUID(string: "180A")].contains(service.uuid) {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === current else { return }
        if handlePairingFailure(error) { return }
        if service.uuid == pressureService {
            guard error == nil, let characteristic = service.characteristics?.first(where: { $0.uuid == measurementID }),
                  characteristic.properties.contains(.indicate) else {
                fail("Measurement transfer unavailable", detail: "The cuff did not expose the expected measurement indications. Reconnect and retry.")
                return
            }
            measurement = characteristic
            for item in service.characteristics ?? [] { record("Characteristic \(item.uuid.uuidString), properties \(item.properties.rawValue)") }
            if let clock = service.characteristics?.first(where: { $0.uuid == dateTimeID }), clock.properties.contains(.write) {
                clockStatus = "Setting cuff clock"
                peripheral.writeValue(BloodPressureDecoder.clockValue(at: .now), for: clock, type: .withResponse)
            } else {
                clockStatus = "Clock update unavailable; check reading times"
                subscribe(peripheral)
            }
            if let feature = service.characteristics?.first(where: { $0.uuid == CBUUID(string: "2A49") }), feature.properties.contains(.read) {
                peripheral.readValue(for: feature)
            }
        } else {
            for item in service.characteristics ?? [] where ["2A19", "2A24"].contains(item.uuid.uuidString) && item.properties.contains(.read) {
                peripheral.readValue(for: item)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === current, characteristic.uuid == dateTimeID else { return }
        if handlePairingFailure(error) { return }
        clockStatus = error == nil ? "Cuff clock set from iPhone" : "Clock update failed; check reading times"
        record(error == nil ? "Clock write acknowledged" : "Clock write failed")
        subscribe(peripheral)
    }

    private func subscribe(_ peripheral: CBPeripheral) {
        guard let measurement else { return }
        peripheral.setNotifyValue(true, for: measurement)
        record("Enabling measurement indications")
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === current, characteristic.uuid == measurementID else { return }
        if handlePairingFailure(error) { return }
        guard error == nil, characteristic.isNotifying else {
            fail("Could not receive readings", detail: error?.localizedDescription ?? "Accept the pairing request and reconnect.")
            return
        }
        deadline?.cancel()
        isConnecting = false
        isReady = true
        defaults.set(peripheral.identifier.uuidString, forKey: "cuffID")
        let name = peripheral.name ?? "Blood pressure cuff"
        defaults.set(name, forKey: "cuffName")
        rememberedCuff = SavedCuff(id: peripheral.identifier, name: name, model: defaults.string(forKey: "cuffModel"))
        defaults.removeObject(forKey: "pairingIssue")
        pairingIssue = nil
        status = "Ready for a reading"
        detail = "Press START on your cuff. Keep Sanguine open until the reading arrives."
        record("Measurement indications enabled")
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === current else { return }
        if handlePairingFailure(error) { return }
        guard error == nil, let data = characteristic.value else {
            record("Characteristic read failed: \(characteristic.uuid.uuidString)")
            if characteristic.uuid == measurementID {
                detail = "A reading could not be received. Please reconnect and try again."
            }
            return
        }
        switch characteristic.uuid.uuidString {
        case "2A35":
            record("Received measurement packet (\(data.count) bytes)")
            onMeasurement?(data, peripheral.identifier, peripheral.name ?? "A&D UA-651BLE")
        case "2A19":
            if let percent = data.first, percent <= 100 { battery = Int(percent) }
        case "2A24":
            if let model = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                defaults.set(model, forKey: "cuffModel")
                rememberedCuff?.model = model
            }
            record("Model information received")
        case "2A49": record("Blood pressure feature information received")
        default: break
        }
    }

    private func fail(_ title: String, detail: String) {
        stop()
        status = title
        self.detail = detail
        record(title)
    }

    private func record(_ text: String) {
        events.append(text)
        if events.count > 60 { events.removeFirst(events.count - 60) }
    }

    private func setDeadline(seconds: UInt64, action: @escaping @MainActor () -> Void) {
        deadline?.cancel()
        deadline = Task {
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
            catch { return }
            guard !Task.isCancelled else { return }
            action()
        }
    }

    @discardableResult
    func handlePairingFailure(_ error: Error?) -> Bool {
        guard CuffCapabilities.isRemovedPairingError(error), let saved = rememberedCuff,
              CuffCapabilities.hasSingleReceiverPairing(name: saved.name, model: saved.model) else { return false }
        stop()
        automaticReconnectPaused = true
        let issue = pairingIssue ?? PairingIssue(deviceID: saved.id, deviceName: saved.name, detectedAt: .now)
        pairingIssue = issue
        defaults.set(try? JSONEncoder().encode(issue), forKey: "pairingIssue")
        status = "Cuff pairing needs repair"
        detail = "This cuff no longer recognizes this iPhone's pairing. This model remembers one phone, so pairing it with another phone can cause this."
        record("Cuff reported removed pairing information; automatic retries paused")
        onPairingIssue?(issue)
        return true
    }
}
