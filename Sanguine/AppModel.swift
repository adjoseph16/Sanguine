import Foundation
import Combine

@MainActor
final class AppModel: ObservableObject {
    let cuff: CuffConnection
    private let health: HealthWriting
    private let defaults: UserDefaults
    private var journal: ImportJournal?
    @Published private(set) var pending: [PendingReading] = []
    @Published private(set) var memoryOnly: [PendingReading] = []
    @Published private(set) var latest: PendingReading?
    @Published private(set) var latestStatus = ""
    @Published private(set) var importErrors: [String: String] = [:]
    @Published private(set) var storageError: String?
    @Published private(set) var recoveryReviewActive = false
    @Published var message: String?
    @Published private(set) var isSaving = false
    @Published private(set) var isRequestingAccess = false
    @Published private(set) var pressureAllowed = false
    @Published private(set) var pulseAllowed = false
    @Published var includePulse: Bool {
        didSet { defaults.set(includePulse, forKey: "includePulse") }
    }

    var canReceive: Bool { journal != nil && memoryOnly.isEmpty && storageError == nil }
    var ownershipReviewCount: Int { pending.filter(\.needsOwnershipReview).count }
    var healthAvailable: Bool { health.available }

    init(health: HealthWriting? = nil, journal: ImportJournal? = nil, defaults: UserDefaults = .standard, connection: CuffConnection? = nil) {
        self.defaults = defaults
        self.health = health ?? HealthWriter()
        cuff = connection ?? CuffConnection(defaults: defaults)
        includePulse = defaults.bool(forKey: "includePulse")
        do {
            self.journal = try journal ?? ImportJournal()
            pending = self.journal?.state.pending ?? []
            recoveryReviewActive = self.journal?.state.pairingReview?.active == true
        } catch {
            storageError = "The local retry queue could not be opened. Existing data was left intact. \(error.localizedDescription)"
        }
        refreshPermissions()
        cuff.onMeasurement = { [weak self] data, id, name in
            self?.receive(data, deviceID: id.uuidString, deviceName: name)
        }
        cuff.onPairingIssue = { [weak self] issue in self?.recordPairingIssue(issue) }
        cuff.onWillConnect = { [weak self] id in
            guard let self, self.canReceive, let journal = self.journal else { return false }
            do { try journal.registerRecoveryDevice(id.uuidString); return true }
            catch { self.storageError = "Could not protect readings during cuff recovery. \(error.localizedDescription)"; return false }
        }
        if let issue = cuff.pairingIssue { recordPairingIssue(issue) }
    }

    func refreshPermissions() {
        pressureAllowed = health.canSavePressure
        pulseAllowed = health.canSavePulse
    }

    func requestHealthAccess() async {
        guard !isRequestingAccess else { return }
        isRequestingAccess = true
        defer { isRequestingAccess = false }
        do {
            try await health.requestAccess(includePulse: includePulse || pending.contains(where: { $0.needsPulse }))
            refreshPermissions()
            if !pressureAllowed {
                message = "Blood pressure access is not enabled. You can change Sanguine's write permissions in Apple Health."
            }
            await saveWaiting()
        } catch { message = error.localizedDescription }
    }

    func receive(_ data: Data, deviceID: String, deviceName: String, receivedAt: Date = .now) {
        do {
            let measurement = try BloodPressureDecoder.decode(data)
            var item = PendingReading(measurement: measurement, payload: data, deviceID: deviceID,
                deviceName: deviceName, includePulse: includePulse, receivedAt: receivedAt)
            if journal?.state.pairingReview?.requiresReview(item) == true || cuff.pairingIssue != nil {
                item.ownershipReviewRequired = true
            }
            latest = item
            guard let journal else {
                keepInMemory(item)
                return
            }
            do {
                guard try journal.enqueue(item) else {
                    latestStatus = journal.state.completed.contains(item.id) ? "Already handled by Sanguine" : "Already waiting to save"
                    return
                }
                pending = journal.state.pending
                latestStatus = item.needsOwnershipReview ? "Review whose reading this is" : (item.date == nil ? "Confirm measurement time" : "Waiting to save to Apple Health")
                Task { await saveWaiting() }
            } catch { keepInMemory(item) }
        } catch { message = error.localizedDescription }
    }

    private func keepInMemory(_ item: PendingReading) {
        if !memoryOnly.contains(where: { $0.id == item.id }) { memoryOnly.append(item) }
        cuff.stop()
        storageError = "A reading could not be stored on this iPhone. Keep Sanguine open and retry local storage; closing the app could lose it."
        latestStatus = "Local storage needs attention"
    }

