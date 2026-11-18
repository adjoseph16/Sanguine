import XCTest
@testable import Sanguine

@MainActor
final class AppModelTests: XCTestCase {
    private func setup(pulse: Bool = false) throws -> (AppModel, MockHealthWriter, ImportJournal) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(pulse, forKey: "includePulse")
        let journal = try ImportJournal(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let writer = MockHealthWriter()
        return (AppModel(health: writer, journal: journal, defaults: defaults), writer, journal)
    }

    func packet(second: UInt8 = 0) -> Data {
        Data([6, 120, 0, 80, 0, 93, 0, 0xE7, 7, 11, 14, 10, 30, second, 65, 0])
    }

    func testBloodPressureCanSaveWithoutPulsePermission() async throws {
        let (model, health, journal) = try setup(pulse: true)
        health.canSavePulse = false
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(health.pressureIDs.count, 1)
        XCTAssertEqual(journal.state.pending.count, 1)
        XCTAssertTrue(journal.state.pending[0].bloodPressureSaved)
        XCTAssertEqual(model.latestStatus, "Blood pressure saved; pulse waiting")
        health.canSavePulse = true
        await model.saveWaiting()
        XCTAssertEqual(health.pressureIDs.count, 1)
        XCTAssertEqual(health.pulseIDs.count, 1)
        XCTAssertTrue(journal.state.pending.isEmpty)
        XCTAssertEqual(model.latestStatus, "Saved to Apple Health")
    }

    func testDeniedPressureStaysPendingThenRetries() async throws {
        let (model, health, journal) = try setup()
        health.canSavePressure = false
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(journal.state.pending.count, 1)
        XCTAssertTrue(health.pressureIDs.isEmpty)
        health.canSavePressure = true
        await model.saveWaiting()
        XCTAssertTrue(journal.state.pending.isEmpty)
        XCTAssertEqual(health.pressureIDs.count, 1)
        XCTAssertTrue(health.pulseIDs.isEmpty)
    }

    func testReplayDoesNotWriteToHealthAgain() async throws {
        let (model, health, _) = try setup()
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(health.pressureIDs.count, 1)
        XCTAssertEqual(model.latestStatus, "Already handled by Sanguine")
    }

