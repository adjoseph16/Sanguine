import SwiftUI

struct CuffWarningView: View {
    let warning: String
    @State private var showIrregularPulseHelp = false

    var body: some View {
        if warning == BloodPressureMeasurement.irregularPulseWarning {
            Button {
                showIrregularPulseHelp = true
            } label: {
                Label {
                    Text(warning).underline()
                } icon: {
                    Image(systemName: "info.circle")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.blue)
            .accessibilityHint("Explains the cuff's irregular pulse indicator")
            .alert("About an irregular pulse", isPresented: $showIrregularPulseHelp) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("""
                The cuff detected uneven timing between pulse beats during this measurement.

                • Sanguine displays the cuff's flag; it does not diagnose a heart rhythm condition.
                • Movement, shaking, or shivering can also trigger the indicator.
                • One occurrence does not establish a heart condition.
                • Sit quietly and remain still for future readings.
                • If it appears frequently, contact your physician—even if you feel well.

                Source: A&D UA-651BLE instruction manual, pages E-7 and E-20.
                """)
            }
        } else {
            Label(warning, systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    CuffWarningView(warning: BloodPressureMeasurement.irregularPulseWarning)
        .padding()
}
