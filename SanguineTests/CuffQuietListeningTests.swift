import XCTest
import CoreBluetooth
@testable import Sanguine

@MainActor
final class CuffQuietListeningTests: XCTestCase {
    private func fixture() -> (SavedCuff, CuffConnection) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let saved = SavedCuff(id: UUID(), name: "A&D_UA-651BLE")
        defaults.set(saved.id.uuidString, forKey: "cuffID")
        defaults.set(saved.name, forKey: "cuffName")
        return (saved, CuffConnection(defaults: defaults, setup: nil))
    }
    private let packet = Data([0, 120, 0, 80, 0, 93, 0])

    func testSuccessfulConnectionThenDisconnectWaitsWithoutSpinnerOrRepair() {
        let (saved, cuff) = fixture()
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        cuff.waitAfterRemoteDisconnect()
        XCTAssertTrue(cuff.isWaitingForNextReading)
        XCTAssertTrue(cuff.isActive)
        XCTAssertFalse(cuff.isConnecting)
        XCTAssertFalse(cuff.isReady)
        XCTAssertEqual(cuff.status, "Waiting for next reading")
        XCTAssertNil(cuff.pairingIssue)
    }

    func testValidReadingThenDisconnectReportsReceiptNotAHealthSave() {
        let (saved, cuff) = fixture()
        var received = 0
        cuff.onMeasurement = { _, _, _ in received += 1 }
        cuff.receiveMeasurementPacket(packet, deviceID: saved.id, deviceName: saved.name)
        cuff.waitAfterRemoteDisconnect()
        XCTAssertTrue(cuff.isWaitingForNextReading)
        XCTAssertEqual(received, 1)
        XCTAssertTrue(cuff.detail.contains("A reading was received"))
        XCTAssertFalse(cuff.detail.contains("Saved to Apple Health"))
    }

    func testMalformedPacketDoesNotQualifyAsSuccessfulTransfer() {
        let (saved, cuff) = fixture()
        cuff.receiveMeasurementPacket(Data([0, 1]), deviceID: saved.id, deviceName: saved.name)
        cuff.waitAfterRemoteDisconnect()
        XCTAssertFalse(cuff.isWaitingForNextReading)
        XCTAssertTrue(cuff.isConnecting)
        XCTAssertEqual(cuff.status, "Waiting for cuff")
    }

    func testHomeRetryLoopDoesNotRestartAnExistingQuietWait() {
        let (saved, cuff) = fixture()
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        cuff.waitAfterRemoteDisconnect()
        var attempts = 0
        cuff.onWillConnect = { _ in attempts += 1; return false }
        cuff.beginHomeVisit()
        for _ in 0..<4 { cuff.reconnectIfIdle() }
        XCTAssertEqual(attempts, 0)
        XCTAssertTrue(cuff.isWaitingForNextReading)
        XCTAssertFalse(cuff.hasInitializedBluetooth)
    }

    func testStopListeningAndBackgroundingCancelTheWait() {
        let (saved, cuff) = fixture()
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        cuff.waitAfterRemoteDisconnect()
        cuff.disconnectForNow()
        XCTAssertFalse(cuff.isWaitingForNextReading)
        XCTAssertFalse(cuff.isActive)
        cuff.reconnectIfIdle()
        XCTAssertFalse(cuff.hasInitializedBluetooth)
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        cuff.waitAfterRemoteDisconnect()
        cuff.setForegroundActive(false)
        XCTAssertFalse(cuff.isWaitingForNextReading)
        XCTAssertFalse(cuff.isActive)
    }

    func testConfirmedPairingLossStillRequiresRepairAfterPriorSuccess() {
        let (saved, cuff) = fixture()
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        cuff.waitAfterRemoteDisconnect()
        XCTAssertTrue(cuff.handlePairingFailure(NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue)))
        XCTAssertFalse(cuff.isWaitingForNextReading)
        XCTAssertEqual(cuff.status, "Cuff pairing needs repair")
        XCTAssertNotNil(cuff.pairingIssue)
    }

    func testTheNextSuccessfulStreamLeavesQuietWaiting() {
        let (saved, cuff) = fixture()
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        cuff.waitAfterRemoteDisconnect()
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        XCTAssertTrue(cuff.isReady)
        XCTAssertFalse(cuff.isWaitingForNextReading)
        XCTAssertFalse(cuff.isConnecting)
    }

    func testStorageFailureDoesNotLeaveAQuietWaitRunning() {
        let (saved, cuff) = fixture()
        cuff.measurementStreamBecameReady(id: saved.id, name: saved.name)
        cuff.onMeasurement = { _, _, _ in cuff.stop() } // AppModel stops receipt on storage failure.
        cuff.receiveMeasurementPacket(packet, deviceID: saved.id, deviceName: saved.name)
        cuff.waitAfterRemoteDisconnect()
        XCTAssertFalse(cuff.isWaitingForNextReading)
    }
}
