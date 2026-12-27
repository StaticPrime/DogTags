import Foundation

extension MySQLColumn {
    /// How a column's values are read.
    enum Kind: Hashable, Sendable {
        case text, number, truth
        /// A number with zeros in front, which are part of it to the people who gave it: "00042".
        case zeroFilled
        case float, double
        case moment, time, year
        /// Not text: pictures, files, shapes on a map, more than one bit. The column's left out.
        case other
    }

    static func kind(_ type: WireType, characterSet: UInt16, length: UInt32, isZeroFilled: Bool, typeName: String?) -> Kind {
        switch type {
        case .tiny: isZeroFilled ? .zeroFilled : length == 1 ? .truth : .number
        case .short, .long, .int24, .longLong, .decimal, .newDecimal: isZeroFilled ? .zeroFilled : .number
        case .float: .float
        case .double: .double
        case .bit: length == 1 ? .truth : .other
        case .date, .newDate, .dateTime, .timestamp: .moment
        case .time: .time
        case .year: .year
        // Its character set is said to be binary, as numbers' are, but it's always text.
        case .json, .null: .text
        case .varchar, .varString, .string, .enumeration, .set, .tinyBlob, .mediumBlob, .longBlob, .blob:
            // The character set says it, not the flag called "binary", which text that's compared letter for letter has as well.
            characterSet != binary || textTypes.contains(typeName?.lowercased() ?? "") ? .text : .other
        case .geometry, .vector: .other
        }
    }

    /// MariaDB's own types that come as text.
    private static let textTypes: Set = ["uuid", "inet4", "inet6"]

    // MARK: Out of a row

    /// A value of a row that comes as text, with FLOATs already rounded by the server. Nil for nothing, and for a column that's left out.
    func text(from reader: inout MySQLReader) throws(MySQLProtocolError) -> String? {
        switch kind {
        case .other:
            _ = try reader.passString()
            return nil
        case .truth where type == .bit: return Self.bit(try reader.string())
        default: return try reader.text()
        }
    }

    /// A value of a row that comes as bytes, as the text the server would have made of it, but with FLOATs whole. The row says elsewhere
    /// which values are missing.
    func text(fromBinary reader: inout MySQLReader) throws(MySQLProtocolError) -> String? {
        switch type {
        case .tiny: return whole(try reader.integer(1), bits: 8)
        case .short, .year: return whole(try reader.integer(2), bits: 16)
        case .long, .int24: return whole(try reader.integer(4), bits: 32)
        case .longLong: return whole(try reader.integer(8), bits: 64)
        case .float: return Float(bitPattern: UInt32(try reader.integer(4))).description
        case .double: return Double(bitPattern: try reader.integer(8)).description
        case .date, .newDate, .dateTime, .timestamp: return try Self.moment(&reader, isDate: type == .date || type == .newDate)
        case .time: return try Self.time(&reader)
        case .null: return nil
        default: return try text(from: &reader)
        }
    }

    private static func bit(_ bytes: [UInt8]?) -> String? { bytes.map { $0.contains { $0 != 0 } ? "1" : "0" } }

    private func whole(_ raw: UInt64, bits: UInt64) -> String {
        // The highest bit is a sign's, for a number that may have one.
        let isNegative = !isUnsigned && raw >> (bits - 1) == 1
        let text = isNegative ? String(Int64(bitPattern: bits == 64 ? raw : raw | ~0 << bits)) : String(raw)
        return isZeroFilled ? String(repeating: "0", count: max(min(Int(length), 255) - text.count, 0)) + text : text
    }

    private static func moment(_ reader: inout MySQLReader, isDate: Bool) throws(MySQLProtocolError) -> String {
        let count = Int(try reader.byte())
        guard [0, 4, 7, 11].contains(count) else { throw MySQLProtocolError("a date has \(count) bytes") }
        var date = "0000-00-00", clock = "00:00:00"
        if count >= 4 { date = "\(padded(try reader.integer(2), 4))-\(padded(try reader.integer(1)))-\(padded(try reader.integer(1)))" }
        if count >= 7 { clock = "\(padded(try reader.integer(1))):\(padded(try reader.integer(1))):\(padded(try reader.integer(1)))" }
        if count >= 11 { clock += "." + padded(try reader.integer(4), 6) }
        return isDate ? date : date + " " + clock
    }

