import Foundation
import AccessorySetupKit
import CoreBluetooth
import UIKit

/// Keeps OS accessory authorization separate from the measurement transport.
/// Selection is delivered only after the system picker has dismissed.
enum CuffSetupEvent {
    case activated([SavedCuff])
    case changed([SavedCuff])
    case selected(SavedCuff)
    case dismissed
    case pickerPresented
    case authorizationPending
    case removed(UUID)
    case diagnostic(String)
    case failed(String)
    case invalidated(String)
}

@MainActor
protocol CuffSetupManaging: AnyObject {
    var onEvent: ((CuffSetupEvent) -> Void)? { get set }
    func activate()
    func invalidate()
    func showPicker(migrating cuff: SavedCuff?)
    func remove(id: UUID) async throws
}

@MainActor
enum CuffSetupFactory {
    static func make() -> CuffSetupManaging? {
        // AccessorySetupKit discovery and removal require a physical iPhone.
        #if !targetEnvironment(simulator)
        if #available(iOS 18.0, *) { return SystemCuffSetup() }
        #endif
        return nil
    }
}

@available(iOS 18.0, *)
@MainActor
final class SystemCuffSetup: CuffSetupManaging {
    var onEvent: ((CuffSetupEvent) -> Void)?
    private var session: ASAccessorySession?
    private let information: [String: Any]
    private var handoff = CuffPickerHandoff()
    private var generation = UUID()
    private var authorizationDeadline: Task<Void, Never>?

    init(information: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        self.information = information
    }

    deinit { session?.invalidate() }

    private var accessories: [SavedCuff] {
        (session?.accessories ?? []).compactMap { accessory in
            guard accessory.state == .authorized, let id = accessory.bluetoothIdentifier else { return nil }
            return SavedCuff(id: id, name: accessory.displayName, model: "UA-651BLE")
        }
    }

    func activate() {
        // Invalid Info.plist declarations terminate the process inside Apple's
        // initializer, before an error event can be handled. Check before creating it.
        if let error = CuffSetupConfiguration.validationError(in: information) {
            onEvent?(.invalidated(error))
            return
        }
        generation = UUID()
        let activeGeneration = generation
        handoff.cancel()
        authorizationDeadline?.cancel()
        let previous = session
        let activeSession = ASAccessorySession()
        session = activeSession
        previous?.invalidate()
        activeSession.activate(on: .main) { [weak self, weak activeSession] event in
            // The session is explicitly bound to the main queue. Ignore callbacks
            // from a replaced session, including its invalidation event.
            MainActor.assumeIsolated {
                guard let self, let activeSession, self.session === activeSession,
                      self.generation == activeGeneration else { return }
                self.handle(event)
            }
        }
    }

    func invalidate() {
        generation = UUID()
        handoff.cancel()
        authorizationDeadline?.cancel()
        let previous = session
        session = nil
        previous?.invalidate()
    }

    private func handle(_ event: ASAccessoryEvent) {
        onEvent?(.diagnostic("iOS setup event \(event.eventType.rawValue); accessory state \(event.accessory.map { String($0.state.rawValue) } ?? "none"); authorized cuffs \(accessories.count)"))
        switch event.eventType {
        case .activated: onEvent?(.activated(accessories))
        case .accessoryAdded:
            // The initial event can still be awaiting authorization. Keep its ID
            // so accessoryChanged can finish the handoff, even after dismissal.
            if let id = event.accessory?.bluetoothIdentifier { handoff.added(id: id) }
            onEvent?(.changed(accessories))
            deliverSelectionIfReady()
        case .accessoryChanged, .migrationComplete:
            onEvent?(.changed(accessories))
            if let accessory = event.accessory, accessory.state == .unauthorized,
               let id = accessory.bluetoothIdentifier { onEvent?(.removed(id)) }
            deliverSelectionIfReady()
        case .accessoryRemoved:
            onEvent?(.changed(accessories))
            if let id = event.accessory?.bluetoothIdentifier { onEvent?(.removed(id)) }
        case .pickerDidPresent, .pickerSetupPairing, .pickerSetupBridging, .pickerSetupRename:
            guard handoff.requestID != nil else { return }
            handoff.presented()
            onEvent?(.pickerPresented)
        case .pickerSetupFailed:
            pickerFailed(event.error?.localizedDescription ?? "The cuff could not be set up. Enter Pr mode again and retry.")
        case .pickerDidDismiss:
            guard handoff.requestID != nil else { return }
            handoff.dismissed()
            if let error = handoff.error {
                invalidate()
                onEvent?(.invalidated(error))
                onEvent?(.dismissed)
            } else if deliverSelectionIfReady() {
                onEvent?(.dismissed)
            } else {
                // Authorization/snapshot events can follow dismissal even when
                // no accessoryAdded event was delivered. Keep a bounded window.
                onEvent?(.authorizationPending)
                waitForAuthorization()
            }
        case .invalidated:
            handoff.cancel()
            authorizationDeadline?.cancel()
            onEvent?(.invalidated(event.error?.localizedDescription ?? "iPhone cuff setup is unavailable. Retry setup or close and reopen Sanguine."))
        default: break
        }
    }

