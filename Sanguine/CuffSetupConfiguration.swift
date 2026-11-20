import Foundation

/// Info.plist checks must run before constructing ASAccessorySession: the system
/// can terminate the process for malformed declarations instead of sending an error.
enum CuffSetupConfiguration {
    static let serviceUUID = "1810"
    static let nameSubstring = "UA-651BLE"

    static func validationError(in information: [String: Any]) -> String? {
        let prefix = "iPhone cuff setup is incorrectly configured in this build. "
        guard let supports = information["NSAccessorySetupKitSupports"] as? [String],
              supports.contains("Bluetooth") else {
            return prefix + "NSAccessorySetupKitSupports must include Bluetooth. Install an updated build of Sanguine."
        }
        // Unused filters must be omitted, not declared with an empty array.
        for key in ["NSAccessorySetupBluetoothCompanyIdentifiers", "NSAccessorySetupBluetoothServices", "NSAccessorySetupBluetoothNames"] {
            if let value = information[key] {
                guard let values = value as? [String], !values.isEmpty,
                      values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                    return prefix + "\(key) must contain values or be omitted when unused. Install an updated build of Sanguine."
                }
            }
        }
        guard let services = information["NSAccessorySetupBluetoothServices"] as? [String],
              services.contains(serviceUUID),
              let names = information["NSAccessorySetupBluetoothNames"] as? [String],
              names.contains(nameSubstring) else {
            return prefix + "The cuff's service and name must be declared. Install an updated build of Sanguine."
        }
        return nil
    }
}
