import SwiftUI

struct ReadingReview: View {
    @ObservedObject var model: AppModel
    let reading: PendingReading
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var confirmRemoval = false

    init(model: AppModel, reading: PendingReading) {
        self.model = model
        self.reading = reading
        _date = State(initialValue: min(reading.date ?? reading.receivedAt, .now))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { PressureValues(measurement: reading.measurement) }
                if reading.needsOwnershipReview {
                    Section("Is this your reading?") {
                        Text("The cuff's pairing changed. It may send stored readings taken by someone else. Only save this reading if you know it is yours, and check when it was measured. Otherwise, remove it.")
                    }
                }
                Section("Measurement time") {
                    if reading.bloodPressureSaved {
                        Text("Blood pressure is already saved. Its time cannot be changed here.")
                    } else {
                        Text("Check the time on this reading. The cuff may send earlier stored measurements, so the time received isn't always the time measured.")
                        DatePicker("Measured", selection: $date, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
                        Button(reading.needsOwnershipReview ? "Save this reading to my Apple Health" : "Confirm time and save") {
                            Task { await model.confirmDate(id: reading.id, date: date); dismiss() }
                        }.disabled(model.isSaving)
                    }
                    Text("Received \(reading.receivedAt.formatted(date: .abbreviated, time: .shortened))").font(.footnote)
                }
                if !reading.measurement.warnings.isEmpty {
                    Section("Reported by cuff") {
                        ForEach(reading.measurement.warnings, id: \.self) { CuffWarningView(warning: $0) }
                    }
                }
                Section {
                    Button("Remove waiting reading", role: .destructive) { confirmRemoval = true }.disabled(model.isSaving)
                } footer: { Text("Removing an item here doesn't delete anything already saved to Apple Health.") }
            }
            .navigationTitle("Waiting reading").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Remove this waiting reading?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button("Remove reading", role: .destructive) { model.discard(id: reading.id); dismiss() }
            } message: { Text("Unsaved data for this reading will be removed from Sanguine. Existing Health records will remain.") }
        }
    }
}
