import XCTest
import CoreBluetooth
@testable import Sanguine

@MainActor
final class BluetoothAvailabilityTests: XCTestCase {
    private func fixture(systemSetup: Bool) -> (UserDefaults, AvailabilitySetup?, CuffConnection) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(UUID().uuidString, forKey: "cuffID")
        defaults.set("A&D_UA-651BLE", forKey: "cuffName")
        let setup = systemSetup ? AvailabilitySetup() : nil
        return (defaults, setup, CuffConnection(defaults: defaults, setup: setup))
    }

    func testSystemPowerOffDoesNotClaimPhoneRadioIsOffOrForgetTheCuff() {
        let (defaults, setup, cuff) = fixture(systemSetup: true)
        let saved = cuff.rememberedCuff!
        setup?.emit(.activated([saved]))
        cuff.updateBluetoothState(.poweredOff)
        XCTAssertEqual(cuff.status, "Cuff connection unavailable")
        XCTAssertEqual(defaults.string(forKey: "cuffID"), saved.id.uuidString)
        XCTAssertNil(cuff.pairingIssue)
    }

    func testNoApprovedAccessoryRequestsSetupInsteadOfClaimingRadioOff() {
        let (_, setup, cuff) = fixture(systemSetup: true)
        setup?.emit(.activated([]))
        cuff.updateBluetoothState(.poweredOff)
        XCTAssertEqual(cuff.status, "Finish iPhone cuff setup")
        XCTAssertNil(cuff.pairingIssue)
    }

    func testLegacyPowerOffMessageAndPowerOnRecovery() {
        let (_, _, cuff) = fixture(systemSetup: false)
        cuff.updateBluetoothState(.poweredOff)
        XCTAssertEqual(cuff.status, "Bluetooth is off")
        cuff.updateBluetoothState(.poweredOn)
        XCTAssertEqual(cuff.status, "Ready to reconnect")
        XCTAssertFalse(cuff.hasInitializedBluetooth)
    }

    func testSystemAvailabilityRecoveryClearsAStaleError() {
        let (_, setup, cuff) = fixture(systemSetup: true)
        setup?.emit(.activated([cuff.rememberedCuff!]))
        cuff.updateBluetoothState(.poweredOff)
        cuff.updateBluetoothState(.poweredOn)
        XCTAssertEqual(cuff.status, "Ready to reconnect")
        cuff.updateBluetoothState(.unauthorized)
        XCTAssertEqual(cuff.status, "Cuff access needed")
        cuff.updateBluetoothState(.poweredOn)
        XCTAssertEqual(cuff.status, "Ready to reconnect")
    }

    func testApprovedRecoveryTargetRemainsReadyToReconnectAfterAvailabilityReturns() {
        let (_, setup, cuff) = fixture(systemSetup: true)
        setup?.emit(.activated([cuff.rememberedCuff!]))
        cuff.handlePairingFailure(NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue))
        cuff.confirmManualPairingRemoval()
        cuff.updateBluetoothState(.poweredOff)
        cuff.updateBluetoothState(.poweredOn)
        XCTAssertTrue(cuff.canReconnectAfterRepair)
        XCTAssertEqual(cuff.status, "Cuff is set up with iOS")
        XCTAssertNotNil(cuff.pairingIssue)
    }

    func testAvailabilityChangesNeverClearAConfirmedPairingIssue() {
        let (_, setup, cuff) = fixture(systemSetup: true)
        setup?.emit(.activated([cuff.rememberedCuff!]))
        cuff.handlePairingFailure(NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue))
        let issue = cuff.pairingIssue
        cuff.updateBluetoothState(.poweredOff)
        cuff.updateBluetoothState(.poweredOn)
        XCTAssertEqual(cuff.pairingIssue, issue)
        XCTAssertEqual(cuff.status, "Cuff pairing needs repair")
    }
}

@MainActor
private final class AvailabilitySetup: CuffSetupManaging {
    var onEvent: ((CuffSetupEvent) -> Void)?
    func activate() { }
    func invalidate() { }
    func showPicker(migrating cuff: SavedCuff?) { }
    func remove(id: UUID) async throws { }
    func emit(_ event: CuffSetupEvent) { onEvent?(event) }
}
