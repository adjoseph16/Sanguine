import Foundation

/// Remembers selection across authorization changes and picker dismissal. Tests
/// feed the same value snapshots as the native adapter without faking AS objects.
struct CuffPickerHandoff {
    private(set) var requestID: UUID?
    private(set) var isVisible = false
    private(set) var didDismiss = false
    private(set) var error: String?
    private var migrationID: UUID?
    private var candidates: Set<UUID> = []
    private var initiallyAuthorized: Set<UUID> = []

    mutating func begin(migrating id: UUID?, authorized: [SavedCuff]) -> UUID {
        self = CuffPickerHandoff()
        let request = UUID()
        requestID = request
        migrationID = id
        initiallyAuthorized = Set(authorized.map(\.id))
        return request
    }

    mutating func presented() { if requestID != nil { isVisible = true } }
    mutating func added(id: UUID) { if requestID != nil { candidates.insert(id) } }
    mutating func failed(_ message: String) { if requestID != nil { error = message } }
    mutating func dismissed() { isVisible = false; didDismiss = true }
    mutating func cancel() { self = CuffPickerHandoff() }

    var hasPendingSelection: Bool { !candidates.isEmpty || migrationID != nil }
    func acceptsCompletion(for id: UUID) -> Bool { requestID == id }

    mutating func takeSelection(authorized: [SavedCuff]) -> SavedCuff? {
        guard requestID != nil, didDismiss, error == nil else { return nil }
        // A snapshot may include the new authorization before accessoryAdded.
        // Use only an explicit candidate, migration target or newly authorized ID.
        let targetIDs = candidates.union(migrationID.map { [$0] } ?? [])
            .union(Set(authorized.map(\.id)).subtracting(initiallyAuthorized))
        let matches = authorized.filter { targetIDs.contains($0.id) }
        guard matches.count == 1, let selected = matches.first else { return nil }
        cancel()
        return selected
    }
}
