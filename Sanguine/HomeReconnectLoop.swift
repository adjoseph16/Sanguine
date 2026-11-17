import Foundation

enum HomeReconnectLoop {
    /// SwiftUI owns and cancels this loop when the home screen is no longer active.
    @MainActor
    static func run(attempt: () -> Void,
                    wait: () async throws -> Void = { try await Task.sleep(for: .seconds(30)) }) async {
        while !Task.isCancelled {
            attempt()
            do { try await wait() }
            catch { return }
        }
    }
}
