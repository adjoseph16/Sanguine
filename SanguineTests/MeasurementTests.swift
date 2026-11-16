import XCTest
@testable import Sanguine

final class MeasurementTests: XCTestCase {
    let utc = TimeZone(secondsFromGMT: 0)!
    let full: [UInt8] = [0x1E, 125, 0, 80, 0, 102, 0, 0xEA, 7, 11, 16, 10, 30, 45, 64, 0, 1, 5, 0]

    func testAllOptionalFieldsAndWarnings() throws {
        let value = try BloodPressureDecoder.decode(Data(full), timeZone: utc)
        XCTAssertEqual(value.systolic, 125)
        XCTAssertEqual(value.diastolic, 80)
        XCTAssertEqual(value.pulse, 64)
        XCTAssertEqual(value.userID, 1)
        XCTAssertEqual(value.warnings.count, 2)
        XCTAssertEqual(value.deviceDate, ISO8601DateFormatter().date(from: "2026-11-16T10:30:45Z"))
    }

    func testEveryTruncationOfFullPacketFails() {
        for size in 0..<full.count {
            XCTAssertThrowsError(try BloodPressureDecoder.decode(Data(full.prefix(size))))
        }
    }

    func testMinimalPacket() throws {
        let value = try BloodPressureDecoder.decode(Data([0, 120, 0, 80, 0, 93, 0]))
        XCTAssertNil(value.deviceDate)
        XCTAssertNil(value.pulse)
        XCTAssertNil(value.status)
    }

    func testKilopascalsConvertToMillimetersOfMercury() throws {
        let value = try BloodPressureDecoder.decode(Data([1, 160, 0xF0, 100, 0xF0, 120, 0xF0]))
        XCTAssertEqual(value.systolic, 120.009869, accuracy: 0.0001)
        XCTAssertEqual(value.diastolic, 75.006168, accuracy: 0.0001)
    }

    func testSignedFloatAndSpecialValues() {
        XCTAssertEqual(BloodPressureDecoder.sfloat(0xF07B), 12.3)
        XCTAssertEqual(BloodPressureDecoder.sfloat(0x0FFF), -1)
        XCTAssertEqual(BloodPressureDecoder.sfloat(0x100C), 120)
        for special: UInt16 in [0x07FE, 0x07FF, 0x0800, 0x0801, 0x0802] {
            XCTAssertNil(BloodPressureDecoder.sfloat(special))
        }
    }

    func testUnavailablePressureIsNeverARealReading() {
        XCTAssertThrowsError(try BloodPressureDecoder.decode(Data([0, 0xFF, 7, 80, 0, 93, 0])))
        XCTAssertThrowsError(try BloodPressureDecoder.decode(Data([0, 0, 0, 80, 0, 93, 0])))
    }

    func testUnavailableOptionalFieldsRemainAbsent() throws {
        let value = try BloodPressureDecoder.decode(Data([4, 120, 0, 80, 0, 0xFF, 7, 0xFF, 7]))
        XCTAssertNil(value.meanArterialPressure)
        XCTAssertNil(value.pulse)
    }

    func testUnknownOrImpossibleDateRequiresReview() throws {
        for replacement: [UInt8] in [[0, 0, 11, 16, 10, 30, 45], [0xEA, 7, 2, 30, 10, 30, 45], [0xEA, 7, 11, 16, 24, 0, 0]] {
            var data = full
            data.replaceSubrange(7..<14, with: replacement)
            XCTAssertNil(try BloodPressureDecoder.decode(Data(data)).deviceDate)
        }
    }

    func testReservedFlagsAndTrailingBytesAreRejected() {
        XCTAssertThrowsError(try BloodPressureDecoder.decode(Data([0x20, 120, 0, 80, 0, 93, 0])))
        XCTAssertThrowsError(try BloodPressureDecoder.decode(Data([0, 120, 0, 80, 0, 93, 0, 1])))
    }

    func testClockUsesLocalGregorianLittleEndianDate() {
        let date = ISO8601DateFormatter().date(from: "2026-11-16T10:30:45Z")!
        XCTAssertEqual(Array(BloodPressureDecoder.clockValue(at: date, timeZone: utc)), [0xEA, 7, 11, 16, 10, 30, 45])
    }
}
