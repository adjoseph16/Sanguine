import XCTest
@testable import Sanguine

@MainActor
final class CuffConnectionTests: XCTestCase {
    func testFreshInstallHasNoSavedCuff() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let cuff = CuffConnection(defaults: defaults)
        XCTAssertNil(cuff.rememberedCuff)
        XCTAssertFalse(cuff.hasRememberedCuff)
        XCTAssertTrue(cuff.events.isEmpty)
    }

    func testSavedCuffRestoresItsActualNameAndForgetsBothValues() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let id = UUID()
        defaults.set(id.uuidString, forKey: "cuffID")
        defaults.set("My UA-651BLE", forKey: "cuffName")
        let cuff = CuffConnection(defaults: defaults)
        XCTAssertEqual(cuff.rememberedCuff, SavedCuff(id: id, name: "My UA-651BLE"))
        cuff.forget()
        XCTAssertNil(cuff.rememberedCuff)
        XCTAssertNil(defaults.string(forKey: "cuffID"))
        XCTAssertNil(defaults.string(forKey: "cuffName"))
        XCTAssertFalse(CuffConnection(defaults: defaults).hasRememberedCuff)
    }

    func testExistingSavedIDWorksWithoutInventingAModelName() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let id = UUID()
        defaults.set(id.uuidString, forKey: "cuffID")
        XCTAssertEqual(CuffConnection(defaults: defaults).rememberedCuff, SavedCuff(id: id, name: "Blood pressure cuff"))
    }

    func testInvalidSavedIDIsNotDisplayedAsAPairedCuff() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("invalid", forKey: "cuffID")
        XCTAssertFalse(CuffConnection(defaults: defaults).hasRememberedCuff)
    }
}
