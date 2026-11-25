import SwiftUI

let sanguineTint = Color(red: 0.56, green: 0.16, blue: 0.24)

struct ContentView: View {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var selectedReading: PendingReading?
    @State private var selectingReadings = false
    @State private var selectedIDs: Set<String> = []
    @State private var removalIDs: Set<String> = []
    @State private var confirmRemoval = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("From your cuff to Apple Health.").font(.subheadline).foregroundStyle(.secondary)
                    latestCard
                    if let error = model.storageError {
                        Card {
                            Label("Local storage needs attention", systemImage: "exclamationmark.triangle").font(.headline)
                            Text(error).font(.subheadline)
                            if !model.memoryOnly.isEmpty { Text("\(model.memoryOnly.count) reading(s) held in memory only.").font(.footnote) }
                            Button("Retry local storage") { Task { await model.retryStorage() } }.buttonStyle(.bordered)
                        }
                    }
                    CuffCard(cuff: model.cuff, canReceive: model.canReceive,
                             autoReconnectEnabled: scenePhase == .active && !showSettings && selectedReading == nil && model.message == nil)
                    if model.recoveryReviewActive { RecoveryReviewCard(model: model, cuff: model.cuff) }
                    healthCard
                    if !model.pending.isEmpty { waitingCard }
                    Label("No account. No advertising. No data sent to us.", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: 600).padding(20).frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Sanguine")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }.labelStyle(.iconOnly)
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView(model: model) }
            .sheet(item: $selectedReading) { ReadingReview(model: model, reading: $0) }
            .alert("Sanguine", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button("OK") { model.message = nil }
            } message: { Text(model.message ?? "") }
            .confirmationDialog("Remove \(removalIDs.count) waiting reading(s)?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button("Remove selected readings", role: .destructive) {
                    model.discard(ids: removalIDs)
                    selectedIDs.subtract(removalIDs)
                    removalIDs = []
                }.disabled(model.isSaving)
            } message: {
                Text("These readings will be removed from Waiting to save. Apple Health records and cuff memory will remain. The latest reading may stay visible until another arrives or Sanguine restarts.")
            }
            .onChange(of: model.pending.map(\.id)) { _, ids in
                selectedIDs.formIntersection(ids)
                if ids.isEmpty { selectingReadings = false }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.cuff.setForegroundActive(false) }
                if phase == .active {
                    model.cuff.setForegroundActive(true)
                    model.refreshPermissions()
                    Task { await model.saveWaiting() }
                }
            }
            .task { await model.saveWaiting() }
        }
        .tint(sanguineTint)
    }

    private var latestCard: some View {
        Card {
            Label("LATEST READING", systemImage: "heart.fill")
                .font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(sanguineTint)
            if let item = model.latest {
                PressureValues(measurement: item.measurement)
                Text(item.date?.formatted(date: .abbreviated, time: .shortened) ?? "Measurement time needs confirmation")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let waiting = model.pending.first(where: { $0.id == item.id }),
                   waiting.needsOwnershipReview || waiting.date == nil {
                    Button {
                        selectedReading = waiting
                    } label: {
                        HStack {
                            Label(waiting.needsOwnershipReview ? "Review whose reading this is" : "Confirm measurement time",
                                  systemImage: waiting.needsOwnershipReview ? "person.crop.circle.badge.questionmark" : "clock")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("ReviewLatestReading")
                } else if model.latestStatus == "Saved to Apple Health" {
                    Label(model.latestStatus, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                } else {
                    Text(model.latestStatus).font(.subheadline.weight(.medium))
                }
                if !model.pending.contains(where: { $0.id == item.id }) {
                    Button("Check and retry Health save") { Task { await model.retryLatestSave() } }
                        .font(.subheadline).disabled(model.isSaving || item.date == nil || model.storageError != nil)
                }
                ForEach(item.measurement.warnings, id: \.self) { warning in
                    CuffWarningView(warning: warning).font(.footnote)
                }
                Text("This reading stays visible until another arrives or Sanguine restarts, even after saving or removing it from Waiting to save.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Ready when you are.").font(.title2.weight(.semibold)).padding(.top, 8)
                Text("Connect your cuff, then take a measurement. Readings save to Apple Health with your permission. Any reading that needs review waits for you first.")
                    .foregroundStyle(.secondary).font(.subheadline)
                Text("Apple Health keeps your saved history. Readings awaiting review or transfer stay in protected storage on this iPhone until saved or removed.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var healthCard: some View {
        Card {
            Label("Apple Health", systemImage: "heart.text.clipboard").font(.headline)
            Text(model.pressureAllowed ? "Blood pressure writes are enabled." : "Allow Sanguine to save blood pressure. It won't request access to read your Health data.")
                .font(.subheadline).foregroundStyle(.secondary)
            Toggle("Also save pulse", isOn: $model.includePulse)
            Text("Applies to new readings. Pulse is saved as Heart Rate, when your cuff provides it.")
                .font(.footnote).foregroundStyle(.secondary)
            if model.includePulse && !model.pulseAllowed {
                Text("Pulse write access is not enabled.").font(.footnote).foregroundStyle(.secondary)
            }
            if !model.pressureAllowed || (model.includePulse && !model.pulseAllowed) || model.pending.contains(where: { $0.needsPulse }) {
                Button {
                    Task { await model.requestHealthAccess() }
                } label: {
                    HStack {
                        if model.isRequestingAccess { ProgressView() }
                        Text("Enable Apple Health").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent).disabled(model.isRequestingAccess || !model.healthAvailable)
                Text("If you've already declined, change Sanguine's write permissions in the Health app under your profile → Apps.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var waitingCard: some View {
        Card {
            HStack {
                Label("Waiting to save", systemImage: "tray").font(.headline)
                Spacer()
                Text("\(model.pending.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Button(selectingReadings ? "Done" : "Select") {
                    selectingReadings.toggle()
                    selectedIDs = []
                }.font(.subheadline).disabled(model.isSaving)
            }
            Text("These readings stay in protected storage on this iPhone until all requested Health saves finish or you remove them. Readings marked for review won't save until you confirm them. Tap to review or remove, or use Select to remove several.")
                .font(.footnote).foregroundStyle(.secondary)
            if selectingReadings {
                HStack {
                    Button("Select all") { selectedIDs = Set(model.pending.map(\.id)) }
                    Spacer()
                    Button("Clear selection") { selectedIDs = [] }.disabled(selectedIDs.isEmpty)
                }.font(.subheadline).disabled(model.isSaving)
            }
            ForEach(model.pending) { item in
                Button {
                    if selectingReadings {
                        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) }
                        else { selectedIDs.insert(item.id) }
                    } else { selectedReading = item }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            if selectingReadings {
                                Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(sanguineTint)
                            }
                            Text("\(item.measurement.systolic.formatted(.number.precision(.fractionLength(0)))) / \(item.measurement.diastolic.formatted(.number.precision(.fractionLength(0)))) mmHg")
                                .font(.headline.monospacedDigit())
                            Spacer()
                            if !selectingReadings { Image(systemName: "chevron.right").font(.caption) }
                        }
                        Text(item.date?.formatted(date: .abbreviated, time: .shortened) ?? "Confirm measurement time").font(.footnote)
                        if item.needsOwnershipReview {
                            Label("Review whose reading this is", systemImage: "person.crop.circle.badge.questionmark").font(.footnote)
                        }
                        if let error = model.importErrors[item.id] { Text(error).font(.footnote).foregroundStyle(.secondary) }
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(model.isSaving)
                .accessibilityValue(selectingReadings ? (selectedIDs.contains(item.id) ? "Selected" : "Not selected") : "")
                Divider()
            }
            if selectingReadings {
                Button("Remove selected (\(selectedIDs.count))", role: .destructive) {
                    // Capture only this selection; readings arriving while confirming stay untouched.
                    removalIDs = selectedIDs.intersection(model.pending.map(\.id))
                    confirmRemoval = true
                }.buttonStyle(.bordered).disabled(selectedIDs.isEmpty || model.isSaving)
            }
            Button {
                Task { await model.saveWaiting() }
            } label: {
                HStack {
                    if model.isSaving { ProgressView() }
                    Text(model.isSaving ? "Saving…" : "Retry waiting readings")
                }.frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).disabled(model.isSaving)
        }
    }
}

struct PressureValues: View {
    let measurement: BloodPressureMeasurement
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) { values(size: 48); values(size: 32) }
            Text("Systolic / Diastolic · mmHg").font(.caption).foregroundStyle(.secondary)
            if let pulse = measurement.pulse {
                Label("\(pulse.formatted(.number.precision(.fractionLength(0)))) bpm", systemImage: "waveform.path.ecg")
                    .font(.subheadline.monospacedDigit())
            }
        }.accessibilityElement(children: .combine)
    }
    private func values(size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(measurement.systolic.formatted(.number.precision(.fractionLength(0))))
            Text("/").foregroundStyle(.tertiary)
            Text(measurement.diastolic.formatted(.number.precision(.fractionLength(0))))
        }.font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }
}
