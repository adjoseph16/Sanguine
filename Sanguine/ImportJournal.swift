import Foundation
import CryptoKit

struct PendingReading: Codable, Identifiable, Equatable {
    let id: String
    let measurement: BloodPressureMeasurement
    let deviceName: String
    let deviceID: String
    let receivedAt: Date
    var date: Date?
    let includePulse: Bool
    var bloodPressureSaved = false
    var pulseSaved = false
    var ownershipReviewRequired: Bool?

    var needsOwnershipReview: Bool { ownershipReviewRequired == true }

    var needsPulse: Bool { includePulse && measurement.pulse != nil && !pulseSaved }
    var isComplete: Bool { bloodPressureSaved && !needsPulse }

    init(measurement: BloodPressureMeasurement, payload: Data, deviceID: String, deviceName: String,
         includePulse: Bool, receivedAt: Date = .now) {
        self.measurement = measurement
        self.deviceName = deviceName
        self.deviceID = deviceID
        self.receivedAt = receivedAt
        self.includePulse = includePulse
        // No timestamp means no safe way to identify retransmissions across connections.
        // Keep these distinct and require the user to confirm their measurement time.
        if measurement.deviceDate != nil {
            let input = Data(deviceID.utf8) + payload
            id = SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
        } else {
            id = UUID().uuidString
        }
        if let candidate = measurement.deviceDate, candidate <= receivedAt.addingTimeInterval(300),
           candidate >= Date(timeIntervalSince1970: 946684800) {
            date = candidate
        }
    }
}

struct ImportState: Codable, Equatable {
    var version = 1
    var pending: [PendingReading] = []
    var completed: Set<String> = []
    var pairingReview: PairingReview?
}

/// Mutations are committed to disk before they become visible to callers.
/// Saved readings leave only fingerprints, never a second measurement history.
final class ImportJournal {
    private(set) var state: ImportState
    private let file: URL
    private let writeData: (Data, URL) throws -> Void

    init(directory: URL? = nil, writeData: ((Data, URL) throws -> Void)? = nil) throws {
        let base = try directory ?? FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Sanguine", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var excluded = base
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        file = base.appendingPathComponent("imports.json")
        self.writeData = writeData ?? { data, destination in
            try data.write(to: destination, options: [.atomic, .completeFileProtection])
        }
        if FileManager.default.fileExists(atPath: file.path) {
            state = try JSONDecoder().decode(ImportState.self, from: Data(contentsOf: file))
            guard state.version == 1 else { throw JournalError.unsupportedVersion }
        } else {
            state = ImportState()
        }
    }

    @discardableResult
    func enqueue(_ reading: PendingReading) throws -> Bool {
        guard !state.completed.contains(reading.id), !state.pending.contains(where: { $0.id == reading.id }) else { return false }
        try mutate { $0.pending.append(reading) }
        return true
    }

    func update(_ reading: PendingReading) throws {
        try mutate { state in
            guard let index = state.pending.firstIndex(where: { $0.id == reading.id }) else { return }
            if reading.isComplete {
                state.completed.insert(reading.id)
                state.pending.remove(at: index)
            } else {
                state.pending[index] = reading
            }
        }
    }

    func discard(id: String) throws {
        try discard(ids: [id])
    }

    func beginPairingReview(deviceID: String, at date: Date = .now) throws {
        try mutate { state in
            let ids = (state.pairingReview?.deviceIDs ?? []).union([deviceID])
            state.pairingReview = PairingReview(active: true, cutoff: date, deviceIDs: ids)
        }
    }

    func registerRecoveryDevice(_ id: String) throws {
        guard state.pairingReview?.active == true, state.pairingReview?.deviceIDs.contains(id) != true else { return }
        try mutate { $0.pairingReview?.deviceIDs.insert(id) }
    }

    func finishPairingReview(at date: Date = .now) throws {
        guard !state.pending.contains(where: { $0.needsOwnershipReview }) else { throw JournalError.reviewStillPending }
        try mutate {
            $0.pairingReview?.active = false
            $0.pairingReview?.cutoff = date
        }
    }

    /// Explicitly retry a previously completed or removed reading without dropping
    /// progress for an item that is already in the queue.
    func retry(_ reading: PendingReading) throws {
        guard !state.pending.contains(where: { $0.id == reading.id }) else { return }
        var item = reading
        item.bloodPressureSaved = false
        item.pulseSaved = false
        try mutate { state in
            state.completed.remove(item.id)
            state.pending.append(item)
        }
    }

    func discard(ids: Set<String>) throws {
        let pendingIDs = Set(state.pending.map(\.id)).intersection(ids)
        guard !pendingIDs.isEmpty else { return }
        try mutate { state in
            state.pending.removeAll { pendingIDs.contains($0.id) }
            // Respect explicit removal if the cuff replays this same reading later.
            state.completed.formUnion(pendingIDs)
        }
    }

    private func mutate(_ body: (inout ImportState) -> Void) throws {
        var candidate = state
        body(&candidate)
        try writeData(JSONEncoder().encode(candidate), file)
        state = candidate
    }
}

enum JournalError: LocalizedError {
    case unsupportedVersion
    case reviewStillPending
    var errorDescription: String? {
        switch self {
        case .unsupportedVersion: return "This app version cannot read the local import queue. It has been left intact."
        case .reviewStillPending: return "Review or remove the waiting cuff readings before resuming automatic saves."
        }
    }
}
