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
        let target: UUID
        if !candidates.isEmpty {
            // An explicit selection takes precedence over unrelated snapshot
            // changes. Wait for that selection rather than falling back while
            // its authorization is still pending; multiple candidates are ambiguous.
            guard candidates.count == 1, let candidate = candidates.first else { return nil }
            target = candidate
        } else if let migrationID {
            target = migrationID
        } else {
            // A new authorization may arrive without an accessoryAdded event,
            // including after dismissal. Existing authorizations aren't selections.
            let addedIDs = Set(authorized.map(\.id)).subtracting(initiallyAuthorized)
            guard addedIDs.count == 1, let added = addedIDs.first else { return nil }
            target = added
        }
        guard let selected = authorized.first(where: { $0.id == target }) else { return nil }
        cancel()
        return selected
    }
}
