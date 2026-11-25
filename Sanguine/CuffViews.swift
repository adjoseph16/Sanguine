import SwiftUI

struct CuffCard: View {
    @ObservedObject var cuff: CuffConnection
    let canReceive: Bool
    let autoReconnectEnabled: Bool
    private enum Sheet: String, Identifiable { case help, repair; var id: String { rawValue } }
    @State private var sheet: Sheet?

    private var shouldReconnect: Bool {
        autoReconnectEnabled && canReceive && sheet == nil && !cuff.setupBusy && !cuff.isActive
            && (cuff.pairingIssue == nil || cuff.canReconnectAfterRepair)
            && (!cuff.usesSystemSetup || cuff.setupActivated)
    }

    var body: some View {
        Card {
            HStack {
                Label("Your cuff", systemImage: "antenna.radiowaves.left.and.right").font(.headline)
                Spacer()
                if cuff.isScanning || cuff.isConnecting || cuff.setupBusy { ProgressView() }
                if cuff.isReady { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            Text(cuff.status).font(.subheadline.weight(.semibold))
            Text(cuff.detail).font(.subheadline).foregroundStyle(.secondary)
            if cuff.isReady {
                Text(cuff.clockStatus).font(.footnote).foregroundStyle(.secondary)
                if let battery = cuff.battery { Label("Cuff battery \(battery)%", systemImage: "battery.75percent").font(.footnote) }
            }
            if cuff.setupBusy {
                Button("Cancel cuff setup") { cuff.cancelSetup() }.buttonStyle(.bordered)
            } else if cuff.isActive {
                Button(cuff.isScanning ? "Stop looking" : (cuff.isWaitingForNextReading ? "Stop listening" : "Disconnect")) { cuff.disconnectForNow() }.buttonStyle(.bordered)
            } else if let issue = cuff.pairingIssue {
                if cuff.canReconnectAfterRepair {
                    Button("Reconnect cuff") { cuff.reconnect() }.buttonStyle(.borderedProminent).disabled(!canReceive)
                }
                Button(issue.canPairAgain ? "Finish cuff connection" : "Repair cuff connection") { sheet = .repair }
                    .buttonStyle(.bordered).disabled(!canReceive)
            } else if cuff.needsSetupConfirmation {
                Button("Confirm cuff setup") { cuff.confirmCuffSetup() }.buttonStyle(.borderedProminent).disabled(!canReceive)
                Text("Your saved cuff needs a one-time iOS confirmation before reconnecting.").font(.footnote).foregroundStyle(.secondary)
            } else {
                if cuff.hasRememberedCuff {
                    Button("Reconnect cuff") { cuff.reconnect() }.buttonStyle(.borderedProminent).disabled(!canReceive)
                }
                Button(cuff.hasRememberedCuff ? "Scan for a cuff" : "Connect a cuff") { cuff.scan() }
                    .buttonStyle(.bordered).disabled(!canReceive)
                if !cuff.usesSystemSetup {
                    Button("Find by name") { cuff.scan(byName: true) }.font(.footnote).disabled(!canReceive)
                }
            }
            ForEach(cuff.nearby) { candidate in
                Button { cuff.connect(id: candidate.id) } label: {
                    HStack {
                        Text(candidate.name)
                        Spacer()
                        Text(String(candidate.id.uuidString.suffix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.bordered).disabled(!canReceive || cuff.isConnecting || cuff.isReady || cuff.setupBusy)
            }
            if let error = cuff.setupError {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                if cuff.usesSystemSetup { Button("Restart iPhone setup") { cuff.restartSetup() }.font(.footnote) }
            }
            Button("Pairing help") { sheet = .help }.font(.footnote).disabled(cuff.setupBusy)
            Text("A&D Medical UA-651BLE · Keep this app open to sync.").font(.footnote).foregroundStyle(.secondary)
        }
        .sheet(item: $sheet) { choice in
            switch choice {
            case .help: PairingHelp(cuff: cuff)
            case .repair: PairingRecoveryView(cuff: cuff, canReceive: canReceive)
            }
        }
        .onChange(of: cuff.pairingIssue, initial: true) { _, issue in
            // Once removal is complete, let a saved iOS authorization reconnect
            // on home instead of reopening the repair sheet on every launch.
            if let issue, !issue.canPairAgain { sheet = .repair }
        }
        .onChange(of: autoReconnectEnabled, initial: true) { _, enabled in
            if enabled && sheet == nil { cuff.beginHomeVisit() }
        }
        .onChange(of: sheet) { _, choice in
            if choice == nil && autoReconnectEnabled { cuff.beginHomeVisit() }
        }
        .task(id: shouldReconnect) {
            guard shouldReconnect else { return }
            await HomeReconnectLoop.run { cuff.reconnectIfIdle() }
        }
    }
}

struct PairingHelp: View {
    @ObservedObject var cuff: CuffConnection
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRepair = false
    var body: some View {
        NavigationStack {
            List {
                Section("Pair your UA-651BLE") {
                    Text("1. Tap Connect a cuff in Sanguine and allow Bluetooth access.")
                    Text("2. With the cuff off, hold its START button until Pr appears, then release. Its pairing window lasts about one minute.")
                    Text("3. Select your cuff in Sanguine. Accept the iPhone pairing request if one appears. The cuff shows End when pairing completes.")
                }
                Section("Take a reading") {
                    Text("Use the cuff according to its instruction manual. When Sanguine says Ready, press START on the physical cuff. Keep the app open until the reading arrives.")
                    Text("Import only your own readings into your Apple Health account. The cuff can also send earlier stored readings. After repairing a replaced pairing, Sanguine holds new readings on this iPhone for you to review first.")
                }
                Section("If the cuff doesn't appear") {
                    Text("Enter pairing mode again and retry. Close any other cuff app that may be using the connection. On the phone that used the cuff last, close its cuff app too.")
                    Text("If pairing fails or the cuff displays Err 10, the manufacturer recommends removing and reinserting its batteries and trying again.")
                    Text("If iOS remembers an old pairing that no longer works, forget the cuff in iPhone Bluetooth Settings, then pair again here.")
                }
                Section("Another phone used this cuff") {
                    Text("The UA-651BLE remembers one paired phone. Pairing it with another phone can replace its previous pairing. Sanguine will guide you through repair when the cuff reports this problem.")
                    if cuff.pairingIssue == nil, let saved = cuff.rememberedCuff,
                       CuffCapabilities.hasSingleReceiverPairing(name: saved.name, model: saved.model) {
                        Text("If another phone replaced the pairing but Sanguine only shows a timeout, you can start the same repair here.")
                        Button("Repair a replaced pairing") { confirmRepair = true }
                    }
                }
                if cuff.usesSystemSetup {
                    Section("If iPhone setup won't complete") {
                        Text("Enter Pr mode again and retry. For a replaced pairing, start repair above; you can remove the old pairing in Bluetooth Settings if in-app removal fails. This iOS version still requires the iPhone accessory picker when reconnecting.")
                        Button("Restart iPhone setup") { cuff.restartSetup(); dismiss() }.disabled(cuff.setupBusy)
                    }
                }
            }
            .navigationTitle("Connect your cuff").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Repair this cuff's pairing?", isPresented: $confirmRepair, titleVisibility: .visible) {
                Button("Start repair") { cuff.startGuidedPairingRepair() }
            } message: {
                Text("Use this when another phone replaced the pairing or iOS reported it was removed. After reconnecting, new readings will be stored on this iPhone for your review. They stay until saved or removed.")
            }
        }
    }
}