    func retryStorage() async {
        do {
            if journal == nil { journal = try ImportJournal() }
            guard let journal else { return }
            for item in memoryOnly { try journal.enqueue(item) }
            if let issue = cuff.pairingIssue { try ensurePairingReview(issue, journal: journal) }
            memoryOnly = []
            storageError = nil
            pending = journal.state.pending
            recoveryReviewActive = journal.state.pairingReview?.active == true
            await saveWaiting()
        } catch { storageError = "Local storage is still unavailable. \(error.localizedDescription)" }
    }

    func confirmDate(id: String, date: Date) async {
        guard !isSaving, let journal, var item = journal.state.pending.first(where: { $0.id == id }),
              !item.bloodPressureSaved else { return }
        item.date = date
        item.ownershipReviewRequired = false
        do {
            try journal.update(item)
            pending = journal.state.pending
            if latest?.id == id { latest = item }
            await saveWaiting()
        } catch { message = "Could not store the confirmed time. \(error.localizedDescription)" }
    }

    func discard(id: String) {
        discard(ids: [id])
    }

    func discard(ids: Set<String>) {
        guard !isSaving, let journal else { return }
        let removedIDs = Set(journal.state.pending.map(\.id)).intersection(ids)
        do {
            try journal.discard(ids: removedIDs)
            pending = journal.state.pending
            for id in removedIDs { importErrors[id] = nil }
            if let latest, removedIDs.contains(latest.id) { latestStatus = "Removed from waiting readings" }
        } catch { message = "Could not remove the waiting readings. \(error.localizedDescription)" }
    }

    func saveWaiting() async {
        guard !isSaving, let journal else { return }
        isSaving = true
        defer { isSaving = false; refreshPermissions() }
        var attempted: Set<String> = []
        // Read the current queue after every await so readings arriving mid-save are included.
        while var item = journal.state.pending.first(where: { $0.date != nil && !$0.needsOwnershipReview && !attempted.contains($0.id) }) {
            attempted.insert(item.id)
            do {
                if !item.bloodPressureSaved {
                    try await health.savePressure(item)
                    item.bloodPressureSaved = true
                    try journal.update(item)
                }
                if item.needsPulse {
                    try await health.savePulse(item)
                    item.pulseSaved = true
                    try journal.update(item)
                }
                importErrors[item.id] = nil
                if latest?.id == item.id { latestStatus = "Saved to Apple Health" }
            } catch {
                importErrors[item.id] = error.localizedDescription
                if latest?.id == item.id {
                    let confirmedPressure = journal.state.pending.first(where: { $0.id == item.id })?.bloodPressureSaved == true
                    latestStatus = confirmedPressure ? "Blood pressure saved; pulse waiting" : "Waiting to save to Apple Health"
                }
            }
            pending = journal.state.pending
        }
    }

    func retryLatestSave() async {
        guard !isSaving, let latest, let journal else { return }
        guard latest.date != nil else {
            message = "Confirm the measurement time in Waiting to save before retrying."
            return
        }
        do {
            // Put the values back on disk before doing any Health work. Native sync
            // identifiers make a repeat of a real saved record idempotent.
            try journal.retry(latest)
            pending = journal.state.pending
            latestStatus = latest.needsOwnershipReview ? "Review whose reading this is" : "Checking Apple Health save"
            await saveWaiting()
        } catch { message = "Could not queue this reading for another save. \(error.localizedDescription)" }
    }

    private func ensurePairingReview(_ issue: PairingIssue, journal: ImportJournal) throws {
        if journal.state.pairingReview?.active == true,
           journal.state.pairingReview?.deviceIDs.contains(issue.deviceID.uuidString) == true { return }
        try journal.beginPairingReview(deviceID: issue.deviceID.uuidString, at: issue.detectedAt)
    }

    private func recordPairingIssue(_ issue: PairingIssue) {
        guard let journal else { return }
        do {
            try ensurePairingReview(issue, journal: journal)
            recoveryReviewActive = true
        } catch {
            storageError = "Could not protect readings during cuff recovery. \(error.localizedDescription)"
            cuff.stop()
        }
    }

    func finishRecoveryReview() async {
        guard !isSaving, cuff.pairingIssue == nil, let journal else { return }
        do {
            try journal.finishPairingReview()
            recoveryReviewActive = false
            await saveWaiting()
        } catch { message = error.localizedDescription }
    }
}
