import SwiftUI

struct RecoveryReviewCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var cuff: CuffConnection

    var body: some View {
        Card {
            Label("Review after reconnecting", systemImage: "person.crop.circle.badge.questionmark").font(.headline)
            Text("New cuff readings are stored on this iPhone for review because its pairing changed. They may belong to someone else and won't be saved to Apple Health until you confirm them. In Waiting to save, save only your own readings and remove the others.")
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


struct PairingRecoveryView: View {
    @ObservedObject var cuff: CuffConnection
    let canReceive: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var showManualSteps = false

    var body: some View {
        NavigationStack {
            List {
                if let issue = cuff.pairingIssue {
                    Section("Cuff pairing needs repair") {
                        Text(issue.explanation)
                        Text("Keep the other phone's cuff app closed while reconnecting here.")
                        Text("New readings will be stored on this iPhone for review before any Health save. The cuff may send someone else's readings. Save only your own and remove the others. Unsaved readings stay here.")
                    }
                    if !issue.canPairAgain {
                        Section("1. Remove the old pairing") {
                            if cuff.canRemovePairingInApp {
                                Text("iOS can remove the old cuff pairing. Follow its confirmation prompt, then pair the cuff again below.")
                                Button("Remove old pairing") { Task { await cuff.removePairingForRecovery() } }
                                    .disabled(cuff.setupBusy || !canReceive)
                            } else if cuff.canMigrateSavedCuff {
                                Text("First confirm your existing cuff with iOS. This lets Sanguine ask iOS to remove its old pairing.")
                                Button("Confirm existing cuff") { cuff.confirmCuffSetup() }.disabled(!canReceive)
                            } else {
                                Text("Remove the old cuff pairing in iPhone Bluetooth Settings, then return here.")
                            }
                            DisclosureGroup("Bluetooth Settings steps", isExpanded: $showManualSteps) {
                                Text("Open iPhone Settings → Bluetooth. Tap ⓘ beside the A&D cuff, choose Forget This Device, and confirm. Return to Sanguine afterward.")
                                Text("If no entry for the cuff is present, its old pairing is already absent.")
                                Button("The old pairing is removed") { cuff.confirmManualPairingRemoval() }
                                    .disabled(cuff.setupBusy || !canReceive)
                            }
                        }
                    } else {
                        Section("2. Pair the cuff again") {
                            Text("With the cuff off, hold START until Pr appears, then release. Tap Connect cuff below and select your cuff in the iPhone setup prompt. Accept a pairing request if shown.")
                            if !cuff.authorizedCuffs.isEmpty {
                                Text("Already finished iPhone setup? Choose the cuff below to finish its measurement connection; another pairing prompt isn't needed.")
                                ForEach(cuff.authorizedCuffs, id: \.id) { saved in
                                    Button { cuff.connectAuthorizedCuff(id: saved.id) } label: {
                                        VStack(alignment: .leading) {
                                            Text("Connect \(saved.name)")
                                            Text(String(saved.id.uuidString.suffix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
                                        }
                                    }.disabled(cuff.setupBusy || cuff.isActive || !canReceive)
                                }
                            }
                            Button("Set up a cuff with iPhone") { cuff.scan() }
                                .disabled(cuff.setupBusy || cuff.isActive || !canReceive)
                            if !cuff.usesSystemSetup {
                                ForEach(cuff.nearby) { candidate in
                                    Button(candidate.name) { cuff.connect(id: candidate.id) }
                                        .disabled(cuff.isConnecting || !canReceive)
                                }
                                if !cuff.isActive {
                                    Button("Find by name") { cuff.scan(byName: true) }.disabled(!canReceive)
                                }
                            }
                            if cuff.isActive {
                                Button("Stop connection attempt") { cuff.disconnectForNow() }
                            }
                            Text(cuff.status).font(.subheadline)
                            Text(cuff.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        if cuff.usesSystemSetup {
                            Section("If the cuff doesn't appear") {
                                Text("Enter Pr mode again and retry. iOS requires this cuff to be approved in its accessory picker before Sanguine can connect. You can restart iPhone setup, or close and reopen Sanguine.")
                                Button("Restart iPhone setup") { cuff.restartSetup() }.disabled(cuff.setupBusy)
                            }
                        }
                    }
                    if let error = cuff.setupError {
                        Section("Setup couldn't complete") {
                            Text(error).font(.subheadline)
                            if cuff.usesSystemSetup && !issue.canPairAgain {
                                Button("Restart iPhone setup") { cuff.restartSetup() }.disabled(cuff.setupBusy)
                            }
                        }
                    }
                    if cuff.setupBusy {
                        Section {
                            ProgressView(cuff.setupPickerVisible ? "Follow the iPhone prompt…" : "Waiting for iPhone setup…")
                            Button("Cancel cuff setup") { cuff.cancelSetup() }
                        }
                    }
                } else {
                    Section("Connection repaired") {
                        Label("Your cuff is ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("Keep Sanguine open while the cuff sends its stored readings. Sanguine stores them on this iPhone for review. In Waiting to save, save only your own readings and remove the others. Then finish the one-time review to resume automatic saving.")
                        Button("Review readings") { dismiss() }
                    }
                }
            }
            .navigationTitle("Reconnect cuff").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(cuff.setupBusy) } }
            .interactiveDismissDisabled(cuff.setupBusy)
        }
    }
}
