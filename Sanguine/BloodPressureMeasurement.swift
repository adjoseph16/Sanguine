import Foundation

struct BloodPressureMeasurement: Codable, Equatable {
    static let irregularPulseWarning = "Cuff reported an irregular pulse"
    let systolic: Double
    let diastolic: Double
    let meanArterialPressure: Double?
    let pulse: Double?
    let deviceDate: Date?
    let userID: UInt8?
    let status: UInt16?

    var warnings: [String] {
        guard let status else { return [] }
        var result: [String] = []
        if status & 1 != 0 { result.append("Cuff reported movement") }
        if status & 2 != 0 { result.append("Cuff reported a loose fit") }
        if status & 4 != 0 { result.append(Self.irregularPulseWarning) }
        if status & 0x18 != 0 { result.append("Cuff reported pulse outside its range") }
        if status & 0x20 != 0 { result.append("Cuff reported an improper measurement position") }
        return result
    }
}

enum MeasurementError: LocalizedError, Equatable {
    case truncated, unsupportedFlags, unavailablePressure, invalidPressure, unexpectedBytes

    var errorDescription: String? {
        switch self {
        case .truncated: return "The cuff sent an incomplete reading. Please reconnect and try again."
        case .unsupportedFlags: return "The cuff sent an unsupported measurement format."
        case .unavailablePressure: return "The cuff reported an unavailable blood pressure value. This was not saved."
        case .invalidPressure: return "The cuff sent an invalid blood pressure value. This was not saved."
        case .unexpectedBytes: return "The cuff sent an unexpected measurement length. This was not saved."
        }
    }
}

enum BloodPressureDecoder {
    static func decode(_ data: Data, timeZone: TimeZone = .current) throws -> BloodPressureMeasurement {
        var bytes = ByteReader(bytes: Array(data))
        let flags = try bytes.byte()
        guard flags & 0xE0 == 0 else { throw MeasurementError.unsupportedFlags }
        let multiplier = flags & 1 == 0 ? 1.0 : 7.5006168270417
        guard let systolic = sfloat(try bytes.word()), let diastolic = sfloat(try bytes.word()) else {
            throw MeasurementError.unavailablePressure
        }
        guard systolic > 0, diastolic > 0 else { throw MeasurementError.invalidPressure }
        let map = sfloat(try bytes.word()).map { $0 * multiplier }
        var date: Date?
        if flags & 2 != 0 {
            let year = Int(try bytes.word())
            let month = Int(try bytes.byte())
            let day = Int(try bytes.byte())
            let hour = Int(try bytes.byte())
            let minute = Int(try bytes.byte())
            let second = Int(try bytes.byte())
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
            if (1582...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
               (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second),
               let candidate = calendar.date(from: parts),
               calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: candidate) == parts {
                date = candidate
            }
        }
        let pulse = flags & 4 != 0 ? sfloat(try bytes.word()).flatMap { $0 > 0 ? $0 : nil } : nil
        let user = flags & 8 != 0 ? try bytes.byte() : nil
        let status = flags & 16 != 0 ? try bytes.word() : nil
        guard bytes.isAtEnd else { throw MeasurementError.unexpectedBytes }
        return BloodPressureMeasurement(systolic: systolic * multiplier, diastolic: diastolic * multiplier,
                                        meanArterialPressure: map, pulse: pulse, deviceDate: date,
                                        userID: user, status: status)
    }

    // IEEE 11073: signed 12-bit mantissa and signed 4-bit decimal exponent.
    static func sfloat(_ raw: UInt16) -> Double? {
        let bits = Int(raw & 0x0FFF)
        guard ![0x07FE, 0x07FF, 0x0800, 0x0801, 0x0802].contains(bits) else { return nil }
        let mantissa = bits >= 0x0800 ? bits - 0x1000 : bits
        let exponentBits = Int(raw >> 12)
        let exponent = exponentBits >= 8 ? exponentBits - 16 : exponentBits
        return Double(mantissa) * pow(10, Double(exponent))
    }

    static func clockValue(at date: Date, timeZone: TimeZone = .current) -> Data {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = parts.year ?? 2000
        return Data([UInt8(year & 255), UInt8(year >> 8), UInt8(parts.month ?? 1), UInt8(parts.day ?? 1),
                     UInt8(parts.hour ?? 0), UInt8(parts.minute ?? 0), UInt8(parts.second ?? 0)])
    }
}

private struct ByteReader {
    let bytes: [UInt8]
    var index = 0
    var isAtEnd: Bool { index == bytes.count }

    mutating func byte() throws -> UInt8 {
        guard index < bytes.count else { throw MeasurementError.truncated }
        defer { index += 1 }
        return bytes[index]
    }

    mutating func word() throws -> UInt16 {
        let low = try byte()
        return UInt16(low) | UInt16(try byte()) << 8
    }
}
