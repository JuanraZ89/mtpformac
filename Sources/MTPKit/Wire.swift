import Foundation

/// Operation codes this app uses. Raw values are from the PTP and MTP specifications, and Android's extensions.
enum Operation: UInt16 {
    case getDeviceInfo = 0x1001, openSession = 0x1002, closeSession = 0x1003
    case getStorageIDs = 0x1004, getStorageInfo = 0x1005
    case getObjectHandles = 0x1007, getObjectInfo = 0x1008, getObject = 0x1009, getThumb = 0x100A
    case deleteObject = 0x100B, sendObjectInfo = 0x100C, sendObject = 0x100D
    case getDevicePropValue = 0x1015
    case moveObject = 0x1019, getPartialObject = 0x101B
    case getObjectPropValue = 0x9803, setObjectPropValue = 0x9804, getObjectPropList = 0x9805, sendObjectPropList = 0x9808
    case getPartialObject64 = 0x95C1
}

enum ResponseCode {
    static let ok: UInt16 = 0x2001
    static let operationNotSupported: UInt16 = 0x2005
    static let deviceBusy: UInt16 = 0x2019
    static let sessionAlreadyOpen: UInt16 = 0x201E
}

enum ObjectProperty {
    static let storage: UInt16 = 0xDC01, format: UInt16 = 0xDC02, size: UInt16 = 0xDC04, fileName: UInt16 = 0xDC07
    static let created: UInt16 = 0xDC08, modified: UInt16 = 0xDC09
}

enum DeviceProperty {
    static let battery: UInt16 = 0x5001, friendlyName: UInt16 = 0xD402
}

enum ObjectFormat {
    static let undefined: UInt16 = 0x3000, folder: UInt16 = 0x3001

    private static let byExtension: [String: UInt16] = [
        "txt": 0x3004, "html": 0x3005, "htm": 0x3005, "wav": 0x3008, "mp3": 0x3009, "avi": 0x300A, "mpg": 0x300B, "mpeg": 0x300B,
        "jpg": 0x3801, "jpeg": 0x3801, "bmp": 0x3804, "gif": 0x3807, "png": 0x380B, "tif": 0x380D, "tiff": 0x380D,
        "ogg": 0xB902, "aac": 0xB903, "flac": 0xB906, "wma": 0xB901, "m4a": 0xB982, "mp4": 0xB982, "3gp": 0xB984, "wmv": 0xB981,
    ]

    static func forFile(named name: String) -> UInt16 {
        byExtension[(name as NSString).pathExtension.lowercased()] ?? undefined
    }
}

enum WireError: Error { case truncated, unknownType(UInt16) }

/// Reads MTP's little-endian datasets.
struct WireReader {
    private let data: Data
    private(set) var offset = 0

    init(_ data: Data) { self.data = data }

    var remaining: Int { data.count - offset }

    mutating func integer<T: FixedWidthInteger>(_: T.Type = T.self) throws -> T {
        let size = MemoryLayout<T>.size
        guard remaining >= size else { throw WireError.truncated }
        defer { offset += size }
        return data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, remaining >= count else { throw WireError.truncated }
        offset += count
    }

    /// A length byte that counts UTF-16 units including the final zero, then the units.
    mutating func string() throws -> String {
        let count = Int(try integer(UInt8.self))
        var units: [UInt16] = []
        units.reserveCapacity(count)
        for _ in 0..<count { units.append(try integer()) }
        if units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }

    mutating func array<T: FixedWidthInteger>(of _: T.Type = T.self) throws -> [T] {
        let count = Int(try integer(UInt32.self))
        guard remaining / MemoryLayout<T>.size >= count else { throw WireError.truncated }
        return try (0..<count).map { _ in try integer() }
    }

    enum Value { case number(UInt64), text(String), other }

    mutating func value(ofType type: UInt16) throws -> Value {
        switch type {
        case 0x0001, 0x0002: return .number(UInt64(try integer(UInt8.self)))
        case 0x0003, 0x0004: return .number(UInt64(try integer(UInt16.self)))
        case 0x0005, 0x0006: return .number(UInt64(try integer(UInt32.self)))
        case 0x0007, 0x0008: return .number(try integer(UInt64.self))
        case 0x0009, 0x000A: try skip(16); return .other
        case 0x4001...0x400A:
            let sizes = [1, 1, 2, 2, 4, 4, 8, 8, 16, 16]
            try skip(Int(try integer(UInt32.self)) * sizes[Int(type - 0x4001)])
            return .other
        case 0xFFFF: return .text(try string())
        default: throw WireError.unknownType(type)
        }
    }
}

struct WireWriter {
    private(set) var data = Data()

    mutating func integer<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    mutating func string(_ text: String) {
        guard !text.isEmpty else { return integer(UInt8(0)) }
        let units = Array(text.utf16.prefix(254)) + [0]
        integer(UInt8(units.count))
        units.forEach { integer($0) }
    }

    mutating func array<T: FixedWidthInteger>(_ values: [T]) {
        integer(UInt32(values.count))
        values.forEach { integer($0) }
    }
}

/// MTP dates look like 20261223T213000, sometimes with tenths and a time zone. Without a zone they are the device's local time.
enum WireDate {
    static func parse(_ text: String) -> Date? {
        let digits = Array(text.utf8)
        guard digits.count >= 15, digits[8] == UInt8(ascii: "T") else { return nil }
        func number(_ range: Range<Int>) -> Int? { Int(String(decoding: digits[range], as: UTF8.self)) }
        guard let year = number(0..<4), let month = number(4..<6), let day = number(6..<8),
              let hour = number(9..<11), let minute = number(11..<13), let second = number(13..<15),
              year > 1970, (1...12).contains(month), (1...31).contains(day) else { return nil }
        var parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        if text.hasSuffix("Z") { parts.timeZone = TimeZone(identifier: "UTC") }
        return Calendar(identifier: .gregorian).date(from: parts)
    }

    static func format(_ date: Date) -> String {
        let p = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02d", p.year!, p.month!, p.day!, p.hour!, p.minute!, p.second!)
    }
}
