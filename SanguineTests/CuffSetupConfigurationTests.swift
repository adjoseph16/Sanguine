import XCTest
@testable import Sanguine

@MainActor
final class CuffSetupConfigurationTests: XCTestCase {
    private var valid: [String: Any] { [
        "NSAccessorySetupKitSupports": ["Bluetooth"],
        "NSAccessorySetupBluetoothServices": ["1810"],
        "NSAccessorySetupBluetoothNames": ["UA-651BLE"]
    ] }

    func testServiceAndNameDiscoveryDoesNotRequireACompanyFilter() {
        XCTAssertNil(CuffSetupConfiguration.validationError(in: valid))
    }

    func testEmptyCompanyArrayThatCausedDeviceCrashIsRejected() {
        var information = valid
        information["NSAccessorySetupBluetoothCompanyIdentifiers"] = [String]()
        XCTAssertTrue(CuffSetupConfiguration.validationError(in: information)?.contains("NSAccessorySetupBluetoothCompanyIdentifiers") == true)
    }

    func testEmptyAndMalformedDeclaredFiltersAreRejected() {
        for key in ["NSAccessorySetupBluetoothCompanyIdentifiers", "NSAccessorySetupBluetoothServices", "NSAccessorySetupBluetoothNames"] {
            let invalidValues: [Any] = [[String](), [""], ["  "], "1810", [1]]
            for value in invalidValues {
                var information = valid
                information[key] = value
                XCTAssertNotNil(CuffSetupConfiguration.validationError(in: information), "Accepted invalid \(key): \(value)")
            }
        }
    }

    func testMissingSupportOrPickerIdentifiersAreRejected() {
        for key in valid.keys {
            var information = valid
            information.removeValue(forKey: key)
            XCTAssertNotNil(CuffSetupConfiguration.validationError(in: information))
        }
        var information = valid
        information["NSAccessorySetupBluetoothServices"] = ["180F"]
        XCTAssertNotNil(CuffSetupConfiguration.validationError(in: information))
        information = valid
        information["NSAccessorySetupBluetoothNames"] = ["Another cuff"]
        XCTAssertNotNil(CuffSetupConfiguration.validationError(in: information))
    }

    func testInvalidConfigurationReportsFailureWithoutConstructingNativeSession() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("AccessorySetupKit requires iOS 18") }
        var information = valid
        information["NSAccessorySetupBluetoothCompanyIdentifiers"] = [String]()
        let setup = SystemCuffSetup(information: information)
        var failures: [String] = []
        setup.onEvent = { event in
            if case .invalidated(let message) = event { failures.append(message) }
        }
        setup.activate()
        setup.activate() // Retry also remains safe for a malformed build.
        XCTAssertEqual(failures.count, 2)
        XCTAssertTrue(failures.allSatisfy { $0.contains("NSAccessorySetupBluetoothCompanyIdentifiers") })
    }
}
