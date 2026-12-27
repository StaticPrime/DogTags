import Foundation

/// What SQLite has in one place. It goes by the value there, not by the column's type, which is only a hint.
enum SQLiteValue: Hashable, Sendable {
    case nothing
    case whole(Int64)
    case real(Double)
    case text(String)
    /// Bytes that aren't text.
    case data

    /// The number, when it's one.
    var number: Double? {
        switch self {
        case let .whole(value): Double(value)
        case let .real(value): value
        case .nothing, .text, .data: nil
        }
    }
}

/// A column of an answer, by what it was declared as.
struct SQLiteColumn {
    let name: String
    /// It's meant for pictures and the like.
    let isData: Bool
    /// It's meant for dates, or dates with a time. SQLite has no such type, so they may be kept in any way.
    let isDate: Bool
    /// The type Core Data gives its dates.
    let isTimestamp: Bool
    let isTruth: Bool

    init(name: String, declaration: String) {
        self.name = name
        let type = declaration.uppercased()
        isData = type.contains("BLOB") || type.contains("BINARY") || type == "IMAGE"
        isTimestamp = type.contains("TIMESTAMP")
        isDate = isTimestamp || type.contains("DATE")
        isTruth = type.contains("BOOL")
    }
}

/// What a column's values are, which can only be told from all of them.
enum SQLiteMeaning: Equatable {
    /// What they are by themselves.
    case plain
    /// 1 is yes, and 0 no.
    case truth
    /// Seconds since a day in Greenwich (`from`, in days since 1970), of which each is `parts`. `isDay` when they're all at midnight there.
    case moments(from: Int, parts: Double, isDay: Bool)
    /// Days since noon on January 1, 4713 BC, as astronomers count them, and SQLite's own functions.
    case julianDays
    /// 20261224.
    case digits

    /// The years a date on somebody's badge or in their papers may be from, 1900 to 2099.
    private static let days = -25_567..<47_482

    /// Only what's certain: a number that could be two different days is left as the number it is. So is 0, which more likely stands for none.
    static func of(_ column: SQLiteColumn, values: some Collection<SQLiteValue>, isCoreData: Bool) -> SQLiteMeaning {
        guard column.isDate || column.isTruth else { return .plain }
        let numbers = values.compactMap(\.number), isWhole = !values.contains { if case .real = $0 { true } else { false } }
        if column.isTruth { return !numbers.isEmpty && isWhole && numbers.allSatisfy { $0 == 0 || $0 == 1 } ? .truth : .plain }
        let dates = numbers.filter { $0 != 0 }
        guard let first = dates.min(), let last = dates.max() else { return .plain }
        func areSeconds(from start: Int, parts: Double) -> Bool {
            first >= Double(days.lowerBound - start) * 86_400 * parts && last < Double(days.upperBound - start) * 86_400 * parts
        }
        func moments(from start: Int, parts: Double) -> SQLiteMeaning {
            .moments(from: start, parts: parts, isDay: dates.allSatisfy { $0.truncatingRemainder(dividingBy: 86_400 * parts) == 0 })
        }
        // Core Data counts from January 1, 2001, always.
        if isCoreData, column.isTimestamp { return areSeconds(from: 11_323, parts: 1) ? moments(from: 11_323, parts: 1) : .plain }
        // Half a day is midnight.
        if first >= Double(days.lowerBound) + 2_440_587.5, last < Double(days.upperBound) + 2_440_587.5 { return .julianDays }
        if isWhole, dates.allSatisfy(isDigits) { return .digits }
        // Counted from 1970, as nearly everything does. Counted from 2001, as some apps do, the last would be after 2037.
        for parts in [1.0, 1000] where areSeconds(from: 0, parts: parts) && last >= 1_167_609_600 * parts { return moments(from: 0, parts: parts) }
        return .plain
    }

    private static func isDigits(_ number: Double) -> Bool {
        guard (19_000_101...20_991_231).contains(number) else { return false }
        let value = Int(number)
        return !TableCell.moment(year: value / 10_000, month: value / 100 % 100, day: value % 100).isEmpty
    }

