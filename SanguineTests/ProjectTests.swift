import XCTest
@testable import Sanguine

final class ProjectTests: XCTestCase {
    func testApplicationBundleHasBluetoothPurpose() {
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription"))
    }
}
