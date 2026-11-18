import XCTest

final class SanguineUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testLaunchAndPrivacySettings() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.navigationBars["Sanguine"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Ready when you are."].exists)
        XCTAssertEqual(app.alerts.count, 0)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Sanguine home"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["No ads, analytics, or network requests"].exists)
        XCTAssertTrue(app.staticTexts["No permission to read your Health data"].exists)
        app.swipeUp()
        XCTAssertFalse(app.buttons["Forget cuff"].exists)
        XCTAssertFalse(app.staticTexts["A&D Medical UA-651BLE"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Sanguine"].exists)
    }

    func testPairingHelpAndOptionalPulsePreference() {
        let app = XCUIApplication()
        app.launch()
        let help = app.buttons["Pairing help"]
        for _ in 0..<3 where !help.isHittable { app.swipeUp() }
        help.tap()
        XCTAssertTrue(app.navigationBars["Connect your cuff"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1. Tap Connect a cuff in Sanguine and allow Bluetooth access."].exists)
        app.buttons["Done"].tap()
        let pulse = app.switches["Also save pulse"]
        for _ in 0..<3 where !pulse.isHittable { app.swipeUp() }
        if pulse.value as? String == "1" { pulse.tap() }
        XCTAssertEqual(pulse.value as? String, "0")
        pulse.tap()
        XCTAssertEqual(pulse.value as? String, "1")
        app.terminate()
        app.launch()
        for _ in 0..<3 where !pulse.isHittable { app.swipeUp() }
        XCTAssertEqual(pulse.value as? String, "1")
        pulse.tap()
        XCTAssertEqual(pulse.value as? String, "0")
    }
}
