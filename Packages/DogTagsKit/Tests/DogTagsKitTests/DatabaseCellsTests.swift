import Foundation
import Testing
@testable import DogTagsKit

/// What every kind of database's rows go through on their way to an import.
struct DatabaseCellsTests {
    private static func texts(_ table: DataTable) -> [[String]] { table.rows.map { $0.map(\.text) } }

    // MARK: Rows

    @Test func namesComeFirstAndSkippedColumnsAreNamed() throws {
        var builder = try DatabaseTableBuilder(columns: [("name", true), ("photo", false), ("badge", true), ("scan", false)], mostRows: nil)
        try builder.add([TableCell("Ana Silva"), TableCell("x"), .number("7"), .empty])
        try builder.add([TableCell("Bo Chen"), .empty, .empty, .empty])
        #expect(Self.texts(builder.rows.table) == [["name", "badge"], ["Ana Silva", "7"], ["Bo Chen"]])
        #expect(builder.rows.skippedColumns == ["photo", "scan"])
    }

    @Test func columnsWithoutANameKeepTheirPlace() throws {
        var builder = try DatabaseTableBuilder(columns: [("", true), ("a", true), ("a", true)], mostRows: nil)
        try builder.add([TableCell("1"), TableCell("2"), TableCell("3")])
        #expect(Self.texts(builder.rows.table) == [["", "a", "a"], ["1", "2", "3"]])
    }

    @Test func itStopsAtAsManyRowsAsWereAskedFor() throws {
        var builder = try DatabaseTableBuilder(columns: [("a", true)], mostRows: 2)
        for number in 1...5 {
            #expect(builder.isFull == (number > 2))
            try builder.add([.number("\(number)")])
        }
        #expect(Self.texts(builder.rows.table) == [["a"], ["1"], ["2"]])
        for most in [0, -1, Int.min] {
            var none = try DatabaseTableBuilder(columns: [("a", true)], mostRows: most)
            #expect(none.isFull)
            try none.add([TableCell("1")])
            #expect(Self.texts(none.rows.table) == [["a"]])
        }
    }

    /// An import takes 200,000 rows, the names' among them. One more isn't left out quietly.
    @Test(arguments: [nil, 199_999, 200_000, Int.max]) func tooManyRowsAreAProblem(mostRows: Int?) throws {
        var builder = try DatabaseTableBuilder(columns: [("a", true)], mostRows: mostRows)
        for _ in 1..<TableLimits.rows { try builder.add([TableCell("x")]) }
        #expect(builder.isFull)
        #expect(throws: DatabaseError.tooLarge) { try builder.add([TableCell("x")]) }
        #expect(builder.rows.table.rows.count == TableLimits.rows)
    }

    @Test func sizesAreCapped() throws {
        #expect(throws: DatabaseError.tooLarge) { try DatabaseTableBuilder(columns: (0...TableLimits.columns).map { ("c\($0)", true) }, mostRows: nil) }
        #expect(throws: DatabaseError.tooLarge) { try DatabaseTableBuilder(columns: [(String(repeating: "x", count: TableLimits.cellText + 1), true)], mostRows: nil) }
        var builder = try DatabaseTableBuilder(columns: [("a", true), ("b", false)], mostRows: nil)
        // What's in a column that's left out doesn't count.
        try builder.add([.empty, TableCell(String(repeating: "x", count: TableLimits.cellText + 1))])
        #expect(throws: DatabaseError.tooLarge) { try builder.add([TableCell(String(repeating: "x", count: TableLimits.cellText + 1)), .empty]) }
        let large = TableCell(String(repeating: "x", count: TableLimits.cellText))
        #expect(throws: DatabaseError.tooLarge) { for _ in 0...(TableLimits.text / TableLimits.cellText) { try builder.add([large, .empty]) } }
    }

