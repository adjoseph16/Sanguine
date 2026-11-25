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
    @Published private(set) var isWaitingForNextReading = false
    @Published private(set) var battery: Int?
    @Published private(set) var clockStatus = "Clock not checked"
    @Published private(set) var events: [String] = []
    @Published private(set) var rememberedCuff: SavedCuff?
    @Published private(set) var pairingIssue: PairingIssue?
    @Published private(set) var setupBusy = false
    @Published private(set) var setupError: String?
    @Published private(set) var setupActivated = false
    @Published private(set) var setupPickerVisible = false
    @Published private(set) var authorizedCuffs: [SavedCuff] = []
    var onMeasurement: ((Data, UUID, String) -> Void)?
    var onPairingIssue: ((PairingIssue) -> Void)?
    var onWillConnect: ((UUID) -> Bool)?

    private let pressureService = CBUUID(string: "1810")
    private let measurementID = CBUUID(string: "2A35")
    private let dateTimeID = CBUUID(string: "2A08")
    private let defaults: UserDefaults
    private let setup: CuffSetupManaging?
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var current: CBPeripheral?
    private var measurement: CBCharacteristic?
    private var deadline: Task<Void, Never>?
    private var pendingAction: Action?
    private var automaticReconnectPaused = false
    private var setupActivationPending = false
    private var setupIntent: SetupIntent?
    private var setupOperationID: UUID?
    private var setupDeadline: Task<Void, Never>?
    private let setupTimeout: Duration
    private var foregroundAllowed = true
    private var foregroundReconnectID: UUID?
    private var reportedBluetoothUnavailable = false
    private var streamWasReady = false
    private var receivedValidReading = false
    private var remoteDisconnectHandled = false
    private enum SetupIntent { case reconnect, scan, migrate, authorized(UUID) }
    private enum Action { case scan(Bool), reconnect }

    var hasRememberedCuff: Bool { rememberedCuff != nil }
    var isActive: Bool { isScanning || isConnecting || isReady || isWaitingForNextReading }
    var usesSystemSetup: Bool { setup != nil }
    var authorizedRememberedCuff: SavedCuff? {
        guard setupActivated, let saved = rememberedCuff else { return nil }
        return authorizedCuffs.first { $0.id == saved.id }
    }
    var canReconnectAfterRepair: Bool {
        pairingIssue?.canPairAgain == true && authorizedRememberedCuff != nil
    }
    var needsSetupConfirmation: Bool {
        usesSystemSetup && setupActivated && rememberedCuff.map { saved in
            !authorizedCuffs.contains(where: { $0.id == saved.id })
        } == true && pairingIssue?.canPairAgain != true
    }
    var canMigrateSavedCuff: Bool { needsSetupConfirmation && central == nil && !setupBusy }
    var canRemovePairingInApp: Bool {
        guard usesSystemSetup, setupActivated, let issue = pairingIssue else { return false }
        return authorizedCuffs.contains { $0.id == issue.deviceID }
    }
    // Exposed internally so tests can enforce Apple's migration-before-Bluetooth rule.
    var hasInitializedBluetooth: Bool { central != nil }

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, setup: CuffSetupFactory.make())
    }

    init(defaults: UserDefaults, setup: CuffSetupManaging?, setupTimeout: Duration = .seconds(15)) {
        self.defaults = defaults
        self.setup = setup
        self.setupTimeout = setupTimeout
        if let text = defaults.string(forKey: "cuffID"), let id = UUID(uuidString: text) {
            rememberedCuff = SavedCuff(id: id, name: defaults.string(forKey: "cuffName") ?? "Blood pressure cuff", model: defaults.string(forKey: "cuffModel"))
        }
        if let data = defaults.data(forKey: "pairingIssue") { pairingIssue = try? JSONDecoder().decode(PairingIssue.self, from: data) }
        super.init()
        if let issue = pairingIssue {
            status = issue.canPairAgain ? "Ready to pair again" : "Cuff pairing needs repair"
            detail = issue.explanation
        }
        setup?.onEvent = { [weak self] event in self?.handleSetup(event) }
        activateSetup()
    }

    func scan(byName: Bool = false) {
        // Leave time to choose a different cuff without an automatic attempt intervening.
        automaticReconnectPaused = true
        guard pairingIssue?.canPairAgain != false else { return }
        if usesSystemSetup {
            guard setupActivated else { queueSetupIntent(.scan); return }
            showSystemPicker(migrating: needsSetupConfirmation ? rememberedCuff : nil)
        }
        else { prepare(.scan(byName)) }
    }

    func reconnect() {
        guard pairingIssue?.canPairAgain != false else { return }
        if usesSystemSetup && !setupActivated { queueSetupIntent(.reconnect); return }
        automaticReconnectPaused = false
        if pairingIssue != nil && authorizedRememberedCuff == nil { scan(); return }
        if needsSetupConfirmation { confirmCuffSetup(); return }
        prepare(.reconnect)
    }

    func beginHomeVisit() { automaticReconnectPaused = false }

    func setForegroundActive(_ active: Bool) {
        foregroundAllowed = active
        if !active {
            foregroundReconnectID = nil
            setupIntent = nil
            stop()
        } else if let id = foregroundReconnectID {
            foregroundReconnectID = nil
            connectAuthorizedCuff(id: id)
        }
    }

    func reconnectIfIdle() {
        guard foregroundAllowed, pairingIssue == nil || canReconnectAfterRepair,
              hasRememberedCuff, !automaticReconnectPaused, !isActive,
              !setupBusy, !needsSetupConfirmation, pendingAction == nil else { return }
        if usesSystemSetup && !setupActivated { return }
        // Automatic retries never ask for Bluetooth permission or interrupt an unavailable radio.
        let managed = rememberedCuff.map { saved in authorizedCuffs.contains { $0.id == saved.id } } == true
        guard (usesSystemSetup && managed) || CBManager.authorization == .allowedAlways else { return }
        if let central, central.state != .poweredOn { return }
        prepare(.reconnect)
    }

    func disconnectForNow() {
        foregroundReconnectID = nil
        automaticReconnectPaused = true
        stop()
    }

    private func prepare(_ action: Action) {
        guard foregroundAllowed else { return }
        // Never initialize CoreBluetooth before an existing cuff's ASK migration.
        if usesSystemSetup && (!setupActivated || needsSetupConfirmation || setupBusy) { return }
        stop()
        if case .reconnect = action, let saved = rememberedCuff,
           onWillConnect?(saved.id) == false {
            status = "Waiting for local storage"
            detail = "Resolve the local storage message before connecting your cuff."
            return
        }
        pendingAction = action
        status = "Starting Bluetooth"
        detail = "Preparing to connect to your saved cuff. Keep it nearby and awake."
        isConnecting = true
        setDeadline(seconds: 15) { [weak self] in
            self?.fail("Bluetooth did not become ready", detail: "Check Bluetooth in iPhone Settings, then reconnect.")
        }
        if let central { centralManagerDidUpdateState(central) }
        else { central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
    }

    private func runPendingAction(_ central: CBCentralManager) {
        guard central.state == .poweredOn, let action = pendingAction else { return }
        pendingAction = nil
        deadline?.cancel()
        isConnecting = false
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
        guard pairingIssue?.canPairAgain != false else { return }
        guard let central, central.state == .poweredOn, let peripheral = peripherals[id] else { return }
        guard onWillConnect?(id) != false else { return }
        automaticReconnectPaused = false
        central.stopScan()
        deadline?.cancel()
        isScanning = false
        isConnecting = true
        isReady = false
        isWaitingForNextReading = false
        streamWasReady = false
        receivedValidReading = false
        remoteDisconnectHandled = false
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
        isWaitingForNextReading = false
        streamWasReady = false
        receivedValidReading = false
        remoteDisconnectHandled = false
        status = "Not connected"
        detail = "Keep Sanguine open when you want to receive readings."
    }

    func forget() {
        foregroundReconnectID = nil
        stop()
        defaults.removeObject(forKey: "cuffID")
        defaults.removeObject(forKey: "cuffName")
        defaults.removeObject(forKey: "cuffModel")
        // Forgetting an app preference must not bypass a confirmed pairing repair.
        if pairingIssue == nil { defaults.removeObject(forKey: "pairingIssue") }
        rememberedCuff = nil
        nearby = []
        peripherals = [:]
        record("Forgot selected cuff; iOS Bluetooth bonding is managed in Settings")
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        updateBluetoothState(central.state)
    }

    /// AccessorySetupKit gates CoreBluetooth availability on accessory approval.
    /// Its poweredOff state alone doesn't establish that the phone's radio is off.
    func updateBluetoothState(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            if reportedBluetoothUnavailable && !isActive {
                if let issue = pairingIssue {
                    status = canReconnectAfterRepair ? "Cuff is set up with iOS"
                        : (issue.canPairAgain ? "Ready to pair again" : "Cuff pairing needs repair")
                    detail = canReconnectAfterRepair
                        ? "Bluetooth is available to Sanguine. Wake your cuff to finish the measurement connection."
                        : issue.explanation
                } else if needsSetupConfirmation {
                    status = "Confirm cuff setup"
                    detail = "Confirm your existing cuff with iOS before reconnecting."
                } else {
                    status = hasRememberedCuff ? "Ready to reconnect" : "Not connected"
                    detail = "Bluetooth is available to Sanguine. Connect your cuff when you're ready."
                }
            }
            reportedBluetoothUnavailable = false
            if let central { runPendingAction(central) }
        case .unknown, .resetting:
            status = "Bluetooth is starting"
            detail = "Please wait a moment."
        case .poweredOff:
            stop()
            reportedBluetoothUnavailable = true
            if usesSystemSetup {
                status = "Cuff connection unavailable"
                detail = "iOS isn't making Bluetooth available to Sanguine right now. Check Bluetooth and this cuff's access in iPhone Settings, then reconnect."
                if setupActivated && authorizedCuffs.isEmpty {
                    status = "Finish iPhone cuff setup"
                    detail = "iOS hasn't made a cuff available to Sanguine. Complete iPhone cuff setup, or check Bluetooth and cuff access in Settings."
                }
            } else {
                status = "Bluetooth is off"
                detail = "Turn on Bluetooth in Settings, then scan again."
            }
        case .unauthorized:
            stop()
            reportedBluetoothUnavailable = true
            status = usesSystemSetup ? "Cuff access needed" : "Bluetooth access needed"
            detail = usesSystemSetup
                ? "Allow Sanguine to access this cuff in iPhone accessory settings, then reconnect."
                : "Allow Sanguine to use Bluetooth in Settings, then scan again."
        case .unsupported:
            stop()
            reportedBluetoothUnavailable = true
            status = "Bluetooth is unavailable"
            detail = "A physical iPhone is required to connect to the cuff."
        @unknown default:
            stop()
            reportedBluetoothUnavailable = true
            status = "Bluetooth is unavailable"
        }
        record("Bluetooth state: \(state.rawValue)")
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
        guard central === self.central, peripheral === current else { return }
        remoteDisconnectHandled = false
        isConnecting = !streamWasReady
        isWaitingForNextReading = streamWasReady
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
        guard central === self.central, peripheral === current else { return }
        if handlePairingFailure(error) { return }
        guard !remoteDisconnectHandled else { return }
        remoteDisconnectHandled = true
        waitAfterRemoteDisconnect()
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
        measurementStreamBecameReady(id: peripheral.identifier, name: peripheral.name ?? "Blood pressure cuff")
    }

    /// Invoked after the selected peripheral acknowledges measurement indications.
    /// The transport-independent transition also makes reconnection policy testable.
    func measurementStreamBecameReady(id: UUID, name: String) {
        deadline?.cancel()
        isConnecting = false
        isReady = true
        isWaitingForNextReading = false
        streamWasReady = true
        defaults.set(id.uuidString, forKey: "cuffID")
        defaults.set(name, forKey: "cuffName")
        rememberedCuff = SavedCuff(id: id, name: name, model: defaults.string(forKey: "cuffModel"))
        defaults.removeObject(forKey: "pairingIssue")
        pairingIssue = nil
        status = "Ready for a reading"
        detail = "Press START on your cuff. Keep Sanguine open until the reading arrives."
        record("Measurement indications enabled")
    }

    func receiveMeasurementPacket(_ data: Data, deviceID: UUID, deviceName: String) {
        // Receipt isn't a Health save, and malformed packets aren't a transfer.
        if (try? BloodPressureDecoder.decode(data)) != nil { receivedValidReading = true }
        onMeasurement?(data, deviceID, deviceName)
    }

    func waitAfterRemoteDisconnect() {
        deadline?.cancel()
        measurement = nil
        isReady = false
        let quiet = streamWasReady || receivedValidReading
        isWaitingForNextReading = quiet
        isConnecting = !quiet
        status = quiet ? "Waiting for next reading" : "Waiting for cuff"
        if receivedValidReading {
            detail = "A reading was received. Your cuff can disconnect between transfers; keep Sanguine open for the next measurement."
        } else if quiet {
            detail = "Your cuff disconnected after connecting successfully. Sanguine is quietly waiting for its next connection."
        } else {
            detail = "The cuff disconnected before setup finished. Sanguine is waiting to finish the connection when it is available."
        }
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
            receiveMeasurementPacket(data, deviceID: peripheral.identifier, deviceName: peripheral.name ?? "A&D UA-651BLE")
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
        beginPairingRepair(saved, reportedByCuff: true)
        return true
    }

    func startGuidedPairingRepair() {
        guard let saved = rememberedCuff,
              CuffCapabilities.hasSingleReceiverPairing(name: saved.name, model: saved.model) else { return }
        beginPairingRepair(saved, reportedByCuff: false)
    }

    private func beginPairingRepair(_ saved: SavedCuff, reportedByCuff: Bool) {
        foregroundReconnectID = nil
        stop()
        automaticReconnectPaused = true
        let issue = PairingIssue(deviceID: saved.id, deviceName: saved.name, detectedAt: .now, reportedByCuff: reportedByCuff)
        pairingIssue = issue
        defaults.set(try? JSONEncoder().encode(issue), forKey: "pairingIssue")
        status = "Cuff pairing needs repair"
        detail = issue.explanation
        record(reportedByCuff ? "Cuff reported removed pairing information; automatic retries paused" : "User started pairing repair; automatic retries paused")
        onPairingIssue?(issue)
    }
}