    private static func time(_ reader: inout MySQLReader) throws(MySQLProtocolError) -> String {
        let count = Int(try reader.byte())
        guard [0, 8, 12].contains(count) else { throw MySQLProtocolError("a time has \(count) bytes") }
        guard count > 0 else { return "00:00:00" }
        let sign = try reader.byte() == 0 ? "" : "-"
        let hours = try reader.integer(4) * 24 + (try reader.integer(1))
        let clock = "\(sign)\(padded(hours)):\(padded(try reader.integer(1))):\(padded(try reader.integer(1)))"
        return count == 12 ? clock + "." + padded(try reader.integer(4), 6) : clock
    }

    private static func padded(_ value: UInt64, _ width: Int = 2) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(width - text.count, 0)) + text
    }

    // MARK: As a cell

    func cell(_ text: String?) -> TableCell {
        guard let text else { return .empty }
        switch kind {
        case .text, .zeroFilled: return TableCell(text)
        case .number: return .number(text)
        // `tinyint(1)` holds more than yes and no: anything else is the number it is.
        case .truth: return text == "0" ? .truth(false) : text == "1" ? .truth(true) : .number(text)
        case .float, .double:
            // Its shortest digits, without a power of ten where that can be helped.
            guard let value = Double(text), value.isFinite else { return TableCell(text) }
            return .number(TableNumber.text(value))
        case .moment: return Self.moment(text)
        case .time: return TableCell(Self.time(text))
        case .year: return text.allSatisfy { $0 == "0" } ? .empty : .number(text)
        case .other: return .empty
        }
    }

    /// "2026-12-24 14:30:00.000". One that's all zeros is how a missing date is kept, and one with a part missing ("1980-00-00"), which only
    /// MySQL has, stays as it's written.
    private static func moment(_ text: String) -> TableCell {
        guard text.utf8.contains(where: { (0x31...0x39).contains($0) }) else { return .empty }
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let read = TableDate.parse(text), read.days != nil else { return TableCell(text) }
        return .moment(year: parts[0], month: parts[1], day: parts[2], seconds: read.seconds ?? 0)
    }

    /// "08:30:00" as "08:30". It may be longer than a day, or less than nothing, and parts of a second stay.
    private static func time(_ text: String) -> String {
        let isNegative = text.hasPrefix("-"), pieces = text.drop { $0 == "-" }.split(separator: ".")
        let parts = pieces.first?.split(separator: ":").compactMap { Int($0) } ?? []
        guard parts.count == 3, parts[0] < 100_000, parts[1] < 60, parts[2] < 60, pieces.dropFirst().allSatisfy({ $0.allSatisfy { $0 == "0" } }) else { return text }
        return (isNegative ? "-" : "") + TableDate.clock(seconds: parts[0] * 3600 + parts[1] * 60 + parts[2])
    }
}

/// A row's values as text, in the columns' order.
enum MySQLRow {
    static func texts(_ payload: [UInt8], _ columns: [MySQLColumn]) throws(MySQLProtocolError) -> [String?] {
        var reader = MySQLReader(payload), texts: [String?] = []
        texts.reserveCapacity(columns.count)
        for column in columns { texts.append(try column.text(from: &reader)) }
        guard reader.isAtEnd else { throw MySQLProtocolError("a row has more in it than its columns") }
        return texts
    }

    /// A prepared query's row: a zero, a bit a column for what's missing (after two that mean nothing), then the values there are.
    static func texts(binary payload: [UInt8], _ columns: [MySQLColumn]) throws(MySQLProtocolError) -> [String?] {
        var reader = MySQLReader(payload), texts: [String?] = []
        guard try reader.byte() == 0 else { throw MySQLProtocolError("a row doesn't begin as one") }
        let missing = try reader.take((columns.count + 9) / 8)
        texts.reserveCapacity(columns.count)
        for (index, column) in columns.enumerated() {
            let isMissing = missing[(index + 2) / 8] >> UInt8((index + 2) % 8) & 1 == 1
            texts.append(isMissing ? nil : try column.text(fromBinary: &reader))
        }
        guard reader.isAtEnd else { throw MySQLProtocolError("a row has more in it than its columns") }
        return texts
    }
}
