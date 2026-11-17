import XCTest
@testable import Sanguine

@MainActor
final class HomeReconnectTests: XCTestCase {
    func testHomeVisitAttemptsImmediatelyAndRepeatsAfterEachDelay() async {
        var attempts = 0
        var delays = 0
        await HomeReconnectLoop.run(attempt: { attempts += 1 }, wait: {
            delays += 1
            if delays == 3 { throw CancellationError() }
        })
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(delays, 3)
    }

    func testLeavingHomeDuringDelayPreventsAnotherAttempt() async {
        var attempts = 0
        var waiting: CheckedContinuation<Void, Never>?
        let task = Task {
            await HomeReconnectLoop.run(attempt: { attempts += 1 }, wait: {
                await withCheckedContinuation { waiting = $0 }
            })
        }
        while waiting == nil { await Task.yield() }
        task.cancel()
        waiting?.resume()
        await task.value
        XCTAssertEqual(attempts, 1)
    }

    func testAutomaticReconnectDoesNotDiscoverOrRequestPermissionWithoutSavedCuff() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let cuff = CuffConnection(defaults: defaults)
        cuff.beginHomeVisit()
        cuff.reconnectIfIdle()
        XCTAssertFalse(cuff.isActive)
        XCTAssertTrue(cuff.events.isEmpty)
    }
}