    func testMissingTimeNeverAutoSavesAndCanBeConfirmed() async throws {
        let (model, health, journal) = try setup()
        model.receive(Data([0, 120, 0, 80, 0, 93, 0]), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertTrue(health.pressureIDs.isEmpty)
        let item = try XCTUnwrap(journal.state.pending.first)
        await model.confirmDate(id: item.id, date: Date(timeIntervalSince1970: 1700000000))
        XCTAssertEqual(health.pressureIDs.count, 1)
        XCTAssertTrue(journal.state.pending.isEmpty)
    }

    func testInvalidPacketNeverEntersQueue() async throws {
        let (model, health, journal) = try setup()
        model.receive(Data([0, 0xFF, 7, 80, 0, 93, 0]), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertTrue(journal.state.pending.isEmpty)
        XCTAssertTrue(health.pressureIDs.isEmpty)
        XCTAssertNotNil(model.message)
    }

    func testReadingArrivingDuringSaveIsAlsoProcessed() async throws {
        let (model, health, journal) = try setup()
        health.onFirstPressure = { model.receive(self.packet(second: 1), deviceID: "cuff", deviceName: "UA-651BLE") }
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(health.pressureIDs.count, 2)
        XCTAssertTrue(journal.state.pending.isEmpty)
    }

    func testDiskFailureKeepsReadingInMemoryAndBlocksNewConnections() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let journal = try ImportJournal(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) { _, _ in
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let health = MockHealthWriter()
        let model = AppModel(health: health, journal: journal, defaults: defaults)
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(model.memoryOnly.count, 1)
        XCTAssertFalse(model.canReceive)
        XCTAssertNotNil(model.storageError)
        XCTAssertTrue(health.pressureIDs.isEmpty)
    }

    func testAuthorizationRequestsPulseOnlyWhenOptedIn() async throws {
        let (model, health, _) = try setup()
        await model.requestHealthAccess()
        XCTAssertEqual(health.requestedPulse, [false])
        model.includePulse = true
        await model.requestHealthAccess()
        XCTAssertEqual(health.requestedPulse, [false, true])
    }

    func testBulkRemovalDoesNotWriteOrDeletePreviouslySavedHealthData() async throws {
        let (model, health, journal) = try setup(pulse: true)
        health.canSavePulse = false
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        model.receive(packet(second: 1), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        let ids = Set(model.pending.map(\.id))
        XCTAssertEqual(health.pressureIDs.count, 2)
        XCTAssertEqual(ids.count, 2)
        model.discard(ids: ids)
        XCTAssertTrue(model.pending.isEmpty)
        XCTAssertTrue(model.importErrors.isEmpty)
        XCTAssertEqual(journal.state.completed, ids)
        XCTAssertEqual(health.pressureIDs.count, 2)
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertTrue(model.pending.isEmpty)
        XCTAssertEqual(health.pressureIDs.count, 2)
    }

    func testBulkRemovalUsesOnlyCapturedSelection() async throws {
        let (model, health, _) = try setup()
        health.canSavePressure = false
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        let captured = Set(model.pending.map(\.id))
        model.receive(packet(second: 1), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        model.discard(ids: captured)
        XCTAssertEqual(model.pending.count, 1)
        XCTAssertTrue(captured.isDisjoint(with: model.pending.map(\.id)))
    }

    func testUnverifiedHealthSaveKeepsReadingAndNeverClaimsSuccess() async throws {
        let (model, health, journal) = try setup()
        health.pressureError = HealthSaveError.pressureNotVerified
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertEqual(journal.state.pending.count, 1)
        XCTAssertFalse(journal.state.pending[0].bloodPressureSaved)
        XCTAssertTrue(journal.state.completed.isEmpty)
        XCTAssertNotEqual(model.latestStatus, "Saved to Apple Health")
        XCTAssertNotNil(model.importErrors[journal.state.pending[0].id])
        health.pressureError = nil
        await model.saveWaiting()
        XCTAssertTrue(journal.state.pending.isEmpty)
        XCTAssertEqual(model.latestStatus, "Saved to Apple Health")
    }

    func testLatestReadingCanBeRetriedAfterItsLocalReceiptWasCompleted() async throws {
        let (model, health, journal) = try setup()
        model.receive(packet(), deviceID: "cuff", deviceName: "UA-651BLE")
        await model.saveWaiting()
        XCTAssertTrue(journal.state.pending.isEmpty)
        health.pressureError = HealthSaveError.pressureNotVerified
        await model.retryLatestSave()
        XCTAssertEqual(model.pending.count, 1)
        XCTAssertFalse(journal.state.pending[0].bloodPressureSaved)
        XCTAssertNotEqual(model.latestStatus, "Saved to Apple Health")
        health.pressureError = nil
        await model.saveWaiting()
        XCTAssertTrue(model.pending.isEmpty)
        XCTAssertEqual(model.latestStatus, "Saved to Apple Health")
    }
}

@MainActor
private final class MockHealthWriter: HealthWriting {
    var available = true
    var canSavePressure = true
    var canSavePulse = true
    var pressureIDs: [String] = []
    var pulseIDs: [String] = []
    var requestedPulse: [Bool] = []
    var onFirstPressure: (() -> Void)?
    var pressureError: Error?

    func requestAccess(includePulse: Bool) async throws { requestedPulse.append(includePulse) }
    func savePressure(_ reading: PendingReading) async throws {
        guard canSavePressure else { throw HealthSaveError.pressurePermission }
        if let pressureError { throw pressureError }
        pressureIDs.append(reading.id)
        if pressureIDs.count == 1 { onFirstPressure?() }
    }
    func savePulse(_ reading: PendingReading) async throws {
        guard canSavePulse else { throw HealthSaveError.pulsePermission }
        pulseIDs.append(reading.id)
    }
}
