import SwiftUI

struct RecoveryReviewCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var cuff: CuffConnection

    var body: some View {
        Card {
            Label("Review after reconnecting", systemImage: "person.crop.circle.badge.questionmark").font(.headline)
            Text("New cuff readings are held for review because its pairing changed. Stored readings may belong to someone else. In Waiting to save, save only your own readings and remove the others.")
                .font(.subheadline)
            Text("Keep Sanguine open until the cuff finishes sending its stored readings. After this one-time review, automatic saving resumes. Older or undated readings arriving later will still need review.")
                .font(.footnote).foregroundStyle(.secondary)
            if cuff.pairingIssue != nil {
                Text("Repair the cuff connection first.").font(.footnote)
            } else {
                Text("\(model.ownershipReviewCount) reading(s) still need your review.").font(.footnote)
            }
            Button("Finish review and resume automatic saving") {
                Task { await model.finishRecoveryReview() }
            }
            .buttonStyle(.bordered)
            .disabled(model.isSaving || cuff.pairingIssue != nil || model.ownershipReviewCount > 0 || !model.canReceive)
        }
    }
}