    func cell(_ value: SQLiteValue, isDate: Bool, timeZone: TimeZone) -> TableCell {
        switch value {
        case .nothing, .data: return .empty
        case let .text(text): return isDate ? Self.moment(text) ?? TableCell(text) : TableCell(text)
        case .whole, .real: break
        }
        guard let number = value.number else { return .empty }
        switch self {
        case .truth: return .truth(number == 1)
        case let .moments(start, parts, isDay) where number != 0:
            var seconds = Int((number / parts).rounded(.down)) + start * 86_400
            // A moment is told as the clock here has it. A day is the same one everywhere.
            if !isDay { seconds += timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(seconds))) }
            return Self.moment(seconds)
        // To the second: a day's parts don't come out even.
        case .julianDays where number != 0: return Self.moment(Int(((number - 2_440_587.5) * 86_400).rounded()))
        case .digits where number != 0: return .moment(year: Int(number) / 10_000, month: Int(number) / 100 % 100, day: Int(number) % 100)
        case .plain, .moments, .julianDays, .digits:
            if case let .whole(whole) = value { return .number(String(whole)) }
            return number.isFinite ? .number("\(number)") : TableCell(number > 0 ? "Infinity" : "-Infinity")
        }
    }

    private static func moment(_ seconds: Int) -> TableCell {
        let days = Int((Double(seconds) / 86_400).rounded(.down))
        return .moment(days: days, seconds: seconds - days * 86_400)
    }

    /// "2026-12-24", "2026-12-24 14:30:05.123" and "2026-12-24T14:30Z", which is how SQLite's functions and most apps write them. Nil for anything
    /// else, which stays as it's written.
    private static func moment(_ text: String) -> TableCell? {
        let text = text.trimmed
        guard text.utf8.count <= 40, let (days, seconds) = TableDate.parse(text), let days else { return nil }
        if seconds != nil {
            // After "2026-12-24 14:30".
            var rest = text.dropFirst(16)
            if rest.first == ":" { rest = rest.dropFirst(3) }
            if rest.first == "." { rest = rest.dropFirst().drop { $0.isASCII && $0.isNumber } }
            if rest.first == " " { rest = rest.dropFirst() }
            let isOffset = (rest.first == "+" || rest.first == "-") && (3...6).contains(rest.count) && rest.dropFirst().allSatisfy { $0 == ":" || ($0.isASCII && $0.isNumber) }
            guard rest.isEmpty || rest == "Z" || rest == "UTC" || isOffset else { return nil }
        } else if text.utf8.count != 10 {
            return nil
        }
        let cell = TableCell.moment(days: days, seconds: seconds ?? 0)
        return cell.isEmpty ? nil : cell
    }
}

/// Rows as SQLite has them, until it's clear what their columns are.
struct SQLiteRows {
    let columns: [SQLiteColumn]
    private var values: [[SQLiteValue]] = []
    private var cellCount = 0
    private var textSize = 0

    init(columns: [SQLiteColumn]) { self.columns = columns }

    var count: Int { values.count }

    /// Stops at what an import takes, so nothing more is kept until then.
    mutating func add(_ row: [SQLiteValue]) throws {
        for value in row {
            switch value {
            case .nothing, .data: continue
            case .whole, .real: textSize += 1
            case let .text(text):
                guard text.utf8.count <= TableLimits.cellText else { throw DatabaseError.tooLarge }
                textSize += text.utf8.count
            }
            cellCount += 1
        }
        guard cellCount <= TableLimits.cells, textSize <= TableLimits.text else { throw DatabaseError.tooLarge }
        values.append(row)
    }

    /// The table they make. They're gone afterwards: each is let go of as soon as it's in there.
    mutating func rows(isCoreData: Bool, timeZone: TimeZone, mostRows: Int?) throws -> DatabaseRows {
        let meanings = columns.indices.map { place in SQLiteMeaning.of(columns[place], values: values.lazy.map { $0[place] }, isCoreData: isCoreData) }
        // A column that's meant for pictures and has only text in it is read all the same.
        let kept = columns.indices.map { place in
            !values.contains { $0[place] == .data } && (!columns[place].isData || values.contains { $0[place] != .nothing })
        }
        var builder = try DatabaseTableBuilder(columns: zip(columns, kept).map { ($0.name, $1) }, mostRows: mostRows)
        for row in values.indices {
            try builder.add(columns.indices.map { place in kept[place] ? meanings[place].cell(values[row][place], isDate: columns[place].isDate, timeZone: timeZone) : .empty })
            values[row] = []
        }
        return builder.rows
    }
}