    @Test func aRowWithOtherColumnsThanTheRestMakesNoSense() throws {
        var builder = try DatabaseTableBuilder(columns: [("a", true), ("b", true)], mostRows: nil)
        for count in [0, 1, 3] { #expect(throws: DatabaseError.lost) { try builder.add(Array(repeating: .empty, count: count)) } }
    }

    // MARK: Values

    /// The tests have a `TableCell.number` of their own, which would be the one that's called here.
    private static func number(_ text: String) -> TableCell { PostgresValue.number.cell(Array(text.utf8)[...]) }

    @Test(arguments: [
        ("0", "0"), ("7", "7"), ("-7", "-7"), ("1250.50", "1250.5"), ("12.00", "12"), ("100", "100"), ("0.10", "0.1"), ("-0.00", "0"), ("-0", "0"), ("-0.50", "-0.5"),
        ("12345678901234567890123456789012345678", "12345678901234567890123456789012345678"), ("0.000000000000000000000000000001", "0.000000000000000000000000000001"),
        ("1e+20", "100000000000000000000"), ("1.5e-07", "0.00000015"), ("-1.25E3", "-1250"), ("1.7976931348623157e+20", "179769313486231570000"),
    ]) func numbersAreExact(written: String, expected: String) {
        #expect(Self.number(written) == TableCell(expected, kind: .number))
    }

    @Test(arguments: ["", "-", ".", "1.", ".5x", "1.2.3", "NaN", "Infinity", "-Infinity", "1e300", "1e-300", "1e", "e5", "$5", "1,250", "1 250", "٣", "007", "00.5", "-007", "0x1F", String(repeating: "9e", count: 100)])
    func whatIsNoPlainNumberStaysText(written: String) {
        #expect(Self.number(written) == TableCell(written))
    }

    /// The longest numbers a database has are kept digit for digit.
    @Test func enormousNumbersAreKept() {
        let digits = String(repeating: "9", count: 131_072)
        #expect(Self.number(digits + ".50") == TableCell(digits + ".5", kind: .number))
    }

    @Test func datesAndTimes() {
        #expect(TableCell.moment(year: 2026, month: 12, day: 24) == TableCell("2026-12-24", kind: .date))
        #expect(TableCell.moment(year: 2026, month: 12, day: 24, seconds: 52_200) == TableCell("2026-12-24 14:30"))
        #expect(TableCell.moment(year: 2026, month: 12, day: 24, seconds: 52_201) == TableCell("2026-12-24 14:30:01"))
        #expect(TableCell.moment(year: 1, month: 1, day: 1).text == "0001-01-01" && TableCell.moment(year: 9999, month: 12, day: 31).text == "9999-12-31")
        #expect(TableCell.moment(year: 2028, month: 2, day: 29).text == "2028-02-29")
    }

    @Test(arguments: [
        (0, 0, 0, 0), (0, 1, 1, 0), (2026, 0, 1, 0), (2026, 1, 0, 0), (2026, 13, 1, 0), (2026, 1, 32, 0), (2026, 2, 29, 0), (2026, 2, 31, 0), (2026, 4, 31, 0), (10_000, 1, 1, 0), (-5, 1, 1, 0),
        (2026, 1, 1, -1), (2026, 1, 1, 86_400), (Int.max, Int.max, Int.max, Int.max), (Int.min, Int.min, Int.min, Int.min),
    ]) func daysNoCalendarHasAreNothing(year: Int, month: Int, day: Int, seconds: Int) {
        #expect(TableCell.moment(year: year, month: month, day: day, seconds: seconds) == .empty)
    }

    @Test func yesAndNo() {
        #expect(TableCell.truth(true) == TableCell("TRUE") && TableCell.truth(false) == TableCell("FALSE"))
    }

    // MARK: Words

    @Test func whatAServerSaysFitsInALine() throws {
        let said = try #require(DatabaseError.refused("one\ntwo\r\n" + String(repeating: "three ", count: 500)).errorDescription)
        #expect(said.hasPrefix("The database couldn’t do that. (one two three") && said.count < 400 && !said.contains("\n"))
        #expect(DatabaseError.refused(" \n ").errorDescription == "The database couldn’t do that.")
    }
}
