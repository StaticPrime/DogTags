import Foundation

/// Names that spreadsheet apps accept for a sheet.
enum TableSheetName {
    /// `name` without the characters they refuse, cut to `longest` UTF-16 units; "Sheet1" when nothing is left.
    static func valid(_ name: String, longest: Int) -> String {
        var scalars = Array(name.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0xFFFE && scalar.value != 0xFFFF && !"[]:*?/\\".unicodeScalars.contains(scalar)
        })
        // Quotes and spaces inside are fine, but not around the name.
        let isTrimmed: (Unicode.Scalar) -> Bool = { $0 == "'" || $0.properties.isWhitespace }
        while let first = scalars.first, isTrimmed(first) { scalars.removeFirst() }
        var result = ""
        for character in String(String.UnicodeScalarView(scalars)) {
            guard result.utf16.count + character.utf16.count <= longest else { break }
            result.append(character)
        }
        while let last = result.unicodeScalars.last, isTrimmed(last) { result.unicodeScalars.removeLast() }
        // One app keeps "History" for itself.
        return result.isEmpty || result.lowercased() == "history" ? "Sheet1" : result
    }
}

extension DataTable {
    /// How many cells the rows hold, empty ones included.
    var cellCount: Int { rows.reduce(0) { $0 + $1.count } }

    /// How wide each column should be to show most of what's in it, in digits of the standard font.
    var columnWidths: [Int] {
        var widths = [Int](repeating: 0, count: columnCount)
        for row in rows.prefix(1_000) {
            for (column, cell) in row.enumerated() {
                let longestLine = cell.text.unicodeScalars.split(separator: "\n").map(\.count).max() ?? 0
                widths[column] = max(widths[column], longestLine)
            }
        }
        return widths.map { min(max($0 + 2, 11), 60) }
    }
}

extension TableCell {
    /// Whether the text is a date and nothing more, "2026-12-24".
    var isWholeDate: Bool {
        guard text.utf8.count == 10, let date = TableDate.parse(text) else { return false }
        return date.days != nil && date.seconds == nil
    }
}
