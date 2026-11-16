import Foundation
import HealthKit

@MainActor
protocol HealthWriting {
    var available: Bool { get }
    var canSavePressure: Bool { get }
    var canSavePulse: Bool { get }
    func requestAccess(includePulse: Bool) async throws
    func savePressure(_ reading: PendingReading) async throws
    func savePulse(_ reading: PendingReading) async throws
}

@MainActor
final class HealthWriter: HealthWriting {
    private let store = HKHealthStore()
    var available: Bool { HKHealthStore.isHealthDataAvailable() }
    var canSavePressure: Bool {
        available && [HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)]
            .allSatisfy { store.authorizationStatus(for: $0) == .sharingAuthorized }
    }
    var canSavePulse: Bool { available && store.authorizationStatus(for: HKQuantityType(.heartRate)) == .sharingAuthorized }

    func requestAccess(includePulse: Bool) async throws {
        guard available else { throw HealthSaveError.unavailable }
        var types: Set<HKSampleType> = [HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)]
        if includePulse { types.insert(HKQuantityType(.heartRate)) }
        // Correlation permissions derive from the two quantity types. Read access is deliberately empty.
        try await store.requestAuthorization(toShare: types, read: [])
    }

    func savePressure(_ reading: PendingReading) async throws {
        guard canSavePressure else { throw HealthSaveError.pressurePermission }
        try await store.save(HealthSamples.pressure(reading))
    }

    func savePulse(_ reading: PendingReading) async throws {
        guard canSavePulse else { throw HealthSaveError.pulsePermission }
        try await store.save(HealthSamples.pulse(reading))
    }
}

enum HealthSamples {
    static func metadata(_ reading: PendingReading, component: String) -> [String: Any] {
        var metadata: [String: Any] = [
            HKMetadataKeySyncIdentifier: "sanguine.\(reading.id).\(component)",
            HKMetadataKeySyncVersion: 1
        ]
        if let status = reading.measurement.status { metadata["SanguineCuffStatus"] = Int(status) }
        return metadata
    }

    static func device(_ reading: PendingReading) -> HKDevice {
        HKDevice(name: reading.deviceName, manufacturer: "A&D Medical", model: "UA-651BLE",
                 hardwareVersion: nil, firmwareVersion: nil, softwareVersion: nil,
                 localIdentifier: reading.deviceID, udiDeviceIdentifier: nil)
    }

    static func pressure(_ reading: PendingReading) throws -> HKCorrelation {
        guard let date = reading.date else { throw HealthSaveError.missingDate }
        let unit = HKUnit.millimeterOfMercury()
        let systolic = HKQuantitySample(type: HKQuantityType(.bloodPressureSystolic),
            quantity: HKQuantity(unit: unit, doubleValue: reading.measurement.systolic), start: date, end: date,
            device: device(reading), metadata: metadata(reading, component: "systolic"))
        let diastolic = HKQuantitySample(type: HKQuantityType(.bloodPressureDiastolic),
            quantity: HKQuantity(unit: unit, doubleValue: reading.measurement.diastolic), start: date, end: date,
            device: device(reading), metadata: metadata(reading, component: "diastolic"))
        return HKCorrelation(type: HKCorrelationType(.bloodPressure), start: date, end: date,
                             objects: [systolic, diastolic], metadata: metadata(reading, component: "pressure"))
    }

    static func pulse(_ reading: PendingReading) throws -> HKQuantitySample {
        guard let date = reading.date else { throw HealthSaveError.missingDate }
        guard let pulse = reading.measurement.pulse else { throw HealthSaveError.missingPulse }
        return HKQuantitySample(type: HKQuantityType(.heartRate),
            quantity: HKQuantity(unit: HKUnit.count().unitDivided(by: .minute()), doubleValue: pulse),
            start: date, end: date, device: device(reading), metadata: metadata(reading, component: "pulse"))
    }
}

enum HealthSaveError: LocalizedError {
    case unavailable, pressurePermission, pulsePermission, missingDate, missingPulse
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Apple Health is not available on this device."
        case .pressurePermission: return "Allow Sanguine to write systolic and diastolic blood pressure in Apple Health. Your reading is waiting here."
        case .pulsePermission: return "Blood pressure is saved. Allow Heart Rate writes in Apple Health to save the pulse, or remove this pending item to skip it."
        case .missingDate: return "Confirm the measurement time before saving this reading."
        case .missingPulse: return "This reading has no pulse value."
        }
    }
}
