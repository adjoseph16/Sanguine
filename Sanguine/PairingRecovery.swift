import Foundation
import CoreBluetooth

struct PairingIssue: Codable, Equatable, Identifiable {
    let deviceID: UUID
    let deviceName: String
    let detectedAt: Date
    var oldPairingRemoved: Bool?
    var reportedByCuff: Bool?
    var explanation: String {
        if reportedByCuff == false {
            return "You started repair for this cuff's pairing. The UA-651BLE remembers one phone; pairing it with another phone can replace its previous pairing."
        }
        return "This cuff reported that it no longer recognizes this iPhone's pairing. The UA-651BLE remembers one phone; pairing it with another phone can cause this."
    }
    var canPairAgain: Bool { oldPairingRemoved == true }
    var id: UUID { deviceID }
}

enum CuffCapabilities {
    static func hasSingleReceiverPairing(name: String, model: String? = nil) -> Bool {
        let text = (name + " " + (model ?? "")).uppercased().filter { $0.isLetter || $0.isNumber }
        return text.contains("UA651BLE")
    }

    static func isRemovedPairingError(_ error: Error?) -> Bool {
        var candidate = error as NSError?
        for _ in 0..<4 {
            guard let current = candidate else { return false }
            if current.domain == CBErrorDomain && current.code == CBError.Code.peerRemovedPairingInformation.rawValue { return true }
            candidate = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

struct PairingReview: Codable, Equatable {
    var active: Bool
    var cutoff: Date
    var deviceIDs: Set<String>

    func requiresReview(_ reading: PendingReading) -> Bool {
        if active { return true }
        guard deviceIDs.contains(reading.deviceID) else { return false }
        guard let date = reading.date else { return true }
        return date <= cutoff || date > reading.receivedAt
    }
}