extension CuffConnection {
    func confirmCuffSetup() {
        guard hasRememberedCuff, !setupBusy else { return }
        guard setupActivated else { queueSetupIntent(.migrate); return }
        guard needsSetupConfirmation else { reconnect(); return }
        showSystemPicker(migrating: rememberedCuff)
    }

    func cancelSetup() {
        foregroundReconnectID = nil
        setupIntent = nil
        setupOperationID = nil
        setupDeadline?.cancel()
        setupActivationPending = false
        setupBusy = false
        setupPickerVisible = false
        setupActivated = false
        automaticReconnectPaused = true
        setupError = nil
        stop()
        setup?.invalidate()
        status = "Cuff setup cancelled"
        detail = "Your waiting readings are safe. Reconnect or start setup again when you're ready."
    }

    func restartSetup() {
        cancelSetup()
        setupError = nil
        activateSetup()
    }

    private func activateSetup() {
        guard let setup else { return }
        setupActivated = false
        setupActivationPending = true
        startSetupDeadline(presentation: false)
        setup.activate()
    }

    private func queueSetupIntent(_ intent: SetupIntent) {
        guard foregroundAllowed, !setupBusy else { return }
        setupIntent = intent
        setupError = nil
        status = "Starting iPhone cuff setup"
        detail = "Your request will continue when iPhone accessory setup is ready."
        if !setupActivationPending { activateSetup() }
    }

