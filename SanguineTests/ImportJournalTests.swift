import XCTest
@testable import Sanguine

final class ImportJournalTests: XCTestCase {
    func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    func reading(dated: Bool = true, pulse: Bool = true) -> PendingReading {
        let value = BloodPressureMeasurement(systolic: 120, diastolic: 80, meanArterialPressure: 93,
            pulse: pulse ? 65 : nil, deviceDate: dated ? Date(timeIntervalSince1970: 1700000000) : nil,
            userID: nil, status: nil)
        return PendingReading(measurement: value, payload: Data([1, 2, 3]), deviceID: "cuff-1", deviceName: "UA-651BLE", includePulse: pulse)
    }

    func testReplayDeduplicationSurvivesRelaunchAndCompletion() throws {
        let location = directory()
        let journal = try ImportJournal(directory: location)
        var item = reading()
        XCTAssertTrue(try journal.enqueue(item))
        XCTAssertFalse(try journal.enqueue(reading()))
        item.bloodPressureSaved = true
        try journal.update(item)
        XCTAssertEqual(try ImportJournal(directory: location).state.pending.first?.bloodPressureSaved, true)
        item.pulseSaved = true
        try journal.update(item)
        let reopened = try ImportJournal(directory: location)
        XCTAssertTrue(reopened.state.pending.isEmpty)
        XCTAssertFalse(try reopened.enqueue(reading()))
        let file = try String(contentsOf: location.appendingPathComponent("imports.json"), encoding: .utf8)
        XCTAssertFalse(file.contains("systolic"))
        XCTAssertFalse(file.contains("deviceName"))
    }

    func testIdenticalValuesWithNoTimestampStayDistinct() throws {
        let journal = try ImportJournal(directory: directory())
        let first = reading(dated: false)
        let second = reading(dated: false)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNil(first.date)
        try journal.enqueue(first)
        try journal.enqueue(second)
        XCTAssertEqual(journal.state.pending.count, 2)
    }

    func testFailedDiskWriteDoesNotPretendToAcceptReading() throws {
        let journal = try ImportJournal(directory: directory()) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertThrowsError(try journal.enqueue(reading()))
        XCTAssertTrue(journal.state.pending.isEmpty)
    }

    func testCorruptQueueIsNotSilentlyOverwritten() throws {
        let location = directory()
        _ = try ImportJournal(directory: location)
        let file = location.appendingPathComponent("imports.json")
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try ImportJournal(directory: location))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "broken")
    }

    func testPulseAbsentDoesNotBlockCompletion() throws {
        let journal = try ImportJournal(directory: directory())
        var item = reading(pulse: false)
        try journal.enqueue(item)
        item.bloodPressureSaved = true
        XCTAssertTrue(item.isComplete)
        try journal.update(item)
        XCTAssertTrue(journal.state.pending.isEmpty)
    }

    func testDiscardPreventsReimport() throws {
        let journal = try ImportJournal(directory: directory())
        let item = reading()
        try journal.enqueue(item)
        try journal.discard(id: item.id)
        XCTAssertFalse(try journal.enqueue(item))
    }

    func testFutureClockNeedsDateConfirmation() {
        let now = Date()
        let value = BloodPressureMeasurement(systolic: 120, diastolic: 80, meanArterialPressure: nil,
            pulse: nil, deviceDate: now.addingTimeInterval(3600), userID: nil, status: nil)
        let item = PendingReading(measurement: value, payload: Data(), deviceID: "1", deviceName: "Cuff", includePulse: false, receivedAt: now)
        XCTAssertNil(item.date)
    }

    func testBulkRemovalIsDurableAndLeavesUnselectedReadings() throws {
        let location = directory()
        let journal = try ImportJournal(directory: location)
        let first = reading(dated: false)
        let second = reading(dated: false)
        let third = reading(dated: false)
        for item in [first, second, third] { try journal.enqueue(item) }
        try journal.discard(ids: [first.id, third.id, "not-in-queue"])
        let reopened = try ImportJournal(directory: location)
        XCTAssertEqual(reopened.state.pending, [second])
        XCTAssertEqual(reopened.state.completed, [first.id, third.id])
        XCTAssertFalse(try reopened.enqueue(first))
        XCTAssertFalse(try reopened.enqueue(third))
    }

    func testBulkRemovalFailureKeepsEntireSelection() throws {
        var failWrites = false
        let journal = try ImportJournal(directory: directory()) { _, _ in
            if failWrites { throw CocoaError(.fileWriteOutOfSpace) }
        }
        let first = reading(dated: false)
        let second = reading(dated: false)
        try journal.enqueue(first)
        try journal.enqueue(second)
        failWrites = true
        XCTAssertThrowsError(try journal.discard(ids: [first.id, second.id]))
        XCTAssertEqual(journal.state.pending, [first, second])
        XCTAssertTrue(journal.state.completed.isEmpty)
    }

    func testExplicitRetryRequeuesValuesBeforeSavingAndPreservesPendingProgress() throws {
        let location = directory()
        let journal = try ImportJournal(directory: location)
        var item = reading()
        try journal.enqueue(item)
        item.bloodPressureSaved = true
        item.pulseSaved = true
        try journal.update(item)
        try journal.retry(item)
        let reopened = try ImportJournal(directory: location)
        XCTAssertEqual(reopened.state.pending.count, 1)
        XCTAssertFalse(reopened.state.pending[0].bloodPressureSaved)
        XCTAssertFalse(reopened.state.pending[0].pulseSaved)
        XCTAssertFalse(reopened.state.completed.contains(item.id))
        var partial = reopened.state.pending[0]
        partial.bloodPressureSaved = true
        try reopened.update(partial)
        try reopened.retry(item)
        XCTAssertEqual(reopened.state.pending, [partial])
    }
}
