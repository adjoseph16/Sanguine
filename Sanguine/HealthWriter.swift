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
    private let store: HealthStoreAccess
    init(store: HealthStoreAccess? = nil) { self.store = store ?? SystemHealthStore() }
    var available: Bool { store.available }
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
        if try await pressureIsStored(reading) { return }
        let sample = try HealthSamples.pressure(reading)
        for _ in 0..<2 {
            do { try await store.save(sample) }
            catch {
                if try await pressureIsStored(reading) { return }
                throw error
            }
            for attempt in 0..<3 {
                if try await pressureIsStored(reading) { return }
                if attempt < 2 { try await Task.sleep(for: .milliseconds(250)) }
            }
        }
        throw HealthSaveError.pressureNotVerified
    }

    private func pressureIsStored(_ reading: PendingReading) async throws -> Bool {
        // Query only records authored by this app. HealthKit permits access to our
        // own writes without asking to read anyone else's Health data.
        let correlations = try await savedSamples(type: HKCorrelationType(.bloodPressure), reading: reading, component: "pressure")
        let unit = HKUnit.millimeterOfMercury()
        guard let date = reading.date else { return false }
        for case let correlation as HKCorrelation in correlations {
            guard abs(correlation.startDate.timeIntervalSince(date)) < 1 else { continue }
            let sys = correlation.objects(for: HKQuantityType(.bloodPressureSystolic)).compactMap { $0 as? HKQuantitySample }
                .filter { Self.matches($0, value: reading.measurement.systolic, date: date, unit: unit) }
            let dia = correlation.objects(for: HKQuantityType(.bloodPressureDiastolic)).compactMap { $0 as? HKQuantitySample }
                .filter { Self.matches($0, value: reading.measurement.diastolic, date: date, unit: unit) }
            guard !sys.isEmpty, !dia.isEmpty else { continue }
            let storedSys = try await storedMembers(sys, type: HKQuantityType(.bloodPressureSystolic))
            let storedDia = try await storedMembers(dia, type: HKQuantityType(.bloodPressureDiastolic))
            if storedSys.contains(where: { Self.matches($0, value: reading.measurement.systolic, date: date, unit: unit) }),
               storedDia.contains(where: { Self.matches($0, value: reading.measurement.diastolic, date: date, unit: unit) }) { return true }
        }
        return false
    }

    private func storedMembers(_ members: [HKQuantitySample], type: HKQuantityType) async throws -> [HKQuantitySample] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(with: Set(members.map(\.uuid)))
        ])
        return try await store.samples(type: type, predicate: predicate).compactMap { $0 as? HKQuantitySample }
    }

    func savePulse(_ reading: PendingReading) async throws {
        guard canSavePulse else { throw HealthSaveError.pulsePermission }
        for _ in 0..<2 {
            try await store.save(HealthSamples.pulse(reading))
            for attempt in 0..<3 {
                let samples = try await savedSamples(type: HKQuantityType(.heartRate), reading: reading, component: "pulse")
                if let date = reading.date, let pulse = reading.measurement.pulse,
                   samples.compactMap({ $0 as? HKQuantitySample }).contains(where: {
                       Self.matches($0, value: pulse, date: date, unit: HKUnit.count().unitDivided(by: .minute()))
                   }) { return }
                if attempt < 2 { try await Task.sleep(for: .milliseconds(250)) }
            }
        }
        throw HealthSaveError.pulseNotVerified
    }

    private func savedSamples(type: HKSampleType, reading: PendingReading, component: String) async throws -> [HKSample] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            NSCompoundPredicate(orPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(withMetadataKey: "SanguineComponentIdentifier",
                    allowedValues: ["sanguine.\(reading.id).\(component)"]),
                HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier,
                    allowedValues: ["sanguine.\(reading.id).\(component)"])
            ])
        ])
        return try await store.samples(type: type, predicate: predicate)
    }

    private static func matches(_ sample: HKQuantitySample, value: Double, date: Date, unit: HKUnit) -> Bool {
        abs(sample.quantity.doubleValue(for: unit) - value) < 0.0001
            && abs(sample.startDate.timeIntervalSince(date)) < 1
            && abs(sample.endDate.timeIntervalSince(date)) < 1
    }
}

enum HealthSamples {
    static func metadata(_ reading: PendingReading, component: String) -> [String: Any] {
        var metadata: [String: Any] = [
            "SanguineReadingIdentifier": reading.id,
            "SanguineComponentIdentifier": "sanguine.\(reading.id).\(component)"
        ]
        metadata[HKMetadataKeySyncIdentifier] = "sanguine.\(reading.id).\(component)"
        metadata[HKMetadataKeySyncVersion] = 1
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
        let cuffDevice = device(reading)
        let systolic = HKQuantitySample(type: HKQuantityType(.bloodPressureSystolic),
            quantity: HKQuantity(unit: unit, doubleValue: reading.measurement.systolic), start: date, end: date,
            device: cuffDevice, metadata: metadata(reading, component: "systolic"))
        let diastolic = HKQuantitySample(type: HKQuantityType(.bloodPressureDiastolic),
            quantity: HKQuantity(unit: unit, doubleValue: reading.measurement.diastolic), start: date, end: date,
            device: cuffDevice, metadata: metadata(reading, component: "diastolic"))
        return HKCorrelation(type: HKCorrelationType(.bloodPressure), start: date, end: date,
                             objects: [systolic, diastolic], device: cuffDevice, metadata: metadata(reading, component: "pressure"))
    }

    static func pulse(_ reading: PendingReading) throws -> HKQuantitySample {
        guard let date = reading.date else { throw HealthSaveError.missingDate }
        guard let pulse = reading.measurement.pulse else { throw HealthSaveError.missingPulse }
        return HKQuantitySample(type: HKQuantityType(.heartRate),
            quantity: HKQuantity(unit: HKUnit.count().unitDivided(by: .minute()), doubleValue: pulse),
            start: date, end: date, device: device(reading), metadata: metadata(reading, component: "pulse"))
    }
}

enum HealthSaveError: LocalizedError, Equatable {
    case unavailable, pressurePermission, pulsePermission, missingDate, missingPulse, pressureNotVerified, pulseNotVerified
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Apple Health is not available on this device."
        case .pressurePermission: return "Allow Sanguine to write systolic and diastolic blood pressure in Apple Health. Your reading is waiting here."
        case .pulsePermission: return "Blood pressure is saved. Allow Heart Rate writes in Apple Health to save the pulse, or remove this pending item to skip it."
        case .missingDate: return "Confirm the measurement time before saving this reading."
        case .missingPulse: return "This reading has no pulse value."
        case .pressureNotVerified: return "The blood pressure save could not be verified in Apple Health. Your reading is still waiting here; retry to check and save it again."
        case .pulseNotVerified: return "The pulse save could not be verified in Apple Health. Pulse is still waiting here; retry to check and save it again."
        }
    }
}
