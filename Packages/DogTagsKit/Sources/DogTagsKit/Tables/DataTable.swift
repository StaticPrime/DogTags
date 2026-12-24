import Foundation

/// A sheet of a spreadsheet, or a text file's rows, as records are imported from it and exported to it.
public struct DataTable: Hashable, Sendable {
    /// The sheet's name; "" for a text file.
    public var name: String
    /// Rows may be shorter than the widest: a missing cell reads as empty.
    public var rows: [[TableCell]]

    public init(name: String = "", rows: [[TableCell]] = []) {
        self.name = name
        self.rows = rows
    }

    /// How many columns the widest row has.
    public var columnCount: Int { rows.reduce(0) { max($0, $1.count) } }

    /// The cell at a row and column, empty when there's none.
    public subscript(row: Int, column: Int) -> TableCell {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return .empty }
        return rows[row][column]
    }
}

/// A cell's value as text, and what it is.
public struct TableCell: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case text, number, date
    }

    /// A date is "2026-12-24"; a number is its shortest exact form, "1250.5"; anything else is as it's written. Zeros at
    /// the front of text ("007") are kept.
    public var text: String
    public var kind: Kind

    public init(_ text: String, kind: Kind = .text) {
        self.text = text
        self.kind = kind
    }

    public static let empty = TableCell("")
    public var isEmpty: Bool { text.isEmpty }
}
