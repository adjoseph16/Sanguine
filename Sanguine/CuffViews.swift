import SwiftUI

struct CuffCard: View {
    @ObservedObject var cuff: CuffConnection
    let canReceive: Bool
    let autoReconnectEnabled: Bool
    @State private var showPairing = false
    var body: some View {
        Card {
            HStack {
                Label("Your cuff", systemImage: "antenna.radiowaves.left.and.right").font(.headline)
                Spacer()
                if cuff.isScanning || cuff.isConnecting { ProgressView() }
                if cuff.isReady { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            Text(cuff.status).font(.subheadline.weight(.semibold))
            Text(cuff.detail).font(.subheadline).foregroundStyle(.secondary)
            if cuff.isReady {
                Text(cuff.clockStatus).font(.footnote).foregroundStyle(.secondary)
                if let battery = cuff.battery { Label("Cuff battery \(battery)%", systemImage: "battery.75percent").font(.footnote) }
            }
            ForEach(cuff.nearby) { candidate in
                Button { cuff.connect(id: candidate.id) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(candidate.name)
                            Text(String(candidate.id.uuidString.suffix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus.circle")
                    }
                }.buttonStyle(.bordered).disabled(!canReceive || cuff.isConnecting || cuff.isReady)
            }
            if cuff.isActive {
                Button(cuff.isScanning ? "Stop looking" : "Disconnect") { cuff.disconnectForNow() }.buttonStyle(.bordered)
            } else {
                if cuff.hasRememberedCuff {
                    Button("Reconnect cuff") { cuff.reconnect() }.buttonStyle(.borderedProminent).disabled(!canReceive)
                }
                Button(cuff.hasRememberedCuff ? "Scan for a cuff" : "Connect a cuff") { cuff.scan() }
                    .buttonStyle(.bordered).disabled(!canReceive)
                Button("Find by name") { cuff.scan(byName: true) }.font(.footnote).disabled(!canReceive)
            }
            Button("Pairing help") { showPairing = true }.font(.footnote)
            Text("A&D Medical UA-651BLE · Keep this app open to sync.").font(.footnote).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showPairing) { PairingHelp() }
        .task(id: autoReconnectEnabled && canReceive && !showPairing) {
            guard autoReconnectEnabled, canReceive, !showPairing else { return }
            cuff.beginHomeVisit()
            await HomeReconnectLoop.run { cuff.reconnectIfIdle() }
        }
    }
}

struct PairingHelp: View {
    @Environment(\.dismiss) private var dismiss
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
                    Text("Use this cuff only for your own readings when importing to your Apple Health account.")
                }
                Section("If the cuff doesn't appear") {
                    Text("Try Find by name after entering pairing mode again. Close any other cuff app that may be using the connection.")
                    Text("If pairing fails or the cuff displays Err 10, the manufacturer recommends removing and reinserting its batteries and trying again.")
                    Text("If iOS remembers an old pairing that no longer works, forget the cuff in iPhone Bluetooth Settings, then pair again here.")
                }
            }
            .navigationTitle("Connect your cuff").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
