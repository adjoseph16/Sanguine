import XCTest
@testable import Sanguine

final class CuffPickerHandoffTests: XCTestCase {
    private func cuff() -> SavedCuff { SavedCuff(id: UUID(), name: "A&D_UA-651BLE", model: "UA-651BLE") }

    func testAddedWhileAwaitingAuthorizationThenAuthorizedBeforeDismissal() {
        let selected = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [])
        handoff.presented()
        handoff.added(id: selected.id) // Initial AS state is awaitingAuthorization.
        XCTAssertNil(handoff.takeSelection(authorized: []))
        XCTAssertNil(handoff.takeSelection(authorized: [selected])) // No handoff under picker.
        handoff.dismissed()
        XCTAssertEqual(handoff.takeSelection(authorized: [selected]), selected)
    }

    func testAuthorizationArrivingAfterDismissalStillFinishesHandoff() {
        let selected = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [])
        handoff.added(id: selected.id)
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: []))
        XCTAssertTrue(handoff.hasPendingSelection)
        XCTAssertEqual(handoff.takeSelection(authorized: [selected]), selected)
    }

    func testNewAuthorizationSnapshotCanCompleteWithoutAnAddedEvent() {
        let existing = cuff(), selected = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [existing])
        handoff.dismissed()
        XCTAssertEqual(handoff.takeSelection(authorized: [existing, selected]), selected)
    }

    func testLateAuthorizationSnapshotWithoutAnAddedEventStillFinishesHandoff() {
        let existing = cuff(), selected = cuff()
        var handoff = CuffPickerHandoff()
        let request = handoff.begin(migrating: nil, authorized: [existing])
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: [existing]))
        XCTAssertFalse(handoff.hasPendingSelection)
        XCTAssertTrue(handoff.acceptsCompletion(for: request))
        XCTAssertEqual(handoff.takeSelection(authorized: [existing, selected]), selected)
        XCTAssertNil(handoff.takeSelection(authorized: [existing, selected]))
    }

    func testCancelledWaitDoesNotAcceptALateSnapshotWithoutAnAddedEvent() {
        let selected = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [])
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: []))
        handoff.cancel()
        XCTAssertNil(handoff.takeSelection(authorized: [selected]))
    }

    func testExplicitCandidateWinsOverMigrationAndUnrelatedNewAuthorization() {
        let migration = cuff(), selected = cuff(), unrelated = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: migration.id, authorized: [])
        handoff.added(id: selected.id)
        handoff.dismissed()
        XCTAssertEqual(handoff.takeSelection(authorized: [migration, unrelated, selected]), selected)
    }

    func testExplicitExistingSelectionWinsOverNewSnapshotAuthorization() {
        let selected = cuff(), unrelated = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [selected])
        handoff.added(id: selected.id)
        handoff.dismissed()
        XCTAssertEqual(handoff.takeSelection(authorized: [unrelated, selected]), selected)
    }

    func testPendingExplicitSelectionDoesNotFallBackToAnotherAuthorizedCuff() {
        let migration = cuff(), selected = cuff(), unrelated = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: migration.id, authorized: [])
        handoff.added(id: selected.id)
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: [migration, unrelated]))
        XCTAssertEqual(handoff.takeSelection(authorized: [migration, unrelated, selected]), selected)
    }

    func testMultipleExplicitCandidatesNeverChooseAnAuthorizedSubsetOrMigration() {
        let migration = cuff(), first = cuff(), second = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: migration.id, authorized: [])
        handoff.added(id: first.id)
        handoff.added(id: second.id)
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: [migration, first]))
        XCTAssertNil(handoff.takeSelection(authorized: [migration, first, second]))
    }

    func testMigrationTargetWinsOverUnrelatedNewAuthorizationAndWaitsForItsOwn() {
        let migration = cuff(), unrelated = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: migration.id, authorized: [])
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: [unrelated]))
        XCTAssertEqual(handoff.takeSelection(authorized: [unrelated, migration]), migration)
    }

    func testMigrationCompletesWithoutAnAddedEvent() {
        let selected = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: selected.id, authorized: [])
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: []))
        XCTAssertEqual(handoff.takeSelection(authorized: [selected]), selected)
    }

    func testCancellationDoesNotChooseAnUnrelatedAuthorizedCuff() {
        let existing = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [existing])
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: [existing]))
        XCTAssertFalse(handoff.hasPendingSelection)
        handoff.cancel()
        XCTAssertNil(handoff.takeSelection(authorized: [cuff()]))
    }

    func testAmbiguousSnapshotNeverChoosesAnArbitraryCuff() {
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [])
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: [cuff(), cuff()]))
    }

    func testPickerFailureWaitsForDismissalAndNeverHandsOff() {
        let selected = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [])
        handoff.presented()
        handoff.added(id: selected.id)
        handoff.failed("Pairing failed")
        XCTAssertTrue(handoff.isVisible)
        XCTAssertNil(handoff.takeSelection(authorized: [selected]))
        handoff.dismissed()
        XCTAssertFalse(handoff.isVisible)
        XCTAssertEqual(handoff.error, "Pairing failed")
        XCTAssertNil(handoff.takeSelection(authorized: [selected]))
    }

    func testDuplicateAuthorizationAndDismissalDeliverOnlyOnce() {
        let selected = cuff()
        var handoff = CuffPickerHandoff()
        _ = handoff.begin(migrating: nil, authorized: [])
        handoff.added(id: selected.id)
        handoff.dismissed()
        XCTAssertEqual(handoff.takeSelection(authorized: [selected]), selected)
        handoff.dismissed()
        XCTAssertNil(handoff.takeSelection(authorized: [selected]))
    }

    func testOldRequestCompletionsAreIgnoredAfterRestartOrSuccessfulHandoff() {
        let selected = cuff()
        var handoff = CuffPickerHandoff()
        let first = handoff.begin(migrating: nil, authorized: [])
        handoff.cancel()
        XCTAssertFalse(handoff.acceptsCompletion(for: first))
        let second = handoff.begin(migrating: nil, authorized: [])
        XCTAssertFalse(handoff.acceptsCompletion(for: first))
        XCTAssertTrue(handoff.acceptsCompletion(for: second))
        handoff.added(id: selected.id)
        handoff.dismissed()
        _ = handoff.takeSelection(authorized: [selected])
        XCTAssertFalse(handoff.acceptsCompletion(for: second))
    }
}
