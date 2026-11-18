import XCTest
import HealthKit
@testable import Sanguine

@MainActor
final class HealthWriterTests: XCTestCase {
    func reading() -> PendingReading {
        PendingReading(measurement: BloodPressureMeasurement(systolic: 123, diastolic: 78,
            meanArterialPressure: nil, pulse: 61, deviceDate: Date(timeIntervalSince1970: 1700000000),
            userID: nil, status: nil), payload: Data([1, 2]), deviceID: "cuff", deviceName: "UA-651BLE", includePulse: true)
    }

    func testPressureSaveIsVerifiedAgainstCorrelationAndBothStoredQuantities() async throws {
        let store = FakeHealthStore()
        try await HealthWriter(store: store).savePressure(reading())
        XCTAssertEqual(Set(store.queriedTypes), [HKCorrelationType(.bloodPressure).identifier,
            HKQuantityType(.bloodPressureSystolic).identifier, HKQuantityType(.bloodPressureDiastolic).identifier])
    }

    func testSaveCallbackWithoutStoredDataFailsInsteadOfReportingSuccess() async {
        let store = FakeHealthStore()
        store.returnNoSamples = true
        do {
            try await HealthWriter(store: store).savePressure(reading())
            XCTFail("An empty Health database cannot confirm a saved reading")
        } catch {
            XCTAssertEqual(error as? HealthSaveError, .pressureNotVerified)
        }
    }

    func testCorrelationWithoutOneStoredQuantityIsNotConfirmed() async {
        let store = FakeHealthStore()
        store.hiddenType = HKQuantityType(.bloodPressureDiastolic).identifier
        do {
            try await HealthWriter(store: store).savePressure(reading())
            XCTFail("Both quantities must exist in Health")
        } catch { XCTAssertEqual(error as? HealthSaveError, .pressureNotVerified) }
    }

    func testFailedVerificationDoesNotExpandHealthReadPermissions() async throws {
        let store = FakeHealthStore()
        let writer = HealthWriter(store: store)
        try await writer.requestAccess(includePulse: false)
        XCTAssertTrue(store.requestedRead.isEmpty)
        XCTAssertEqual(store.requestedShare, [HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)])
    }

    func testPulseSaveAlsoRequiresItsStoredSample() async throws {
        let store = FakeHealthStore()
        let writer = HealthWriter(store: store)
        try await writer.savePulse(reading())
        store.returnNoSamples = true
        do {
            try await writer.savePulse(reading())
            XCTFail("A missing pulse must remain pending")
        } catch { XCTAssertEqual(error as? HealthSaveError, .pulseNotVerified) }
    }

    func testPermissionFailurePreventsSaveAndVerification() async {
        let store = FakeHealthStore()
        store.status = .sharingDenied
        do {
            try await HealthWriter(store: store).savePressure(reading())
            XCTFail("Denied writes should fail")
        } catch { XCTAssertEqual(error as? HealthSaveError, .pressurePermission) }
        XCTAssertTrue(store.saved.isEmpty)
        XCTAssertTrue(store.queriedTypes.isEmpty)
    }

    func testAcceptedButMissingFirstWriteIsRetriedWithSameSyncIdentifier() async throws {
        let store = FakeHealthStore()
        store.dropFirstWrite = true
        try await HealthWriter(store: store).savePressure(reading())
        XCTAssertEqual(store.savedIdentifiers.count, 2)
        XCTAssertEqual(Set(store.savedIdentifiers).count, 1)
    }
}

@MainActor
private final class FakeHealthStore: HealthStoreAccess {
    var available = true
    var status: HKAuthorizationStatus = .sharingAuthorized
    var returnNoSamples = false
    var hiddenType: String?
    var saved: [HKObject] = []
    var dropFirstWrite = false
    var savedIdentifiers: [String] = []
    var queriedTypes: [String] = []
    var requestedRead: Set<HKObjectType> = []
    var requestedShare: Set<HKSampleType> = []

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus { status }
    func requestAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>) async throws {
        requestedShare = toShare
        requestedRead = read
    }
    func save(_ object: HKObject) async throws {
        savedIdentifiers.append(object.metadata?["SanguineComponentIdentifier"] as? String ?? "")
        if dropFirstWrite && savedIdentifiers.count == 1 { return }
        saved = [object]
    }
    func samples(type: HKSampleType, predicate: NSPredicate) async throws -> [HKSample] {
        queriedTypes.append(type.identifier)
        guard !returnNoSamples, hiddenType != type.identifier else { return [] }
        var all = saved.compactMap { $0 as? HKSample }
        for case let correlation as HKCorrelation in saved { all += Array(correlation.objects) }
        return all.filter { $0.sampleType == type }
    }
}
