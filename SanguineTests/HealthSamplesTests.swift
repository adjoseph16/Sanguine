import XCTest
import HealthKit
@testable import Sanguine

final class HealthSamplesTests: XCTestCase {
    func reading() -> PendingReading {
        PendingReading(measurement: BloodPressureMeasurement(systolic: 123, diastolic: 78, meanArterialPressure: 92,
            pulse: 61, deviceDate: Date(timeIntervalSince1970: 1700000000), userID: nil, status: 1),
            payload: Data([1, 2]), deviceID: "cuff", deviceName: "UA-651BLE", includePulse: true)
    }

    func testPressureIsOneCorrelationWithTwoQuantities() throws {
        let item = reading()
        let sample = try HealthSamples.pressure(item)
        XCTAssertEqual(sample.objects.count, 2)
        let systolic = try XCTUnwrap(sample.objects(for: HKQuantityType(.bloodPressureSystolic)).first as? HKQuantitySample)
        let diastolic = try XCTUnwrap(sample.objects(for: HKQuantityType(.bloodPressureDiastolic)).first as? HKQuantitySample)
        XCTAssertEqual(systolic.quantity.doubleValue(for: .millimeterOfMercury()), 123)
        XCTAssertEqual(diastolic.quantity.doubleValue(for: .millimeterOfMercury()), 78)
        XCTAssertEqual(sample.startDate, item.date)
        XCTAssertEqual(systolic.device?.manufacturer, "A&D Medical")
        XCTAssertNotNil(systolic.metadata?[HKMetadataKeySyncIdentifier])
        XCTAssertNotNil(diastolic.metadata?[HKMetadataKeySyncIdentifier])
        XCTAssertEqual(systolic.metadata?["SanguineReadingIdentifier"] as? String, item.id)
        XCTAssertNotNil(sample.metadata?[HKMetadataKeySyncIdentifier])
        XCTAssertEqual(sample.device, systolic.device)
        XCTAssertEqual(sample.device, diastolic.device)
    }

    func testRetryIdentifiersAreStableAndSeparateAcrossComponents() throws {
        let item = reading()
        let first = try HealthSamples.pressure(item)
        let retry = try HealthSamples.pressure(item)
        let pulse = try HealthSamples.pulse(item)
        XCTAssertEqual(first.metadata?["SanguineComponentIdentifier"] as? String, retry.metadata?["SanguineComponentIdentifier"] as? String)
        XCTAssertNotEqual(first.metadata?["SanguineComponentIdentifier"] as? String, pulse.metadata?[HKMetadataKeySyncIdentifier] as? String)
        XCTAssertEqual(pulse.metadata?[HKMetadataKeySyncVersion] as? Int, 1)
        XCTAssertEqual(pulse.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), 61)
    }

    func testMissingDateBlocksBothHealthSamples() {
        var item = reading()
        item.date = nil
        XCTAssertThrowsError(try HealthSamples.pressure(item))
        XCTAssertThrowsError(try HealthSamples.pulse(item))
    }

}
