import Foundation

/// Reads and writes comma- and tab-separated text (RFC 4180, leniently).
enum TableText {
    private static let quote = UInt8(ascii: "\""), carriageReturn = UInt8(ascii: "\r"), lineFeed = UInt8(ascii: "\n")
    private static let comma = UInt8(ascii: ","), semicolon = UInt8(ascii: ";"), tab = UInt8(ascii: "\t")
    private typealias Bytes = UnsafeBufferPointer<UInt8>

    // MARK: Reading

    /// The rows of a text file, every cell just as it's written. Quoted fields may hold separators, doubled quotes and
    /// line breaks, which become "\n". A quote that's never closed is an ordinary character, so one stray quote can't
    /// swallow the rows after it.
    static func read(_ data: Data, encoding: TableEncoding? = nil) throws -> DataTable {
        guard data.count <= TableLimits.fileSize else { throw TableFileError.tooLarge }
        guard var text = TableTextEncoding.decode(data, as: encoding) else { throw MalformedTablePart() }
        return try text.withUTF8 { bytes in
            let declared = declaredSeparator(in: bytes)
            return try table(in: bytes, from: declared?.start ?? 0, separator: declared?.separator ?? likelySeparator(in: bytes))
        }
    }

    private static func table(in bytes: Bytes, from start: Int, separator: UInt8) throws -> DataTable {
        var builder = TableBuilder()
        var budget = TableBudget()
        var row = 0, column = 0, index = start
        func isEnd(_ byte: UInt8) -> Bool { byte == separator || byte == lineFeed || byte == carriageReturn }
        while index < bytes.count {
            var field = ""
            if bytes[index] == quote, let close = closingQuote(in: bytes, of: index) {
                field = unquoted(Bytes(rebasing: bytes[(index + 1)..<close]))
                index = close + 1
            }
            // The whole of a plain field, or whatever follows a closing quote.
            let rest = index
            while index < bytes.count, !isEnd(bytes[index]) { index += 1 }
            if index > rest { field += String(decoding: Bytes(rebasing: bytes[rest..<index]), as: UTF8.self) }
            try builder.set(TableCell(field), row: row, column: column, budget: &budget)

            guard index < bytes.count else { break }
            if bytes[index] == separator {
                column += 1
            } else {
                if bytes[index] == carriageReturn, index + 1 < bytes.count, bytes[index + 1] == lineFeed { index += 1 }
                row += 1
                column = 0
            }
            index += 1
        }
        return DataTable(rows: builder.rows)
    }

    /// Where the quote that closes the one at `open` is; nil when there's none. (That sends the search to the end of the
    /// file only once: with no quote left on its own, every later one is closed by its neighbor.)
    private static func closingQuote(in bytes: Bytes, of open: Int) -> Int? {
        var index = open + 1
        while index < bytes.count {
            if bytes[index] == quote {
                guard index + 1 < bytes.count, bytes[index + 1] == quote else { return index }
                index += 1
            }
            index += 1
        }
        return nil
    }

    /// A quoted field's text: doubled quotes as one, and every kind of line break as "\n".
    private static func unquoted(_ bytes: Bytes) -> String {
        guard bytes.contains(where: { $0 == quote || $0 == carriageReturn }) else { return String(decoding: bytes, as: UTF8.self) }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            let next = index + 1 < bytes.count ? bytes[index + 1] : 0
            result.append(byte == carriageReturn ? lineFeed : byte)
            index += (byte == quote && next == quote) || (byte == carriageReturn && next == lineFeed) ? 2 : 1
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// The separator named in a first line of its own ("sep=;"), as some spreadsheet apps write, and where the rows start.
    private static func declaredSeparator(in bytes: Bytes) -> (separator: UInt8, start: Int)? {
        guard bytes.count >= 5, String(decoding: bytes[..<4], as: UTF8.self).lowercased() == "sep=" else { return nil }
        let separator = bytes[4]
        let isPunctuation = separator == tab || (0x21...0x2F).contains(separator) || (0x3A...0x40).contains(separator)
            || separator == UInt8(ascii: "|") || separator == UInt8(ascii: "^")
        guard isPunctuation, separator != quote else { return nil }
        guard bytes.count > 5 else { return (separator, 5) }
        if bytes[5] == lineFeed { return (separator, 6) }
        guard bytes[5] == carriageReturn else { return nil }
        return (separator, bytes.count > 6 && bytes[6] == lineFeed ? 7 : 6)
    }

    /// The separator the first rows are written with: the one that cuts most of them into the same number of columns.
    /// Commas are in ordinary text and in numbers ("1,5") more than semicolons are, and tabs hardly ever are, so a tie
    /// goes to the rarer one; and one that's missing from the first row, which usually names the columns, is unlikely.
    private static func likelySeparator(in bytes: Bytes) -> UInt8 {
        let candidates: [(byte: UInt8, weight: Double)] = [(comma, 1), (semicolon, 1.1), (tab, 1.5)]
        let rows = separatorCounts(in: bytes, candidates: candidates.map(\.byte), rowLimit: 200)
        guard let first = rows.first else { return comma }
        var best = (separator: comma, score: 0.0)
        for (position, candidate) in candidates.enumerated() {
            var frequencies: [Int: Int] = [:]
            for row in rows where row[position] > 0 { frequencies[row[position], default: 0] += 1 }
            guard let usual = frequencies.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) else { continue }
            let agreement = Double(usual.value) / Double(rows.count)
            let columns = Double(usual.key + 1)
            let score = agreement * (1 - 1 / columns) * candidate.weight * (first[position] > 0 ? 1 : 0.5)
            if score > best.score { best = (candidate.byte, score) }
        }
        return best.separator
    }