    private func startSetupDeadline(presentation: Bool) {
        setupDeadline?.cancel()
        let delay = setupTimeout
        setupDeadline = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            if presentation && self.setupPickerVisible { return }
            self.cancelSetup()
            self.status = presentation ? "iPhone setup didn't open" : "iPhone setup didn't become ready"
            self.setupError = "The setup request timed out. Tap Reconnect or Restart iPhone setup to try again."
            self.detail = self.setupError ?? "Try setup again."
        }
    }

    /// Select an exact accessory already approved by iOS. This also recovers
    /// a replacement UUID after a previous version missed the picker handoff.
    func connectAuthorizedCuff(id: UUID) {
        guard !setupBusy, pairingIssue?.canPairAgain != false else { return }
        guard setupActivated else { queueSetupIntent(.authorized(id)); return }
        guard let cuff = authorizedCuffs.first(where: { $0.id == id }) else {
            setupError = "This cuff is no longer approved by iOS. Use iPhone cuff setup to connect it again."
            return
        }
        acceptAuthorizedCuff(cuff)
    }

    private func acceptAuthorizedCuff(_ cuff: SavedCuff) {
        setupBusy = false
        setupPickerVisible = false
        setupOperationID = nil
        setupDeadline?.cancel()
        setupError = nil
        rememberedCuff = cuff
        defaults.set(cuff.id.uuidString, forKey: "cuffID")
        defaults.set(cuff.name, forKey: "cuffName")
        defaults.set(cuff.model, forKey: "cuffModel")
        // Migration of a stale bond isn't proof it has been repaired.
        guard pairingIssue?.canPairAgain != false else { return }
        guard foregroundAllowed else {
            foregroundReconnectID = cuff.id
            return
        }
        foregroundReconnectID = nil
        automaticReconnectPaused = false
        prepare(.reconnect)
    }

    private func showSystemPicker(migrating cuff: SavedCuff?) {
        guard foregroundAllowed, let setup, setupActivated, !setupBusy else { return }
        guard cuff == nil || central == nil else {
            setupError = "Close and reopen Sanguine to confirm existing cuff setup."
            return
        }
        stop()
        setupError = nil
        setupBusy = true
        setupPickerVisible = false
        setupOperationID = UUID()
        status = "Opening iPhone cuff setup"
        detail = "Follow the iPhone setup prompt. If it doesn't appear, you can cancel and retry here."
        startSetupDeadline(presentation: true)
        setup.showPicker(migrating: cuff)
    }

    private func handleSetup(_ event: CuffSetupEvent) {
        switch event {
        case .activated(let cuffs):
            authorizedCuffs = cuffs
            setupActivated = true
            setupActivationPending = false
            setupDeadline?.cancel()
            record("iOS accessory setup ready; authorized cuffs \(cuffs.count)")
            if let intent = setupIntent {
                setupIntent = nil
                switch intent {
                case .reconnect: reconnect()
                case .scan: scan()
                case .migrate: confirmCuffSetup()
                case .authorized(let id): connectAuthorizedCuff(id: id)
                }
            } else if needsSetupConfirmation && pairingIssue == nil {
                status = "Confirm cuff setup"
                detail = "One quick confirmation lets iOS manage this cuff and helps repair its pairing if it changes."
            } else if canReconnectAfterRepair {
                status = "Cuff is set up with iOS"
                detail = "Wake the cuff. Sanguine can now finish its Bluetooth connection without pairing again."
            }
        case .changed(let cuffs):
            // An authorization snapshot can briefly omit a cuff while setup is
            // still in progress. Only an explicit removal revokes the preference.
            authorizedCuffs = cuffs
        case .removed(let id):
            authorizedCuffs.removeAll { $0.id == id }
            if pairingIssue == nil, rememberedCuff?.id == id {
                forget()
                detail = "The cuff is no longer authorized for Sanguine in iOS accessory setup. Connect it again when you're ready."
            }
        case .pickerPresented:
            setupPickerVisible = true
            setupDeadline?.cancel()
            record("iOS accessory picker presented")
        case .authorizationPending:
            setupPickerVisible = false
            setupDeadline?.cancel()
            status = "Finishing iPhone cuff setup"
            detail = "The iPhone prompt closed. Waiting for iOS to finish authorizing the cuff."
            record("Waiting for iOS cuff authorization after picker dismissal")
        case .diagnostic(let message):
            record(message)
        case .selected(let cuff):
            if !authorizedCuffs.contains(where: { $0.id == cuff.id }) { authorizedCuffs.append(cuff) }
            record("iOS authorized the selected cuff; starting measurement connection")
            acceptAuthorizedCuff(cuff)
        case .dismissed:
            setupBusy = false
            setupPickerVisible = false
            setupOperationID = nil
            setupDeadline?.cancel()
            record("iOS accessory picker dismissed")
        case .failed(let message):
            setupBusy = false
            setupPickerVisible = false
            setupOperationID = nil
            setupDeadline?.cancel()
            setupError = message
            record("System cuff setup did not complete")
        case .invalidated(let message):
            setupBusy = false
            setupPickerVisible = false
            setupOperationID = nil
            setupDeadline?.cancel()
            setupActivationPending = false
            setupIntent = nil
            setupActivated = false
            setupError = message
            stop()
        }
    }

    func removePairingForRecovery() async {
        guard let setup, canRemovePairingInApp, !setupBusy, let issue = pairingIssue else { return }
        releaseBluetooth()
        let operation = UUID()
        setupOperationID = operation
        setupBusy = true
        setupError = nil
        do {
            try await setup.remove(id: issue.deviceID)
            guard setupOperationID == operation else { return }
            setupBusy = false
            setupOperationID = nil
            markOldPairingRemoved()
        } catch {
            guard setupOperationID == operation else { return }
            setupBusy = false
            setupOperationID = nil
            setupError = "The old pairing wasn't removed. \(error.localizedDescription) You can retry or use Bluetooth Settings below."
        }
    }

    func confirmManualPairingRemoval() {
        guard pairingIssue != nil, !setupBusy else { return }
        releaseBluetooth()
        markOldPairingRemoved()
    }

    private func releaseBluetooth() {
        stop()
        central?.delegate = nil
        central = nil
        peripherals = [:]
        nearby = []
    }

    private func markOldPairingRemoved() {
        guard var issue = pairingIssue else { return }
        issue.oldPairingRemoved = true
        pairingIssue = issue
        defaults.set(try? JSONEncoder().encode(issue), forKey: "pairingIssue")
        status = "Ready to pair again"
        detail = "Hold START on the cuff until Pr appears, release, then connect it again."
        record("Old pairing removal confirmed; ready for fresh setup")
    }
}
