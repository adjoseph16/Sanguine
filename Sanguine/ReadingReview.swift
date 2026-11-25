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
                        Text("This reading is stored on this iPhone for review. Sanguine won't save it to Apple Health until you confirm it. The cuff may have sent someone else's stored reading after its pairing changed. Only save it if you know it is yours, and check when it was measured. Otherwise, remove it.")
                    }
                }
                Section("Measurement time") {
                    if reading.bloodPressureSaved {
                        Text("Blood pressure is already saved. Its time cannot be changed here.")
                    } else {
                        Text("Check the time on this reading. The cuff may send earlier stored measurements, so the time received isn't always the time measured.")
                        DatePicker("Measured", selection: $date, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
                        Button {
                            Task { await model.confirmDate(id: reading.id, date: date); dismiss() }
                        } label: {
                            Label(reading.needsOwnershipReview ? "Yes, save to my Apple Health" : "Confirm time and save",
                                  systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(sanguineTint)
                        .accessibilityIdentifier("SaveReviewedReading")
                        .disabled(model.isSaving)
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
                } footer: { Text("Removing this reading clears it from Waiting to save. Apple Health records and cuff memory remain. The latest reading may stay visible until another arrives or Sanguine restarts.") }
            }
            .navigationTitle("Waiting reading").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Remove this waiting reading?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button("Remove reading", role: .destructive) { model.discard(id: reading.id); dismiss() }
            } message: { Text("This reading will be removed from Waiting to save. Apple Health records and cuff memory will remain. The latest reading may stay visible until another arrives or Sanguine restarts.") }
        }
    }
}
