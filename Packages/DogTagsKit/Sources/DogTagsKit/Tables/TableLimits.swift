import Foundation

/// What reading a table may cost, so a crafted file can't run the Mac out of memory or time. Writing keeps to the same
/// limits, so whatever DogTags exports it can import again.
enum TableLimits {
    static let rows = 200_000
    static let columns = 1_000
    /// The most cells all of a file's sheets may hold together, counting the empty ones before the last in each row, and the
    /// empty rows before the last in each sheet as one each.
    static let cells = 5_000_000
    /// The most text all of a file's cells may hold together, in bytes.
    static let text = 128 << 20
    /// The most text one cell may hold, in bytes.
    static let cellText = 1 << 20
    static let sheets = 1_000
    /// The largest text file read, in bytes.
    static let fileSize = 256 << 20
    /// The most XML elements read from a sheet, and from any other part of a spreadsheet.
    static let sheetElements = 30_000_000
    static let partElements = 2_000_000
    /// The most attributes one element may have: many times what any has. The parser compares each with all the others.
    static let attributes = 1_000
}

extension ZipLimits {
    /// For spreadsheets: rows that are all alike deflate as far as DEFLATE goes, so the sizes alone set the limit.
    static let tables = ZipLimits(entryCount: 20_000, entrySize: 256 << 20, totalSize: 512 << 20, compressionRatio: 1_100,
                                  ratioFloor: 1 << 20)
}

/// The cells and text a file's sheets may still hold.
struct TableBudget {
    private var cells = TableLimits.cells
    private var text = TableLimits.text

    mutating func spend(cells: Int = 0, text: Int = 0) throws {
        guard cells <= self.cells, text <= self.text else { throw TableFileError.tooLarge }
        self.cells -= cells
        self.text -= text
    }
}

/// Gathers a sheet's cells, in any order. Only cells with something in them count, so the empty rows and columns after
/// the last one are left out however many a file has.
struct TableBuilder {
    private(set) var rows: [[TableCell]] = []

    mutating func set(_ cell: TableCell, row: Int, column: Int, budget: inout TableBudget) throws {
        guard !cell.isEmpty else { return }
        let size = cell.text.utf8.count
        guard (0..<TableLimits.rows).contains(row), (0..<TableLimits.columns).contains(column), size <= TableLimits.cellText else {
            throw TableFileError.tooLarge
        }
        if row >= rows.count {
            // The empty rows passed over take room too.
            try budget.spend(cells: row - rows.count)
            rows.append(contentsOf: repeatElement([], count: row - rows.count + 1))
        }
        let missing = column - rows[row].count + 1
        try budget.spend(cells: max(missing, 0), text: size)
        guard missing > 0 else {
            rows[row][column] = cell
            return
        }
        if missing > 1 { rows[row].append(contentsOf: repeatElement(.empty, count: missing - 1)) }
        rows[row].append(cell)
    }
}
