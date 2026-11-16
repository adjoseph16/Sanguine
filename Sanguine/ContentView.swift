import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Sanguine", systemImage: "heart.fill", description: Text("Your cuff. Your iPhone. Your health."))
                .navigationTitle("Sanguine")
        }
        .tint(.red)
    }
}
