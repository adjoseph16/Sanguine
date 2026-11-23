import XCTest
import CoreBluetooth
@testable import Sanguine

@MainActor
final class CuffSetupTests: XCTestCase {
    private var lostPairing: NSError { NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue) }
    private func fixture(saved: Bool = true) -> (UserDefaults, SavedCuff, TestCuffSetup, CuffConnection) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let savedCuff = SavedCuff(id: UUID(), name: "A&D_UA-651BLE_123", model: "UA-651BLE")
        if saved {
            defaults.set(savedCuff.id.uuidString, forKey: "cuffID")
            defaults.set(savedCuff.name, forKey: "cuffName")
        }
        let setup = TestCuffSetup()
        return (defaults, savedCuff, setup, CuffConnection(defaults: defaults, setup: setup))
    }

    func testActivationAndLegacyMigrationPrecedeAnyBluetoothInitialization() {
        let (_, saved, setup, cuff) = fixture()
        XCTAssertTrue(setup.activated)
        cuff.reconnect()
        cuff.scan()
        cuff.reconnectIfIdle()
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        XCTAssertTrue(setup.requests.isEmpty)
        setup.emit(.activated([]))
        XCTAssertTrue(cuff.needsSetupConfirmation)
        cuff.reconnectIfIdle()
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        cuff.reconnect()
        XCTAssertEqual(setup.requests, [saved.id])
        XCTAssertTrue(cuff.setupBusy)
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        setup.emit(.dismissed) // Person cancelled migration.
        XCTAssertFalse(cuff.setupBusy)
        XCTAssertTrue(cuff.needsSetupConfirmation)
        XCTAssertEqual(cuff.rememberedCuff?.id, saved.id)
        XCTAssertFalse(cuff.hasInitializedBluetooth)
    }

    func testFreshSetupUsesSystemPickerWithoutInventingSavedCuff() {
        let (_, _, setup, cuff) = fixture(saved: false)
        setup.emit(.activated([]))
        cuff.scan()
        XCTAssertEqual(setup.requests.count, 1)
        XCTAssertNil(setup.requests[0])
        XCTAssertNil(cuff.rememberedCuff)
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        setup.emit(.dismissed)
        XCTAssertNil(cuff.rememberedCuff)
    }

    func testMigratingBrokenBondDoesNotReconnectOrClearIssue() {
        let (_, saved, setup, cuff) = fixture()
        setup.emit(.activated([]))
        cuff.handlePairingFailure(lostPairing)
        cuff.reconnect()
        cuff.scan()
        XCTAssertTrue(setup.requests.isEmpty)
        cuff.confirmCuffSetup()
        setup.emit(.changed([saved]))
        setup.emit(.selected(saved))
        setup.emit(.dismissed)
        XCTAssertTrue(cuff.canRemovePairingInApp)
        XCTAssertEqual(cuff.pairingIssue?.canPairAgain, false)
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        XCTAssertFalse(cuff.isReady)
    }

    func testCancelledRemovalDoesNotAllowRePairingOrForgetSavedDevice() async {
        let (defaults, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(lostPairing)
        setup.removalError = CocoaError(.userCancelled)
        await cuff.removePairingForRecovery()
        XCTAssertEqual(setup.removals, [saved.id])
        XCTAssertEqual(cuff.pairingIssue?.canPairAgain, false)
        XCTAssertEqual(cuff.rememberedCuff?.id, saved.id)
        XCTAssertNotNil(cuff.setupError)
        XCTAssertFalse(cuff.setupBusy)
        cuff.scan()
        XCTAssertTrue(setup.requests.isEmpty)
        let restored = CuffConnection(defaults: defaults, setup: nil)
        XCTAssertEqual(restored.pairingIssue?.canPairAgain, false)
    }

    func testSuccessfulRemovalPersistsRepairStepAndFreshPickerDoesNotMigrateOldBond() async {
        let (defaults, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(lostPairing)
        await cuff.removePairingForRecovery()
        XCTAssertEqual(cuff.pairingIssue?.canPairAgain, true)
        XCTAssertNotNil(cuff.pairingIssue) // No success claim until measurement subscription works.
        XCTAssertFalse(cuff.isReady)
        XCTAssertEqual(CuffConnection(defaults: defaults, setup: nil).pairingIssue?.canPairAgain, true)
        cuff.scan()
        XCTAssertEqual(setup.requests.count, 1)
        XCTAssertNil(setup.requests[0])
        XCTAssertFalse(cuff.hasInitializedBluetooth)
    }

    func testManualSettingsRemovalRetainsConfirmedIssueAndReviewProtectionWhenPreferenceForgotten() {
        let (defaults, _, _, _) = fixture()
        let cuff = CuffConnection(defaults: defaults, setup: nil)
        cuff.handlePairingFailure(lostPairing)
        XCTAssertFalse(cuff.usesSystemSetup)
        cuff.forget()
        XCTAssertNil(cuff.rememberedCuff)
        XCTAssertNotNil(cuff.pairingIssue)
        cuff.confirmManualPairingRemoval()
        XCTAssertEqual(cuff.pairingIssue?.canPairAgain, true)
        XCTAssertNotNil(CuffConnection(defaults: defaults, setup: nil).pairingIssue)
    }

    func testRepeatedConfirmedLossRequiresRemovingPairingAgain() async {
        let (_, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(lostPairing)
        await cuff.removePairingForRecovery()
        XCTAssertEqual(cuff.pairingIssue?.canPairAgain, true)
        cuff.handlePairingFailure(lostPairing)
        XCTAssertEqual(cuff.pairingIssue?.canPairAgain, false)
    }

    func testExternalAuthorizationRemovalClearsAppPreferenceWithoutCreatingSharingWarning() {
        let (_, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        setup.emit(.changed([]))
        XCTAssertNotNil(cuff.rememberedCuff)
        setup.emit(.removed(saved.id))
        XCTAssertNil(cuff.rememberedCuff)
        XCTAssertNil(cuff.pairingIssue)
    }

    func testSystemSetupFailureKeepsSavedDeviceAndAllowsRestart() {
        let (_, saved, setup, cuff) = fixture()
        setup.emit(.activated([]))
        cuff.confirmCuffSetup()
        setup.emit(.failed("Setup unavailable"))
        XCTAssertFalse(cuff.setupBusy)
        XCTAssertEqual(cuff.setupError, "Setup unavailable")
        XCTAssertEqual(cuff.rememberedCuff?.id, saved.id)
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        cuff.restartSetup()
        XCTAssertFalse(cuff.setupActivated)
        XCTAssertTrue(cuff.usesSystemSetup)
        XCTAssertNil(cuff.setupError)
        setup.emit(.activated([]))
        XCTAssertTrue(cuff.needsSetupConfirmation)
        XCTAssertFalse(cuff.hasInitializedBluetooth)
    }

    func testInvalidatedSystemSessionNeverFallsBackToAnUnauthorizedScan() {
        let (_, _, setup, cuff) = fixture()
        setup.emit(.activated([]))
        setup.emit(.invalidated("Session failed"))
        cuff.scan()
        cuff.reconnect()
        cuff.reconnectIfIdle()
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        XCTAssertTrue(cuff.usesSystemSetup)
        XCTAssertFalse(cuff.setupActivated)
        cuff.restartSetup()
        setup.emit(.activated([]))
        XCTAssertTrue(cuff.canMigrateSavedCuff)
    }

    func testBuiltAppDeclaresAllDiscoveryIdentifiers() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSAccessorySetupKitSupports") as? [String], ["Bluetooth"])
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSAccessorySetupBluetoothNames") as? [String], ["UA-651BLE"])
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSAccessorySetupBluetoothServices") as? [String], ["1810"])
        // No company filter is used. Declaring it as [] crashes native activation.
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "NSAccessorySetupBluetoothCompanyIdentifiers"))
        XCTAssertNil(CuffSetupConfiguration.validationError(in: Bundle.main.infoDictionary ?? [:]))
    }
}

@MainActor
private final class TestCuffSetup: CuffSetupManaging {
    var onEvent: ((CuffSetupEvent) -> Void)?
    var activated = false
    var requests: [UUID?] = []
    var removals: [UUID] = []
    var removalError: Error?
    func activate() { activated = true }
    func invalidate() { }
    func emit(_ event: CuffSetupEvent) { onEvent?(event) }
    func showPicker(migrating cuff: SavedCuff?) { requests.append(cuff?.id) }
    func remove(id: UUID) async throws {
        removals.append(id)
        if let removalError { throw removalError }
        emit(.changed([]))
    }
}
