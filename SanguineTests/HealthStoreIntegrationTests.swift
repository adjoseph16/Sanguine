import XCTest
import HealthKit
@testable import Sanguine

@MainActor
final class HealthStoreIntegrationTests: XCTestCase {
    func testBloodPressureSaveActuallyCreatesAReadableCorrelation() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic Health writes are tested only in the simulator.")
        #endif
        let store = HKHealthStore()
        guard HKHealthStore.isHealthDataAvailable(),
              store.authorizationStatus(for: HKQuantityType(.bloodPressureSystolic)) == .sharingAuthorized,
              store.authorizationStatus(for: HKQuantityType(.bloodPressureDiastolic)) == .sharingAuthorized else {
            throw XCTSkip("Enable blood pressure writes in the simulator before running this integration test.")
        }
        for _ in 0..<5 { try await roundTrip(store: store) }
    }

    private func roundTrip(store: HKHealthStore) async throws {
        let now = Date()
        let reading = PendingReading(measurement: BloodPressureMeasurement(systolic: 123, diastolic: 78,
            meanArterialPressure: nil, pulse: nil, deviceDate: now, userID: nil, status: nil),
            payload: Data(UUID().uuidString.utf8), deviceID: UUID().uuidString,
            deviceName: "Sanguine simulator integration test", includePulse: false, receivedAt: now)
        do {
            let writer = HealthWriter()
            try await writer.savePressure(reading)
            let predicate = HKQuery.predicateForObjects(withMetadataKey: "SanguineComponentIdentifier",
                allowedValues: ["sanguine.\(reading.id).pressure"])
            let results = try await samples(store: store, type: HKCorrelationType(.bloodPressure), predicate: predicate)
            let correlation = try XCTUnwrap(results.first as? HKCorrelation)
            XCTAssertEqual(correlation.objects.count, 2)
            try await store.save(HealthSamples.pressure(reading))
            try await writer.savePressure(reading)
            try await writer.savePressure(reading)
            let retried = try await samples(store: store, type: HKCorrelationType(.bloodPressure), predicate: predicate)
            XCTAssertEqual(retried.count, 1, "Verified retries must not create duplicate readings")
            let persisted = try XCTUnwrap(retried.first as? HKCorrelation)
            let systolic = try await samples(store: store, type: HKQuantityType(.bloodPressureSystolic),
                predicate: HKQuery.predicateForObjects(with: Set(persisted.objects.map(\.uuid))))
            let diastolic = try await samples(store: store, type: HKQuantityType(.bloodPressureDiastolic),
                predicate: HKQuery.predicateForObjects(with: Set(persisted.objects.map(\.uuid))))
            XCTAssertEqual(systolic.count, 1)
            XCTAssertEqual(diastolic.count, 1)
            try await cleanup(store: store, reading: reading)
        } catch {
            try? await cleanup(store: store, reading: reading)
            throw error
        }
    }

    private func cleanup(store: HKHealthStore, reading: PendingReading) async throws {
        let components: [(HKSampleType, String)] = [(HKCorrelationType(.bloodPressure), "pressure"),
            (HKQuantityType(.bloodPressureSystolic), "systolic"), (HKQuantityType(.bloodPressureDiastolic), "diastolic")]
        for (type, _) in components {
            let predicate = HKQuery.predicateForObjects(withMetadataKey: "SanguineReadingIdentifier",
                allowedValues: [reading.id])
            let remaining = try await samples(store: store, type: type, predicate: predicate)
            if !remaining.isEmpty { try await store.delete(remaining) }
        }
    }

    private func samples(store: HKHealthStore, type: HKSampleType, predicate: NSPredicate) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples ?? []) }
            }
            store.execute(query)
        }
    }
}
