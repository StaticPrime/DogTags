import Foundation

/// What a server sends for a column's value, as a table's cell: every digit of a number, dates and times on their own clock.
enum TDSValues {
    static func cell(_ bytes: ArraySlice<UInt8>, _ type: TDSType) throws(TDSError) -> TableCell {
        switch type.id {
        case .int1, .int2, .int4, .int8, .intN: return .number(try whole(bytes))
        case .bit, .bitN: return .truth(try number(bytes, 1) != 0)
        case .float4, .float8, .floatN: return .number(try floating(bytes))
        case .money4, .money, .moneyN: return .number(try money(bytes))
        case .decimal, .numeric, .decimalN, .numericN: return .number(try decimal(bytes, scale: type.scale))
        case .datetime4: return try smallDatetime(bytes)
        case .datetime: return try datetime(bytes)
        case .datetimeN: return bytes.count == 4 ? try smallDatetime(bytes) : try datetime(bytes)
        case .date: return try moment(day: Int(try number(bytes, 3)))
        case .time: return TableCell(TableDate.clock(seconds: try seconds(bytes, scale: type.scale)))
        case .datetime2: return try datetime2(bytes, scale: type.scale)
        case .datetimeOffset: return try datetimeOffset(bytes, scale: type.scale)
        case .guid: return TableCell(try guid(bytes))
        // Text of a fixed length is filled up with spaces.
        case .char, .oldChar: return TableCell(trimmed(TDSCodePages.text(bytes, in: type.collation)))
        case .varChar, .oldVarChar, .text: return TableCell(TDSCodePages.text(bytes, in: type.collation))
        case .nChar: return TableCell(trimmed(TDSText.utf16(bytes)))
        case .nVarChar, .nText: return TableCell(TDSText.utf16(bytes))
        case .xml: return TableCell(TDSText.utf16(bytes.starts(with: [0xFF, 0xFE]) ? bytes.dropFirst(2) : bytes))
        case .variant: return try variant(bytes)
        case .oldBinary, .oldVarBinary, .binary, .varBinary, .image, .clr: return TableCell("0x" + bytes.map { String(format: "%02X", $0) }.joined())
        }
    }

