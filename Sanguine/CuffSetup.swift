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
    case failed(String)
    case invalidated(String)
}

@MainActor
protocol CuffSetupManaging: AnyObject {
    var onEvent: ((CuffSetupEvent) -> Void)? { get set }
    func activate()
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
    private var selected: SavedCuff?
    private var migrationID: UUID?
    private var pickerFailed = false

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
        let previous = session
        let activeSession = ASAccessorySession()
        session = activeSession
        previous?.invalidate()
        activeSession.activate(on: .main) { [weak self, weak activeSession] event in
            // The session is explicitly bound to the main queue. Ignore callbacks
            // from a replaced session, including its invalidation event.
            MainActor.assumeIsolated {
                guard let self, let activeSession, self.session === activeSession else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: ASAccessoryEvent) {
        switch event.eventType {
        case .activated: onEvent?(.activated(accessories))
        case .accessoryAdded:
            if let accessory = event.accessory, accessory.state == .authorized, let id = accessory.bluetoothIdentifier {
                selected = SavedCuff(id: id, name: accessory.displayName, model: "UA-651BLE")
            }
            onEvent?(.changed(accessories))
        case .accessoryChanged, .accessoryRemoved, .migrationComplete:
            onEvent?(.changed(accessories))
        case .pickerSetupFailed:
            pickerFailed = true
            selected = nil
            onEvent?(.failed(event.error?.localizedDescription ?? "The cuff could not be set up. Enter Pr mode again and retry."))
        case .pickerDidDismiss:
            // Migration may generate migrationComplete rather than accessoryAdded.
            let choice = selected ?? accessories.first(where: { $0.id == migrationID })
            selected = nil
            migrationID = nil
            if !pickerFailed, let choice { onEvent?(.selected(choice)) }
            onEvent?(.dismissed)
        case .invalidated:
            onEvent?(.invalidated(event.error?.localizedDescription ?? "iPhone cuff setup is unavailable. Retry setup or close and reopen Sanguine."))
        default: break
        }
    }

    func showPicker(migrating cuff: SavedCuff?) {
        selected = nil
        migrationID = cuff?.id
        pickerFailed = false
        guard let session else {
            onEvent?(.failed("iPhone cuff setup is not active. Restart iPhone setup and try again."))
            return
        }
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
            guard let error else { return }
            MainActor.assumeIsolated {
                self?.pickerFailed = true
                self?.selected = nil
                self?.onEvent?(.failed(error.localizedDescription))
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
