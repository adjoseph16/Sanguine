import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Privacy") {
                    Label("No account or manufacturer app", systemImage: "person.crop.circle.badge.checkmark")
                    Label("No ads, analytics, or network requests", systemImage: "network.slash")
                    Label("No permission to read your Health data", systemImage: "lock.shield")
                    Text("Pending readings are stored with iPhone file protection and excluded from backups. After saving, Sanguine removes their values and keeps only import fingerprints to prevent duplicates.")
                    Text("Apple Health manages your saved readings. Its sharing, iCloud sync, and backup settings are controlled by you in iOS.")
                }
                Section("Your data") {
                    Text("\(model.pending.count) reading(s) waiting to save")
                    Text("There is no permanent reading history in Sanguine. Find your saved measurements in Apple Health → Heart → Blood Pressure, and pulse in Heart Rate.")
                    Text("Deleting Sanguine removes its local queue and duplicate tracking. Apple Health records remain; replaying cuff memory after reinstalling may import duplicates.")
                }
                SavedCuffSection(cuff: model.cuff)
                Section("About") {
                    Text("Sanguine 0.1")
                    Text("Receives readings from your cuff. Follow the cuff's instruction manual for use and interpretation.")
                    Text("Sync requires Sanguine to be open. Bluetooth may disconnect when the cuff sleeps or the app leaves the foreground.")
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
                Text("This removes Sanguine's remembered cuff. If needed, also forget it in iPhone Bluetooth Settings.").font(.footnote)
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