    /// The whole number in all of `bytes`, of which there have to be `count`.
    private static func number(_ bytes: ArraySlice<UInt8>, _ count: Int) throws(TDSError) -> UInt64 {
        guard bytes.count == count else { throw .nonsense }
        return bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func trimmed(_ text: String) -> String {
        guard let end = text.utf8.lastIndex(where: { $0 != 0x20 }) else { return "" }
        return String(text[...end])
    }

    // MARK: Numbers

    private static func whole(_ bytes: ArraySlice<UInt8>) throws(TDSError) -> String {
        guard bytes.count <= 8 else { throw .nonsense }
        let value = try number(bytes, bytes.count)
        switch bytes.count {
        case 1: return String(value) // Only tinyint has no sign.
        case 2: return String(Int16(truncatingIfNeeded: value))
        case 4: return String(Int32(truncatingIfNeeded: value))
        case 8: return String(Int64(bitPattern: value))
        default: throw .nonsense
        }
    }

    private static func floating(_ bytes: ArraySlice<UInt8>) throws(TDSError) -> String {
        if bytes.count == 4 { return plain(Float(bitPattern: UInt32(try number(bytes, 4))).description) }
        return plain(Double(bitPattern: try number(bytes, 8)).description)
    }

    /// The fewest digits that make the same number, as Swift writes them, without an exponent ("1.5e-05") unless the number is far too long.
    static func plain(_ text: String) -> String {
        guard let mark = text.firstIndex(of: "e"), let exponent = Int(text[text.index(after: mark)...]), (-18...18).contains(exponent) else { return text }
        let isNegative = text.first == "-"
        let parts = text[(isNegative ? text.index(after: text.startIndex) : text.startIndex)..<mark].split(separator: ".")
        guard let whole = parts.first else { return text }
        let digits = String(whole) + (parts.count > 1 && parts[1] != "0" ? parts[1] : ""), point = whole.count + exponent
        let written = point <= 0 ? "0." + String(repeating: "0", count: -point) + digits
            : point >= digits.count ? digits + String(repeating: "0", count: point - digits.count)
            : digits.prefix(point) + "." + digits.dropFirst(point)
        return (isNegative ? "-" : "") + written
    }

    /// Ten-thousandths; the long one has its higher half first.
    private static func money(_ bytes: ArraySlice<UInt8>) throws(TDSError) -> String {
        let value: Int64
        if bytes.count == 4 {
            value = Int64(Int32(truncatingIfNeeded: try number(bytes, 4)))
        } else {
            let halves = try number(bytes, 8)
            value = Int64(bitPattern: halves << 32 | halves >> 32)
        }
        return placing(String(value.magnitude), scale: 4, isNegative: value < 0)
    }

    /// A sign, 1 for 0 and up, and the number without its decimal point in up to 16 bytes.
    private static func decimal(_ bytes: ArraySlice<UInt8>, scale: Int) throws(TDSError) -> String {
        guard [5, 9, 13, 17].contains(bytes.count), let sign = bytes.first else { throw .nonsense }
        var words = stride(from: bytes.endIndex - 4, through: bytes.startIndex + 1, by: -4).map { start in
            bytes[start..<(start + 4)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        }
        // Long division by a thousand million at a time, the highest words first.
        var digits = ""
        while words.contains(where: { $0 != 0 }) {
            var rest: UInt64 = 0
            for index in words.indices {
                let value = rest << 32 | words[index]
                words[index] = value / 1_000_000_000
                rest = value % 1_000_000_000
            }
            let part = String(rest)
            digits = String(repeating: "0", count: 9 - part.count) + part + digits
        }
        digits = String(digits.drop { $0 == "0" })
        return placing(digits.isEmpty ? "0" : digits, scale: scale, isNegative: sign == 0 && !digits.isEmpty)
    }

    /// `digits` with a decimal point before the last `scale` of them.
    private static func placing(_ digits: String, scale: Int, isNegative: Bool) -> String {
        let sign = isNegative ? "-" : ""
        guard scale > 0 else { return sign + digits }
        let padded = String(repeating: "0", count: max(scale + 1 - digits.count, 0)) + digits
        return sign + padded.dropLast(scale) + "." + padded.suffix(scale)
    }

    // MARK: Dates and times

    private static let day = 86_400
    /// Days from 0001-01-01 to 1900-01-01, where the older types count from, and to 1970-01-01.
    private static let day1900 = 693_595, day1970 = 719_162

    /// The date `day` days after 0001-01-01, and the time on it.
    private static func moment(day: Int, seconds: Int = 0) throws(TDSError) -> TableCell {
        guard (0...3_652_058).contains(day) else { throw .nonsense }
        let parts = TableDate.text(days: day - day1970).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { throw .nonsense }
        return .moment(year: parts[0], month: parts[1], day: parts[2], seconds: seconds)
    }

    /// The seconds since midnight in a time with `scale` digits after them, which are left out.
    private static func seconds(_ bytes: ArraySlice<UInt8>, scale: Int) throws(TDSError) -> Int {
        let units = try number(bytes, scale <= 2 ? 3 : scale <= 4 ? 4 : 5)
        let seconds = Int(units) / (0..<scale).reduce(1) { value, _ in value * 10 }
        guard seconds < day else { throw .nonsense }
        return seconds
    }

    private static func datetime2(_ bytes: ArraySlice<UInt8>, scale: Int) throws(TDSError) -> TableCell {
        try moment(day: Int(try number(bytes.suffix(3), 3)), seconds: try seconds(bytes.dropLast(3), scale: scale))
    }

    /// The date and time in UTC, then how many minutes the value's own clock is ahead of it.
    private static func datetimeOffset(_ bytes: ArraySlice<UInt8>, scale: Int) throws(TDSError) -> TableCell {
        guard bytes.count > 5 else { throw .nonsense }
        let ahead = Int(Int16(truncatingIfNeeded: try number(bytes.suffix(2), 2)))
        let utc = Int(try number(bytes.dropLast(2).suffix(3), 3)) * day + (try seconds(bytes.dropLast(5), scale: scale))
        let local = utc + ahead * 60
        guard (-840...840).contains(ahead), local >= 0 else { throw .nonsense }
        return try moment(day: local / day, seconds: local % day)
    }

    /// Days from 1900, or before it, and the time in 300ths of a second.
    private static func datetime(_ bytes: ArraySlice<UInt8>) throws(TDSError) -> TableCell {
        let both = try number(bytes, 8)
        let seconds = Int(both >> 32) / 300
        guard seconds < day else { throw .nonsense }
        return try moment(day: day1900 + Int(Int32(truncatingIfNeeded: both)), seconds: seconds)
    }

    /// Days from 1900, and minutes.
    private static func smallDatetime(_ bytes: ArraySlice<UInt8>) throws(TDSError) -> TableCell {
        let both = try number(bytes, 4)
        guard both >> 16 < 1440 else { throw .nonsense }
        return try moment(day: day1900 + Int(both & 0xFFFF), seconds: Int(both >> 16) * 60)
    }

    // MARK: Other kinds

    /// 16 bytes, the first three groups of which are little-endian.
    private static func guid(_ bytes: ArraySlice<UInt8>) throws(TDSError) -> String {
        guard bytes.count == 16 else { throw .nonsense }
        let b = Array(bytes)
        return UUID(uuid: (b[3], b[2], b[1], b[0], b[5], b[4], b[7], b[6], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])).uuidString
    }

    /// The type, how much more there is to say about it, that, and the value.
    private static func variant(_ bytes: ArraySlice<UInt8>) throws(TDSError) -> TableCell {
        // The most one has, with all there's to say about it.
        guard bytes.count <= 8_016 else { throw .nonsense }
        var reader = TDSReader(Array(bytes))
        do {
            guard let id = TDSTypeID(rawValue: try reader.byte()), id != .variant, id != .clr else { throw TDSError.nonsense }
            let properties = Int(try reader.byte()), start = reader.offset
            var type = TDSType(id, layout: .byte)
            switch id {
            case .time, .datetime2, .datetimeOffset: type.scale = Int(try reader.byte())
            case .decimalN, .numericN:
                try reader.skip(1)
                type.scale = Int(try reader.byte())
            case .char, .varChar, .nChar, .nVarChar: type.collation = try TDSCollation(&reader)
            default: break
            }
            guard type.scale <= (id == .decimalN || id == .numericN ? 38 : 7), reader.offset <= start + properties else { throw TDSError.nonsense }
            try reader.skip(start + properties - reader.offset)
            return try cell(try reader.slice(reader.remaining), type)
        } catch {
            throw .nonsense
        }
    }
}

enum TDSText {
    /// UTF-16LE text; half a character reads as "\u{FFFD}", and an odd byte at the end is left out.
    static func utf16(_ bytes: ArraySlice<UInt8>) -> String {
        bytes.withUnsafeBytes { raw in
            let units = [UInt16](unsafeUninitializedCapacity: raw.count / 2) { buffer, count in
                count = raw.count / 2
                for index in 0..<count { buffer[index] = UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self)) }
            }
            return String(decoding: units, as: UTF16.self)
        }
    }

    static func utf16(_ text: String) -> [UInt8] {
        text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }
}
