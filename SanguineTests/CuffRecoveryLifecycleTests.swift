import XCTest
import Combine
import CoreBluetooth
@testable import Sanguine

@MainActor
final class CuffRecoveryLifecycleTests: XCTestCase {
    private var removedPairing: NSError { NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue) }
    private func fixture(timeout: Duration = .seconds(15)) -> (UserDefaults, SavedCuff, LifecycleSetup, CuffConnection) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let saved = SavedCuff(id: UUID(), name: "A&D_UA-651BLE_123", model: "UA-651BLE")
        defaults.set(saved.id.uuidString, forKey: "cuffID")
        defaults.set(saved.name, forKey: "cuffName")
        let setup = LifecycleSetup()
        let cuff = CuffConnection(defaults: defaults, setup: setup, setupTimeout: timeout)
        return (defaults, saved, setup, cuff)
    }

    func testEarlyReconnectContinuesAfterSessionActivation() {
        let (_, saved, setup, cuff) = fixture()
        var requests: [UUID] = []
        cuff.onWillConnect = { requests.append($0); return false } // Stop before native Bluetooth.
        cuff.reconnect()
        XCTAssertEqual(cuff.status, "Starting iPhone cuff setup")
        XCTAssertTrue(requests.isEmpty)
        setup.emit(.activated([saved]))
        XCTAssertEqual(requests, [saved.id])
        XCTAssertTrue(setup.pickers.isEmpty) // An approved cuff needs no new setup prompt.
    }

    func testEarlyScanContinuesAfterSessionActivation() {
        let (_, saved, setup, cuff) = fixture()
        cuff.scan()
        XCTAssertTrue(setup.pickers.isEmpty)
        setup.emit(.activated([]))
        XCTAssertEqual(setup.pickers.count, 1)
        XCTAssertEqual(setup.pickers[0], saved.id) // Legacy cuff still migrates first.
        XCTAssertFalse(cuff.hasInitializedBluetooth)
    }

    func testAuthorizedRecoveryResumesAfterRelaunchWithoutRepeatingPicker() {
        let (defaults, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(removedPairing)
        cuff.confirmManualPairingRemoval()
        let restartedSetup = LifecycleSetup()
        let restarted = CuffConnection(defaults: defaults, setup: restartedSetup)
        var requests: [UUID] = []
        restarted.onWillConnect = { requests.append($0); return false }
        restartedSetup.emit(.activated([saved]))
        XCTAssertTrue(restarted.canReconnectAfterRepair)
        restarted.beginHomeVisit()
        restarted.reconnectIfIdle()
        restarted.reconnect()
        XCTAssertEqual(requests, [saved.id, saved.id])
        XCTAssertTrue(restartedSetup.pickers.isEmpty)
        XCTAssertNotNil(restarted.pairingIssue) // OS approval isn't a working measurement link.
        XCTAssertFalse(restarted.isReady)
    }

    func testStaleBondStillCannotReconnectBeforeRemoval() {
        let (_, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(removedPairing)
        var requests: [UUID] = []
        cuff.onWillConnect = { requests.append($0); return false }
        cuff.beginHomeVisit()
        cuff.reconnect()
        cuff.reconnectIfIdle()
        cuff.connectAuthorizedCuff(id: saved.id)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertFalse(cuff.canReconnectAfterRepair)
    }

    func testChangedUUIDIsChosenExplicitlyAndRevalidatedAfterCancel() {
        let (_, saved, setup, cuff) = fixture()
        let replacement = SavedCuff(id: UUID(), name: saved.name, model: saved.model)
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(removedPairing)
        cuff.confirmManualPairingRemoval()
        setup.emit(.changed([replacement]))
        cuff.cancelSetup()
        var requests: [UUID] = []
        cuff.onWillConnect = { requests.append($0); return false }
        cuff.connectAuthorizedCuff(id: replacement.id)
        XCTAssertTrue(requests.isEmpty)
        setup.emit(.activated([replacement]))
        XCTAssertEqual(requests, [replacement.id])
        XCTAssertEqual(cuff.rememberedCuff?.id, replacement.id)
        XCTAssertTrue(setup.pickers.isEmpty)
    }

    func testAnExactQueuedChoiceDoesNotFallBackToAnotherCuff() {
        let (_, _, setup, cuff) = fixture()
        let chosenID = UUID()
        var requests: [UUID] = []
        cuff.onWillConnect = { requests.append($0); return false }
        cuff.connectAuthorizedCuff(id: chosenID)
        setup.emit(.activated([SavedCuff(id: UUID(), name: "Another UA-651BLE")]))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertNotNil(cuff.setupError)
    }

    func testMissingPresentationHasBoundedErrorAndCanRetryWithoutForceQuit() async {
        let (_, _, setup, cuff) = fixture(timeout: .milliseconds(20))
        setup.emit(.activated([]))
        let timedOut = expectation(description: "Presentation timeout")
        let observation = cuff.$setupError.compactMap { $0 }.sink { _ in timedOut.fulfill() }
        cuff.scan()
        XCTAssertTrue(cuff.setupBusy)
        await fulfillment(of: [timedOut], timeout: 2)
        withExtendedLifetime(observation) { }
        XCTAssertFalse(cuff.setupBusy)
        XCTAssertFalse(cuff.setupActivated)
        XCTAssertEqual(setup.invalidations, 1)
        cuff.scan()
        setup.emit(.activated([]))
        XCTAssertEqual(setup.pickers.count, 2)
        cuff.cancelSetup()
    }

    func testPresentedPickerIsNotExpiredByPresentationDeadlineAndCancelAlwaysWorks() async throws {
        let (_, _, setup, cuff) = fixture(timeout: .milliseconds(20))
        setup.emit(.activated([]))
        cuff.scan()
        setup.emit(.pickerPresented)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(cuff.setupBusy)
        XCTAssertTrue(cuff.setupPickerVisible)
        XCTAssertNil(cuff.setupError)
        cuff.cancelSetup()
        XCTAssertFalse(cuff.setupBusy)
        XCTAssertFalse(cuff.setupPickerVisible)
        XCTAssertEqual(setup.invalidations, 1)
    }

    func testMissingSessionActivationAlsoReportsABoundedError() async {
        let (_, _, setup, cuff) = fixture(timeout: .milliseconds(20))
        let timedOut = expectation(description: "Session activation timeout")
        let observation = cuff.$setupError.compactMap { $0 }.sink { _ in timedOut.fulfill() }
        cuff.reconnect()
        await fulfillment(of: [timedOut], timeout: 2)
        withExtendedLifetime(observation) { }
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        XCTAssertFalse(cuff.setupBusy)
        XCTAssertEqual(setup.invalidations, 1)
    }

    func testLateRemovalCompletionAfterCancelDoesNotAdvanceRepair() async {
        let (_, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(removedPairing)
        setup.delayRemoval = true
        let task = Task { await cuff.removePairingForRecovery() }
        while setup.removal == nil { await Task.yield() }
        XCTAssertTrue(cuff.setupBusy)
        cuff.cancelSetup()
        setup.removal?.resume()
        setup.removal = nil
        await task.value
        XCTAssertEqual(cuff.pairingIssue?.canPairAgain, false)
        XCTAssertFalse(cuff.setupBusy)
    }

    func testLateAuthorizationWhileBackgroundedDoesNotStartBluetooth() {
        let (_, saved, setup, cuff) = fixture()
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(removedPairing)
        cuff.confirmManualPairingRemoval()
        cuff.setForegroundActive(false)
        var requests: [UUID] = []
        cuff.onWillConnect = { requests.append($0); return false }
        setup.emit(.selected(saved))
        XCTAssertTrue(requests.isEmpty)
        cuff.setForegroundActive(true)
        // Explicit handoff resumes even when a recovery sheet suppresses the home loop.
        XCTAssertEqual(requests, [saved.id])
    }

    func testRecoveredUUIDIsJournaledBeforeConnectingAndReadingsStillRequireReview() async throws {
        let (defaults, saved, setup, cuff) = fixture()
        let journal = try ImportJournal(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let health = LifecycleHealth()
        let model = AppModel(health: health, journal: journal, defaults: defaults, connection: cuff)
        setup.emit(.activated([saved]))
        cuff.handlePairingFailure(removedPairing)
        cuff.confirmManualPairingRemoval()
        let approve = cuff.onWillConnect
        cuff.onWillConnect = { id in
            XCTAssertEqual(approve?(id), true)
            return false // Verify the gate without starting real Bluetooth in a simulator.
        }
        let replacement = SavedCuff(id: UUID(), name: saved.name, model: saved.model)
        setup.emit(.selected(replacement))
        XCTAssertEqual(journal.state.pairingReview?.deviceIDs.contains(replacement.id.uuidString), true)
        let packet = Data([6, 120, 0, 80, 0, 93, 0, 0xE7, 7, 11, 20, 10, 30, 0, 65, 0])
        model.receive(packet, deviceID: replacement.id.uuidString, deviceName: replacement.name)
        await model.requestHealthAccess()
        await model.retryLatestSave()
        await model.finishRecoveryReview()
        XCTAssertEqual(health.saves, 0)
        XCTAssertTrue(model.recoveryReviewActive)
        XCTAssertEqual(model.ownershipReviewCount, 1)
        XCTAssertNotNil(cuff.pairingIssue)
    }
}

@MainActor
private final class LifecycleSetup: CuffSetupManaging {
    var onEvent: ((CuffSetupEvent) -> Void)?
    var pickers: [UUID?] = []
    var invalidations = 0
    var delayRemoval = false
    var removal: CheckedContinuation<Void, Never>?
    func activate() { }
    func invalidate() { invalidations += 1 }
    func emit(_ event: CuffSetupEvent) { onEvent?(event) }
    func showPicker(migrating cuff: SavedCuff?) { pickers.append(cuff?.id) }
    func remove(id: UUID) async throws {
        if delayRemoval { await withCheckedContinuation { removal = $0 } }
    }
}

@MainActor
private final class LifecycleHealth: HealthWriting {
    var available = true
    var canSavePressure = true
    var canSavePulse = true
    var saves = 0
    func requestAccess(includePulse: Bool) async throws { }
    func savePressure(_ reading: PendingReading) async throws { saves += 1 }
    func savePulse(_ reading: PendingReading) async throws { saves += 1 }
}
