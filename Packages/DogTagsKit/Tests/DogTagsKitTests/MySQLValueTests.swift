import Foundation
import Testing
@testable import DogTagsKit

/// What's in a row, as the text protocol has it and as prepared queries do.
struct MySQLValueTests {
    private typealias Column = MySQLColumn

    private func column(_ type: Column.WireType, _ characterSet: UInt16 = 63, length: UInt32 = 11, flags: UInt16 = 0, name: String? = nil) -> Column {
        Column(name: "c", type: type, characterSet: characterSet, length: length, flags: flags, typeName: name)
    }

    /// A cell out of a row of the text protocol.
    private func cell(_ column: Column, _ text: String) throws -> TableCell { try cell(column, bytes: Array(text.utf8)) }
    private func cell(_ column: Column, bytes: [UInt8]) throws -> TableCell { column.cell(try MySQLRow.texts(Column.textRow([bytes]), [column])[0]) }

    /// A cell out of a prepared query's row.
    private func cell(_ column: Column, binary: [UInt8]) throws -> TableCell { column.cell(try MySQLRow.texts(binary: [0, 0] + binary, [column])[0]) }

    private func number(_ text: String) -> TableCell { TableCell(text, kind: .number) }
    private func little(_ value: some FixedWidthInteger) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }

    // MARK: Numbers

    @Test func wholeNumbersKeepTheirSignAndTheirSize() throws {
        let unsigned: UInt16 = 0x20
        #expect(try cell(column(.long), binary: little(Int32(-42))) == number("-42"))
        #expect(try cell(column(.long, flags: unsigned), binary: little(UInt32.max)) == number("4294967295"))
        #expect(try cell(column(.tiny, length: 4), binary: little(Int8.min)) == number("-128"))
        #expect(try cell(column(.tiny, length: 3, flags: unsigned), binary: [200]) == number("200"))
        #expect(try cell(column(.short), binary: little(Int16(-300))) == number("-300"))
        #expect(try cell(column(.int24), binary: little(Int32(-8_388_608))) == number("-8388608"))
        #expect(try cell(column(.longLong), binary: little(Int64.min)) == number("-9223372036854775808"))
        #expect(try cell(column(.longLong, flags: unsigned), binary: little(UInt64.max)) == number("18446744073709551615"))
        #expect(try cell(column(.longLong, flags: unsigned), "18446744073709551615") == number("18446744073709551615"))
    }

    @Test func decimalsAreExact() throws {
        let decimal = column(.newDecimal, length: 67)
        let long = "12345678901234567890123456789012345.123456789012345678901234567891"
        #expect(try cell(decimal, long) == number(long))
        #expect(try cell(decimal, binary: Column.textRow([Array(long.utf8)])) == number(long))
        #expect(try cell(decimal, "19.90") == number("19.9"))
        #expect(try cell(decimal, "-0.05") == number("-0.05"))
        #expect(try cell(decimal, "20.00") == number("20"))
    }

    @Test func fractionsHaveTheirShortestDigits() throws {
        #expect(try cell(column(.float), binary: little(Float(1_234_567).bitPattern)) == number("1234567"))
        #expect(try cell(column(.float), binary: little(Float(0.1).bitPattern)) == number("0.1"))
        #expect(try cell(column(.double), binary: little(0.1.bitPattern)) == number("0.1"))
        #expect(try cell(column(.double), binary: little((-2.5).bitPattern)) == number("-2.5"))
        #expect(try cell(column(.double), "1e20") == number("100000000000000000000"))
        #expect(try cell(column(.double), "3") == number("3"))
        // All its digits, as the other kinds of database have them too.
        #expect(try cell(column(.double), binary: little((0.1 + 0.2).bitPattern)) == number("0.30000000000000004"))
        #expect(try cell(column(.double), binary: little(123_456_789.123_456_79.bitPattern)) == number("123456789.12345679"))
        #expect(try cell(column(.double), binary: little(1_234_567_890_123_456_789.0.bitPattern)) == number("1234567890123456800"))
        #expect(try cell(column(.double), binary: little(1.5e-7.bitPattern)) == number("0.00000015"))
        #expect(try cell(column(.double), binary: little((-0.0).bitPattern)) == number("0"))
    }

    /// Zeros in front are part of a badge's number to whoever set the column up to have them.
    @Test func zerosInFrontStay() throws {
        let filled = column(.long, length: 5, flags: 0x60)
        #expect(try cell(filled, "00042") == TableCell("00042"))
        #expect(try cell(filled, binary: little(UInt32(42))) == TableCell("00042"))
        #expect(try cell(filled, binary: little(UInt32(1_234_567))) == TableCell("1234567"))
        #expect(try cell(column(.tiny, length: 1, flags: 0x60), "1") == TableCell("1"))
        // Not more zeros than a column can have, whatever its length is said to be.
        #expect(try cell(column(.long, length: .max, flags: 0x60), binary: little(UInt32(7))).text.count == 255)
    }

    // MARK: Yes and no

    @Test func yesAndNo() throws {
        for (value, byte) in [(true, UInt8(1)), (false, 0)] {
            #expect(try cell(column(.tiny, length: 1), String(byte)) == .truth(value))
            #expect(try cell(column(.tiny, length: 1), binary: [byte]) == .truth(value))
            #expect(try cell(column(.bit, length: 1), bytes: [byte]) == .truth(value))
            #expect(try cell(column(.bit, length: 1), binary: [1, byte]) == .truth(value))
        }
        // Some keep small numbers in one.
        #expect(try cell(column(.tiny, length: 1), "3") == number("3"))
        #expect(try cell(column(.tiny, length: 1), binary: [0xFF]) == number("-1"))
    }

    // MARK: Dates

    @Test func datesAreRead() throws {
        let date = column(.date, length: 10), moment = column(.dateTime, length: 26)
        #expect(try cell(date, "1990-02-28") == TableCell("1990-02-28", kind: .date))
        #expect(try cell(date, binary: [4] + little(UInt16(1990)) + [2, 28]) == TableCell("1990-02-28", kind: .date))
        #expect(try cell(moment, "2026-12-24 14:30:00") == TableCell("2026-12-24 14:30"))
        #expect(try cell(moment, binary: [7] + little(UInt16(2026)) + [12, 24, 14, 30, 0]) == TableCell("2026-12-24 14:30"))
        #expect(try cell(moment, binary: [11] + little(UInt16(2026)) + [12, 24, 14, 30, 5] + little(UInt32(250_000))) == TableCell("2026-12-24 14:30:05"))
        #expect(try cell(moment, "2026-12-24 00:00:00.000") == TableCell("2026-12-24", kind: .date))
        #expect(try cell(column(.timestamp, length: 19), binary: [4] + little(UInt16(2026)) + [12, 24]) == TableCell("2026-12-24", kind: .date))
    }

    @Test func datesOfZerosAreNothing() throws {
        for type in [Column.WireType.date, .dateTime, .timestamp, .newDate] {
            #expect(try cell(column(type), "0000-00-00 00:00:00") == .empty)
            #expect(try cell(column(type), "0000-00-00") == .empty)
            #expect(try cell(column(type), binary: [0]) == .empty)
        }
        // One that's half known isn't a date, and isn't thrown away.
        #expect(try cell(column(.date), "1980-00-00") == TableCell("1980-00-00"))
        #expect(try cell(column(.date), binary: [4] + little(UInt16(1980)) + [0, 0]) == TableCell("1980-00-00"))
        #expect(try cell(column(.date), "2026-02-31") == TableCell("2026-02-31"))
    }

    @Test func timesAndYears() throws {
        let time = column(.time, length: 10), year = column(.year, length: 4, flags: 0x60)
        #expect(try cell(time, "08:30:00") == TableCell("08:30"))
        #expect(try cell(time, binary: [8, 0] + little(UInt32(0)) + [8, 30, 0]) == TableCell("08:30"))
        #expect(try cell(time, binary: [12, 0] + little(UInt32(0)) + [8, 30, 5] + little(UInt32(500))) == TableCell("08:30:05.000500"))
        #expect(try cell(time, binary: [0]) == TableCell("00:00"))
        #expect(try cell(time, "-01:15:00") == TableCell("-01:15"))
        #expect(try cell(time, binary: [8, 1] + little(UInt32(1)) + [1, 15, 0]) == TableCell("-25:15"))
        #expect(try cell(time, "838:59:59") == TableCell("838:59:59"))
        #expect(try cell(year, "2026") == number("2026"))
        #expect(try cell(year, binary: little(UInt16(2026))) == number("2026"))
        #expect(try cell(year, "0000") == .empty)
        #expect(try cell(year, binary: [0, 0]) == .empty)
    }

    // MARK: Text

    @Test func textIsKeptAsItIs() throws {
        // A text column's type is often a blob's. What it's compared by doesn't matter either: 46 is utf8mb4_bin.
        for (type, characterSet) in [(Column.WireType.varString, UInt16(45)), (.string, 46), (.blob, 45), (.blob, 46), (.longBlob, 255), (.varString, 224)] {
            let text = column(type, characterSet, flags: 0x80)
            #expect(text.kind == .text)
            #expect(try cell(text, "Søren 🪪 'O''Hara'") == TableCell("Søren 🪪 'O''Hara'"))
            #expect(try cell(text, "") == TableCell(""))
        }
        // It looks like a number, and a table keeps it as the text it is.
        #expect(try cell(column(.varString, 45), "00012") == TableCell("00012"))
        #expect(try cell(column(.string, 45, flags: 0x100), "Front desk") == TableCell("Front desk"))
        #expect(try cell(column(.string, 45, flags: 0x800), "a,b") == TableCell("a,b"))
        #expect(try cell(column(.json), #"{"floor": 3}"#) == TableCell(#"{"floor": 3}"#))
        // Bytes that aren't text after all don't stop anything.
        #expect(try cell(column(.varString, 45), bytes: [0x41, 0xFF, 0x42]) == TableCell("A\u{FFFD}B"))
    }

    @Test func whatIsntTextIsLeftOut() throws {
        let types: [Column.WireType] = [.blob, .tinyBlob, .mediumBlob, .longBlob, .varString, .string, .geometry, .vector]
        for type in types {
            #expect(column(type).kind == .other)
            #expect(try cell(column(type), bytes: [0xFF, 0xD8, 0xFF]) == .empty)
        }
        #expect(column(.bit, length: 8).kind == .other)
        // A type that no server had when this was written.
        var packet = column(.long).packet([])
        packet[packet.count - 6] = 200
        #expect(try Column(packet, capabilities: []).kind == .other)
    }

    /// MariaDB says these are bytes, and by what name it has them.
    @Test func mariaDBsOwnTypesAreText() throws {
        for name in ["uuid", "inet4", "inet6"] { #expect(column(.string, name: name).kind == .text) }
        #expect(column(.string, name: "point").kind == .other)
        let described = column(.string, length: 36, name: "uuid")
        #expect(try Column(described.packet(.typeNames), capabilities: .typeNames) == described)
    }

    @Test func aRowHasACellForEveryColumn() throws {
        let columns = [column(.varString, 45), column(.long), column(.blob), column(.tiny, length: 1)]
        let text = Column.textRow([Array("Ana Silva".utf8), nil, [1, 2, 3], Array("1".utf8)])
        #expect(try MySQLRow.texts(text, columns) == ["Ana Silva", nil, nil, "1"])
        var binary = MySQLWriter()
        binary.add([0, 0b0000_1000])
        binary.addString(Array("Ana Silva".utf8))
        binary.addString([1, 2, 3])
        binary.add([1])
        #expect(try MySQLRow.texts(binary: binary.bytes, columns) == ["Ana Silva", nil, nil, "1"])
        // Too few, and too many.
        #expect(throws: MySQLProtocolError.self) { try MySQLRow.texts(text, columns + columns) }
        #expect(throws: MySQLProtocolError.self) { try MySQLRow.texts(text, Array(columns.dropLast())) }
        #expect(throws: MySQLProtocolError.self) { try MySQLRow.texts(binary: binary.bytes, Array(columns.dropLast())) }
    }

    @Test func aDateOfAnImpossibleLengthIsRefused() {
        #expect(throws: MySQLProtocolError.self) { try cell(column(.date), binary: [5, 1, 1, 1, 1, 1]) }
        #expect(throws: MySQLProtocolError.self) { try cell(column(.time), binary: [3, 1, 1, 1]) }
    }

    // MARK: Names

    @Test func namesAreQuoted() {
        #expect(MySQLReading.quoted("badge holders") == "`badge holders`")
        #expect(MySQLReading.quoted("a`; DROP TABLE staff; --") == "`a``; DROP TABLE staff; --`")
        #expect(MySQLReading.literal(#"it's \"#) == "CONVERT(0x69742773205c USING utf8mb4)")
        #expect(MySQLReading.literal("") == "''")
    }
}