    @discardableResult
    private func deliverSelectionIfReady() -> Bool {
        guard let cuff = handoff.takeSelection(authorized: accessories) else { return false }
        authorizationDeadline?.cancel()
        onEvent?(.selected(cuff))
        return true
    }

    private func pickerFailed(_ message: String) {
        guard handoff.requestID != nil else { return }
        handoff.failed(message)
        if handoff.isVisible {
            // Apple requires dismissal before presenting another picker.
            onEvent?(.diagnostic("iOS setup failed; waiting for picker dismissal"))
        } else {
            invalidate()
            onEvent?(.invalidated(message))
        }
    }

    private func waitForAuthorization() {
        authorizationDeadline?.cancel()
        let request = handoff.requestID
        authorizationDeadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, self.handoff.requestID == request else { return }
            if self.deliverSelectionIfReady() { return }
            self.invalidate()
            self.onEvent?(.invalidated("No cuff was selected or fully authorized. You can connect a cuff already set up with iOS, or try setup again."))
        }
    }

    func showPicker(migrating cuff: SavedCuff?) {
        guard let session else {
            onEvent?(.failed("iPhone cuff setup is not active. Restart iPhone setup and try again."))
            return
        }
        let request = handoff.begin(migrating: cuff?.id, authorized: accessories)
        let activeGeneration = generation
        authorizationDeadline?.cancel()
        let descriptor = ASDiscoveryDescriptor()
        descriptor.supportedOptions = [.bluetoothPairingLE]
        descriptor.bluetoothServiceUUID = CBUUID(string: CuffSetupConfiguration.serviceUUID)
        descriptor.bluetoothNameSubstring = CuffSetupConfiguration.nameSubstring
        // Native vector symbol; no photos, network access or external assets needed.
        let image = UIImage(systemName: "heart.text.clipboard") ?? UIImage()
        let item: ASPickerDisplayItem
        if let cuff {
            let migration = ASMigrationDisplayItem(name: cuff.name, productImage: image, descriptor: descriptor)
            migration.peripheralIdentifier = cuff.id
            item = migration
        } else {
            item = ASPickerDisplayItem(name: "A&D UA-651BLE", productImage: image, descriptor: descriptor)
        }
        session.showPicker(for: [item]) { [weak self] error in
            guard let message = error?.localizedDescription else { return }
            // Only the session event handler has a guaranteed main queue. The
            // completion may arrive later or on another queue.
            Task { @MainActor [weak self] in
                guard let self, self.generation == activeGeneration,
                      self.handoff.acceptsCompletion(for: request) else { return }
                self.pickerFailed(message)
            }
        }
    }

    func remove(id: UUID) async throws {
        guard let session, let accessory = session.accessories.first(where: { $0.bluetoothIdentifier == id }) else {
            throw CuffSetupError.notManaged
        }
        // iOS owns the confirmation UI. A cancelled/failed operation is not a reset.
        try await session.removeAccessory(accessory)
    }
}

enum CuffSetupError: LocalizedError {
    case notManaged
    var errorDescription: String? { "This cuff isn't managed by guided setup. Remove its old pairing in iPhone Bluetooth Settings." }
}
