import Foundation

/// Gathers a database's rows as the table an import reads, the same way for every kind of database: columns' names first, dates and numbers
/// in the forms `TableCell` has, and no more than an import takes.
struct DatabaseTableBuilder {
    private var builder = TableBuilder()
    private var budget = TableBudget()
    private var rowCount = 0
    /// For each column, whether it's kept: those with pictures or other data in them aren't.
    private let kept: [Bool]
    private let skipped: [String]
    private let mostRows: Int

    /// `columns` has each column's name, and whether what it holds can be read as text.
    init(columns: [(name: String, isText: Bool)], mostRows: Int?) throws {
        kept = columns.map(\.isText)
        skipped = columns.filter { !$0.isText }.map(\.name)
        self.mostRows = min(mostRows ?? .max, TableLimits.rows - 1)
        try put(columns.filter(\.isText).map { TableCell($0.name) }, in: 0)
    }

    /// Whether there are as many rows as were asked for.
    var isFull: Bool { rowCount >= mostRows }

    /// Adds a row, with a cell for every column, those that are left out too. Past `mostRows` it's passed over when fewer were asked for, and
    /// too many otherwise.
    mutating func add(_ cells: [TableCell]) throws {
        guard cells.count == kept.count else { throw DatabaseError.lost }
        guard !isFull else {
            if mostRows == TableLimits.rows - 1 { throw DatabaseError.tooLarge }
            return
        }
        rowCount += 1
        try put(zip(cells, kept).filter(\.1).map(\.0), in: rowCount)
    }

    var rows: DatabaseRows { DatabaseRows(table: DataTable(rows: builder.rows), skippedColumns: skipped) }

    private mutating func put(_ cells: [TableCell], in row: Int) throws {
        do {
            for (column, cell) in cells.enumerated() { try builder.set(cell, row: row, column: column, budget: &budget) }
        } catch is TableFileError {
            throw DatabaseError.tooLarge
        }
    }
}

extension TableCell {
    /// A column's yes or no, as spreadsheets' are read.
    static func truth(_ value: Bool) -> TableCell { TableCell(value ? "TRUE" : "FALSE") }

    /// A number as a database writes one, without the zeros a fixed number of places leaves at its end, and in full when it's written with an
    /// exponent ("1e+20"). One that can't be written in full ("NaN", "1e300") stays text, and so does one with zeros in front, which is more
    /// likely a badge's number than an amount.
    static func number(_ text: String) -> TableCell {
        let digits = text.utf8.first == UInt8(ascii: "-") ? text.utf8.dropFirst() : text.utf8[...]
        let whole = digits.prefix { (0x30...0x39).contains($0) }, rest = digits[whole.endIndex...]
        let isPlain = !whole.isEmpty && (rest.isEmpty || (rest.count > 1 && rest.first == UInt8(ascii: ".") && rest.dropFirst().allSatisfy { (0x30...0x39).contains($0) }))
        guard isPlain else {
            guard digits.count <= 64, digits.contains(where: { $0 | 0x20 == UInt8(ascii: "e") }), let plain = TableNumber.plain(text) else { return TableCell(text) }
            return TableCell(plain, kind: .number)
        }
        guard whole.first != 0x30 || whole.count == 1 else { return TableCell(text) }
        guard !rest.isEmpty else { return TableCell(text == "-0" ? "0" : text, kind: .number) }
        var short = text[...]
        while short.last == "0" { short.removeLast() }
        if short.last == "." { short.removeLast() }
        return TableCell(short == "-0" ? "0" : String(short), kind: .number)
    }

    /// A date, or a date and time ("2026-12-24 14:30"). One at midnight is only a date: it's how most databases without a type for dates keep
    /// them. A day no calendar has ("0000-00-00", "2026-02-30") is nothing.
    static func moment(year: Int, month: Int, day: Int, seconds: Int = 0) -> TableCell {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return .empty }
        let days = TableDate.days(year: year, month: month, day: day)
        // A day past the end of its month would come out in the next one.
        guard day <= 28 || TableDate.days(year: month == 12 ? year + 1 : year, month: month % 12 + 1, day: 1) > days else { return .empty }
        return moment(days: days, seconds: seconds)
    }

    /// The same, for a day counted from January 1, 1970.
    static func moment(days: Int, seconds: Int = 0) -> TableCell {
        // The years 1 to 9999.
        guard (-719_162...2_932_896).contains(days), (0..<86_400).contains(seconds) else { return .empty }
        let date = TableDate.text(days: days)
        return seconds == 0 ? TableCell(date, kind: .date) : TableCell("\(date) \(TableDate.clock(seconds: seconds))")
    }
}
