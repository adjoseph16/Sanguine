import XCTest
import CoreBluetooth
@testable import Sanguine

@MainActor
final class PairingRecoveryTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(UUID().uuidString, forKey: "cuffID")
        defaults.set("A&D_UA-651BLE_123", forKey: "cuffName")
        return defaults
    }
    private func journal() throws -> ImportJournal {
        try ImportJournal(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }
    private var lostPairing: NSError { NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue) }
    private func packet(second: UInt8 = 0) -> Data {
        Data([6, 120, 0, 80, 0, 93, 0, 0xE7, 7, 11, 20, 10, 30, second, 65, 0])
    }

    func testOnlyConfirmedPairingLossOnKnownSingleReceiverCuffStartsRecovery() {
        let cuff = CuffConnection(defaults: defaults())
        XCTAssertFalse(cuff.handlePairingFailure(NSError(domain: CBErrorDomain, code: CBError.Code.connectionTimeout.rawValue)))
        XCTAssertNil(cuff.pairingIssue)
        XCTAssertTrue(cuff.handlePairingFailure(lostPairing))
        XCTAssertNotNil(cuff.pairingIssue)
        cuff.beginHomeVisit()
        cuff.reconnectIfIdle()
        XCTAssertFalse(cuff.isActive)
        let other = defaults()
        other.set("Unknown cuff", forKey: "cuffName")
        XCTAssertFalse(CuffConnection(defaults: other).handlePairingFailure(lostPairing))
    }

    func testUserConfirmedRepairAlsoHoldsUnseenReadings() async throws {
        let journal = try journal()
        let health = RecoveryHealthWriter()
        let model = AppModel(health: health, journal: journal, defaults: defaults())
        model.cuff.startGuidedPairingRepair()
        XCTAssertEqual(model.cuff.pairingIssue?.reportedByCuff, false)
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertTrue(health.saved.isEmpty)
        XCTAssertTrue(model.pending[0].needsOwnershipReview)
    }

    func testAfterFinishingReviewOnlyFreshDatedReadingsAutomaticallySave() async throws {
        let journal = try journal()
        let now = Date()
        try journal.beginPairingReview(deviceID: "cuff", at: now.addingTimeInterval(-3600))
        try journal.finishPairingReview(at: now.addingTimeInterval(-60))
        let health = RecoveryHealthWriter()
        let model = AppModel(health: health, journal: journal, defaults: defaults())
        let freshPacket = Data([6, 121, 0, 81, 0, 94, 0]) + BloodPressureDecoder.clockValue(at: now) + Data([66, 0])
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        model.receive(Data([0, 122, 0, 82, 0, 94, 0]), deviceID: "cuff", deviceName: "UA-651BLE")
        model.receive(freshPacket, deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(health.saved.count, 1)
        XCTAssertEqual(model.pending.count, 2)
        XCTAssertTrue(model.pending.allSatisfy(\.needsOwnershipReview))
        XCTAssertFalse(model.recoveryReviewActive)
    }

    func testWrappedPairingErrorIsRecognizedButUnrelatedCodesAreNot() {
        XCTAssertTrue(CuffCapabilities.isRemovedPairingError(NSError(domain: "wrapper", code: 0, userInfo: [NSUnderlyingErrorKey: lostPairing])))
        XCTAssertFalse(CuffCapabilities.isRemovedPairingError(NSError(domain: "unrelated", code: lostPairing.code)))
        XCTAssertFalse(CuffCapabilities.isRemovedPairingError(nil))
    }

    func testRecoveryHoldsUnseenReadingsAcrossRetriesAndRelaunch() async throws {
        let journal = try journal()
        let defaults = defaults()
        let health = RecoveryHealthWriter()
        let model = AppModel(health: health, journal: journal, defaults: defaults)
        XCTAssertTrue(model.cuff.handlePairingFailure(lostPairing))
        model.receive(packet(), deviceID: defaults.string(forKey: "cuffID")!, deviceName: "UA-651BLE")
        await model.saveWaiting()
        await model.requestHealthAccess()
        await model.retryLatestSave()
        XCTAssertTrue(health.saved.isEmpty)
        XCTAssertEqual(model.ownershipReviewCount, 1)
        let restored = try JSONDecoder().decode(ImportState.self, from: JSONEncoder().encode(journal.state))
        XCTAssertTrue(restored.pending[0].needsOwnershipReview)
        XCTAssertEqual(restored.pairingReview?.active, true)
        let relaunched = AppModel(health: health, journal: journal, defaults: defaults)
        await relaunched.saveWaiting()
        XCTAssertTrue(health.saved.isEmpty)
        XCTAssertTrue(relaunched.recoveryReviewActive)
    }

    func testOwnershipConfirmationSavesOnlyTheChosenReading() async throws {
        let journal = try journal()
        let health = RecoveryHealthWriter()
        let model = AppModel(health: health, journal: journal, defaults: defaults())
        model.cuff.handlePairingFailure(lostPairing)
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        model.receive(packet(second: 1), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        let chosen = try XCTUnwrap(model.pending.first)
        await model.confirmDate(id: chosen.id, date: chosen.date!)
        XCTAssertEqual(health.saved, [chosen.id])
        XCTAssertEqual(model.pending.count, 1)
        XCTAssertTrue(model.pending[0].needsOwnershipReview)
        XCTAssertThrowsError(try journal.finishPairingReview())
    }

    func testPreviouslySeenReadingsStillDeduplicateDuringRecovery() async throws {
        let journal = try journal()
        let health = RecoveryHealthWriter()
        let model = AppModel(health: health, journal: journal, defaults: defaults())
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        model.cuff.handlePairingFailure(lostPairing)
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(health.saved.count, 1)
        XCTAssertTrue(model.pending.isEmpty)
    }

    func testFinishingReviewProtectsLateHistoryAndNewPeripheralIDs() throws {
        let journal = try journal()
        let now = Date()
        try journal.beginPairingReview(deviceID: "old-id", at: now)
        try journal.registerRecoveryDevice("new-id")
        try journal.finishPairingReview(at: now)
        func item(_ date: Date?) -> PendingReading {
            PendingReading(measurement: BloodPressureMeasurement(systolic: 120, diastolic: 80,
                meanArterialPressure: nil, pulse: nil, deviceDate: date, userID: nil, status: nil),
                payload: Data(), deviceID: "new-id", deviceName: "Cuff", includePulse: false, receivedAt: now.addingTimeInterval(60))
        }
        let review = try XCTUnwrap(journal.state.pairingReview)
        XCTAssertTrue(review.requiresReview(item(now.addingTimeInterval(-60))))
        XCTAssertTrue(review.requiresReview(item(nil)))
        XCTAssertFalse(review.requiresReview(item(now.addingTimeInterval(30))))
        XCTAssertTrue(review.requiresReview(item(now.addingTimeInterval(120))))
    }

    func testOldJournalWithoutReviewFieldsRemainsReadable() throws {
        let data = Data("{\"version\":1,\"pending\":[],\"completed\":[]}".utf8)
        XCTAssertNil(try JSONDecoder().decode(ImportState.self, from: data).pairingReview)
    }

    func testFailedReviewPersistenceBlocksConnectionUntilRetrySucceeds() async throws {
        var fail = true
        let journal = try ImportJournal(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) { data, url in
            if fail { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: .atomic)
        }
        let model = AppModel(health: RecoveryHealthWriter(), journal: journal, defaults: defaults())
        model.cuff.handlePairingFailure(lostPairing)
        XCTAssertFalse(model.canReceive)
        XCTAssertNotNil(model.storageError)
        fail = false
        await model.retryStorage()
        XCTAssertTrue(model.canReceive)
        XCTAssertTrue(model.recoveryReviewActive)
    }
}

@MainActor
private final class RecoveryHealthWriter: HealthWriting {
    var available = true
    var canSavePressure = true
    var canSavePulse = true
    var saved: [String] = []
    func requestAccess(includePulse: Bool) async throws { }
    func savePressure(_ reading: PendingReading) async throws { saved.append(reading.id) }
    func savePulse(_ reading: PendingReading) async throws { }
}