    /// How many of each candidate are outside quotes in each of the first rows, leaving out the rows with nothing else.
    private static func separatorCounts(in bytes: Bytes, candidates: [UInt8], rowLimit: Int) -> [[Int]] {
        var rows: [[Int]] = []
        var counts = [Int](repeating: 0, count: candidates.count)
        var hasText = false, startsField = true
        var index = 0
        func endRow() {
            if hasText { rows.append(counts) }
            counts = [Int](repeating: 0, count: candidates.count)
            hasText = false
            startsField = true
        }
        while index < bytes.count, rows.count < rowLimit {
            let byte = bytes[index]
            if byte == lineFeed || byte == carriageReturn {
                endRow()
            } else if let position = candidates.firstIndex(of: byte) {
                counts[position] += 1
                startsField = true
            } else {
                if byte == quote, startsField, let close = closingQuote(in: bytes, of: index) { index = close }
                hasText = true
                startsField = false
            }
            index += 1
        }
        if rows.count < rowLimit { endRow() }
        return rows
    }

    // MARK: Writing

    /// Comma-separated text as UTF-8 with a byte order mark, without which spreadsheet apps take accents for something
    /// else; tab-separated text without one, since the tools that read it take the mark for part of the first column's name.
    static func write(_ table: DataTable, format: TableFormat, locale: Locale) throws -> Data {
        let separator = format == .tsv ? tab : comma, hasDecimalComma = locale.decimalSeparator == ","
        let columns = table.columnCount
        var bytes: [UInt8] = format == .tsv ? [] : [0xEF, 0xBB, 0xBF]
        for (index, row) in table.rows.enumerated() {
            for column in 0..<columns {
                if column > 0 { bytes.append(separator) }
                guard column < row.count else { continue }
                var text = row[column].text
                if hasDecimalComma, row[column].kind == .number, ExactNumber(stored: text) != nil { text = text.replacingOccurrences(of: ".", with: ",") }
                append(text, isFirst: index == 0 && column == 0, to: &bytes)
            }
            bytes.append(contentsOf: [carriageReturn, lineFeed])
        }
        guard bytes.count <= TableLimits.fileSize else { throw TableFileError.tooLarge }
        return Data(bytes)
    }

    /// Adds a field, in quotes only when it would be read back as something else without them. That's so for any of the
    /// separators, not just the file's own, since apps guess which one a file uses.
    private static func append(_ text: String, isFirst: Bool, to bytes: inout [UInt8]) {
        let needsQuotes = text.utf8.contains { byte in
            byte == comma || byte == semicolon || byte == tab || byte == quote || byte == lineFeed || byte == carriageReturn
        }
            || text.utf8.first == 0x20 || text.utf8.last == 0x20
            // At the start of the file, a line naming the separator, or a byte order mark.
            || (isFirst && (text.lowercased().hasPrefix("sep=") || text.unicodeScalars.first == "\u{FEFF}"))
        if needsQuotes { bytes.append(quote) }
        // Text files with NUL in them aren't taken for text.
        for byte in text.utf8 where byte != 0 {
            if byte == quote { bytes.append(quote) }
            bytes.append(byte)
        }
        if needsQuotes { bytes.append(quote) }
    }
}
