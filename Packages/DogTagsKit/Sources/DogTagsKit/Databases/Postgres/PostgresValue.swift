import Foundation

/// What a column's cells become, by its type and never by what's in them.
///
/// PostgreSQL sends every value as text of its own ("t", "2026-12-24 14:30:00+01", "{red,green}"); this makes it what somebody would have typed in
/// a spreadsheet.
indirect enum PostgresValue: Hashable, Sendable {
    /// As it's written.
    case text
    /// Text filled up with spaces to a fixed length.
    case padded
    case truth
    case number
    case date
    /// A date and time. One with a time zone is sent in the one the server has for this session.
    case moment
    case clock
    /// Several values, which come out with commas between them.
    case list(PostgresValue)
    /// Pictures, shapes and other data that no badge has words for. Such a column is left out.
    case data

    /// A type the server says more about: one that isn't PostgreSQL's own, or that's made of another.
    struct Description: Hashable {
        /// "b" for a type of its own, "d" for one that's another with rules, "e" for a list of choices, "c" for several columns in one.
        var kind: String
        var name: String
        /// The type of a list's items; 0 when it's no list.
        var item: UInt32
        /// The type it's made of; 0 when it's not made of another.
        var base: UInt32
    }

    /// What the types PostgreSQL always has are, by their numbers. `modifier` is what's between a type's parentheses.
    static func known(_ type: UInt32, modifier: Int32 = -1) -> PostgresValue? {
        switch type {
        case 16: .truth
        // A single bit is how some have yes and no.
        case 1560: modifier == 1 ? .truth : .text
        case 20, 21, 23, 26, 700, 701, 1700: .number
        case 1042: .padded
        case 1082: .date
        case 1114, 1184: .moment
        case 1083, 1266: .clock
        // Bytes, and points, lines and other shapes.
        case 17, 600...604, 628, 718: .data
        // Text, names, JSON, XML, network addresses, money, intervals, bits, UUIDs.
        case 18, 19, 25, 114, 142, 650, 705, 774, 790, 829, 869, 1043, 1186, 1562, 2950, 3802: .text
        case 1000: .list(.truth)
        case 1016, 1005, 1007, 1028, 1021, 1022, 1231: .list(.number)
        case 1014: .list(.padded)
        case 1182: .list(.date)
        case 1115, 1185: .list(.moment)
        case 1183, 1270: .list(.clock)
        case 1001, 1017...1020, 1027, 629, 719: .data
        case 1002, 1003, 1009, 199, 143, 651, 775, 791, 1040, 1041, 1015, 1187, 1561, 1563, 2951, 3807: .list(.text)
        default: nil
        }
    }

    /// The types extensions add whose text says nothing to a person: maps' shapes, and what a computer sees in a picture or a text.
    private static let unreadable: Set<String> = [
        "geometry", "geography", "raster", "topogeometry", "box2d", "box2df", "box3d", "gidx", "geometry_dump", "geomval", "vector", "halfvec", "sparsevec", "pcpoint", "pcpatch",
    ]

    /// What a type is, from what's known of it and of those it's made of; nil when more has to be asked for.
    static func value(of type: UInt32, modifier: Int32 = -1, described: [UInt32: Description], depth: Int = 0) -> PostgresValue? {
        if let known = known(type, modifier: modifier) { return known }
        guard let description = described[type] else { return nil }
        // A server that has types going round in circles isn't a real one.
        guard depth < 8 else { return .text }
        if unreadable.contains(description.name) { return .data }
        if description.base != 0 { return value(of: description.base, described: described, depth: depth + 1) }
        guard description.item != 0 else { return .text }
        return value(of: description.item, described: described, depth: depth + 1).map { $0 == .data ? .data : .list($0) }
    }

    // MARK: Cells

    /// A cell, for what the server sent; nil is nothing.
    func cell(_ bytes: ArraySlice<UInt8>?) -> TableCell {
        guard let bytes, !bytes.isEmpty else { return .empty }
        switch self {
        case .text: return TableCell(String(decoding: bytes, as: UTF8.self))
        case .padded:
            var text = bytes
            while text.last == 0x20 { text.removeLast() }
            return TableCell(String(decoding: text, as: UTF8.self))
        case .truth:
            switch bytes.first {
            case UInt8(ascii: "t"), UInt8(ascii: "1"): return .truth(true)
            case UInt8(ascii: "f"), UInt8(ascii: "0"): return .truth(false)
            default: return TableCell(String(decoding: bytes, as: UTF8.self))
            }
        case .number: return .number(String(decoding: bytes, as: UTF8.self))
        case .date, .moment:
            // "infinity", years before Christ and after 9999 stay as they're written: they aren't dates to a badge, but not nothing either.
            guard let cell = Self.moment(bytes) else { return TableCell(String(decoding: bytes, as: UTF8.self)) }
            return cell
        case .clock:
            var rest = bytes
            guard let seconds = Self.seconds(&rest), Self.skipFraction(&rest), rest.isEmpty || Self.isZone(rest) else { return TableCell(String(decoding: bytes, as: UTF8.self)) }
            return TableCell(TableDate.clock(seconds: seconds) + String(decoding: rest, as: UTF8.self))
        case let .list(item):
            guard let items = Self.items(in: bytes) else { return TableCell(String(decoding: bytes, as: UTF8.self)) }
            return TableCell(items.map { item.cell($0[...]).text }.filter { !$0.isEmpty }.joined(separator: ", "))
        case .data: return .empty
        }
    }

    // MARK: Dates

    private static func moment(_ bytes: ArraySlice<UInt8>) -> TableCell? {
        var rest = bytes
        guard let year = number(&rest, digits: 4), skip(UInt8(ascii: "-"), &rest), let month = number(&rest, digits: 2), skip(UInt8(ascii: "-"), &rest), let day = number(&rest, digits: 2) else {
            return nil
        }
        var seconds = 0
        if !rest.isEmpty {
            guard skip(0x20, &rest), let time = Self.seconds(&rest) else { return nil }
            seconds = time
            guard skipFraction(&rest), rest.isEmpty || isZone(rest) else { return nil }
        }
        let cell = TableCell.moment(year: year, month: month, day: day, seconds: seconds)
        return cell.isEmpty ? nil : cell
    }

    private static func seconds(_ rest: inout ArraySlice<UInt8>) -> Int? {
        guard let hour = number(&rest, digits: 2), skip(UInt8(ascii: ":"), &rest), let minute = number(&rest, digits: 2), skip(UInt8(ascii: ":"), &rest), let second = number(&rest, digits: 2),
              hour <= 24, minute < 60, second < 60 else { return nil }
        return hour * 3600 + minute * 60 + second
    }

    /// Parts of a second say nothing on a badge.
    private static func skipFraction(_ rest: inout ArraySlice<UInt8>) -> Bool {
        if skip(UInt8(ascii: "."), &rest) { rest = rest.drop(while: isDigit) }
        return true
    }

    /// "+02", "-03:30".
    private static func isZone(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let sign = bytes.first, sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") else { return false }
        return bytes.dropFirst().allSatisfy { isDigit($0) || $0 == UInt8(ascii: ":") }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }

    private static func number(_ rest: inout ArraySlice<UInt8>, digits: Int) -> Int? {
        let head = rest.prefix(digits)
        guard head.count == digits, head.allSatisfy(isDigit) else { return nil }
        rest = rest.dropFirst(digits)
        return head.reduce(0) { $0 * 10 + Int($1 - 0x30) }
    }

    private static func skip(_ byte: UInt8, _ rest: inout ArraySlice<UInt8>) -> Bool {
        guard rest.first == byte else { return false }
        rest = rest.dropFirst()
        return true
    }

    // MARK: Lists

    /// The items of a list, `{red,"light green",NULL}`, without those that are nothing. Nil for a table of them, which has lists in it, and for
    /// anything that isn't one.
    static func items(in bytes: ArraySlice<UInt8>) -> [[UInt8]]? {
        guard bytes.first == UInt8(ascii: "{"), bytes.last == UInt8(ascii: "}"), bytes.count >= 2 else { return nil }
        let inside = bytes.dropFirst().dropLast()
        guard !inside.isEmpty else { return [] }
        var items: [[UInt8]] = [], item: [UInt8] = [], isQuoted = false, wasQuoted = false, isEscaped = false
        func finish() {
            if wasQuoted || !item.elementsEqual("NULL".utf8) { items.append(item) }
            item = []
            wasQuoted = false
        }
        for byte in inside {
            if isEscaped {
                item.append(byte)
                isEscaped = false
            } else if byte == UInt8(ascii: "\\") {
                isEscaped = true
            } else if byte == UInt8(ascii: "\"") {
                isQuoted.toggle()
                wasQuoted = true
            } else if isQuoted {
                item.append(byte)
            } else if byte == UInt8(ascii: ",") {
                finish()
            } else if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "}") {
                return nil
            } else {
                item.append(byte)
            }
        }
        guard !isQuoted, !isEscaped else { return nil }
        finish()
        return items
    }
}
