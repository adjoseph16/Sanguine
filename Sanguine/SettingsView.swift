import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Privacy") {
                    Label("No account or manufacturer app", systemImage: "person.crop.circle.badge.checkmark")
                    Label("No ads, analytics, or tracking", systemImage: "network.slash")
                    Label("No Health read permission requested", systemImage: "lock.shield")
                    Text("Readings travel from your cuff to this iPhone over Bluetooth. Sanguine doesn't upload them to us or the cuff manufacturer.")
                }
                Section("Readings on this iPhone") {
                    Text("\(model.pending.count) reading(s) waiting to save")
                    Text("Readings waiting for review or transfer are stored on this iPhone with file protection and excluded from backups. They stay until all requested Health saves finish or you remove them. There is no automatic expiry.")
                    Text("After pairing repair, the queue can include someone else's cuff readings. These wait for your review before any Health save. Save only your own and remove the others. Fresh readings can save automatically again after you finish the recovery review.")
                    Text("When a reading leaves the queue, its stored values are removed. Sanguine keeps identifiers to help prevent duplicates, along with cuff preferences and recovery status.")
                    Text("The latest reading stays in memory for display until another arrives or Sanguine restarts, even after saving or removal.")
                    Text("Remove readings from Waiting to save, individually or in bulk. This leaves Apple Health records and the cuff's own memory unchanged.")
                    Text("Deleting Sanguine removes its local queue and duplicate tracking. Apple Health records and cuff memory remain; reinstalling may import the same readings again.")
                }
                Section("Apple Health") {
                    Text("Sanguine requests permission to save blood pressure and optional pulse. It checks only its own saved records to confirm transfer.")
                    Text("Find your saved history in Apple Health → Heart → Blood Pressure, and pulse in Heart Rate. Health sharing, iCloud sync, and backups follow your iOS settings.")
                }
                SavedCuffSection(cuff: model.cuff)
                Section("About") {
                    Text("Sanguine 1.0")
                    Text("Receives readings from your cuff. Follow the cuff's instruction manual for use and interpretation.")
                    Text("Sync requires Sanguine to be open. The cuff may disconnect after transferring readings. Sanguine quietly waits for its next connection; Stop listening or leaving the app cancels that wait.")
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct SavedCuffSection: View {
    @ObservedObject var cuff: CuffConnection
    @State private var forgetCuff = false

    var body: some View {
        if let saved = cuff.rememberedCuff {
            Section("Cuff") {
                Text(saved.name)
                Button("Forget cuff", role: .destructive) { forgetCuff = true }
                Text("This removes Sanguine's remembered cuff. Waiting readings and any required recovery review remain. If needed, also forget the cuff in iPhone Bluetooth Settings.").font(.footnote)
                NavigationLink("Connection details") { ConnectionDetails(cuff: cuff) }
            }
            .confirmationDialog("Forget the selected cuff?", isPresented: $forgetCuff, titleVisibility: .visible) {
                Button("Forget cuff", role: .destructive) { cuff.forget() }
            }
        }
    }
}

private struct ConnectionDetails: View {
    @ObservedObject var cuff: CuffConnection
    var body: some View {
        List {
            Section { Text("Temporary connection events stay in memory. They contain no blood pressure or pulse values.") }
            Section("Current session") {
                if cuff.events.isEmpty {
                    Text("No connection events yet.").foregroundStyle(.secondary)
                }
                ForEach(Array(cuff.events.enumerated()), id: \.offset) { _, event in Text(event).font(.caption.monospaced()) }
            }
        }.navigationTitle("Connection details")
    }
}
