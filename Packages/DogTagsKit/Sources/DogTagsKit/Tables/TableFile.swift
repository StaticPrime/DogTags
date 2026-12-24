import Foundation
import UniformTypeIdentifiers

/// The kinds of file records are imported from and exported to.
public enum TableFormat: String, Codable, CaseIterable, Sendable {
    case csv, tsv, xlsx, ods

    public var title: String {
        switch self {
        case .csv: "Comma-Separated Values (.csv)"
        case .tsv: "Tab-Separated Values (.tsv)"
        case .xlsx: "Excel Workbook (.xlsx)"
        case .ods: "OpenDocument Spreadsheet (.ods)"
        }
    }

    public var fileExtension: String { rawValue }

    /// The format a file's name says it is; plain text files (.txt) are read as whichever separator they use.
    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "csv", "txt": self = .csv
        case "tsv", "tab": self = .tsv
        case "xlsx", "xlsm": self = .xlsx
        case "ods": self = .ods
        default: return nil
        }
    }

    public var contentType: UTType {
        switch self {
        case .csv: .commaSeparatedText
        case .tsv: .tabSeparatedText
        case .xlsx: UTType(filenameExtension: "xlsx") ?? .spreadsheet
        case .ods: UTType(filenameExtension: "ods") ?? .spreadsheet
        }
    }
}

public enum TableFileError: Error, LocalizedError, Equatable, Sendable {
    /// Not a file of its format at all, or damaged past reading.
    case unreadable(TableFormat)
    /// Protected with a password.
    case encrypted
    /// Past the size DogTags reads.
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .unreadable(.csv), .unreadable(.tsv): "The file isn’t a text file, or it’s damaged."
        case .unreadable(.xlsx): "The file isn’t an Excel workbook (.xlsx), or it’s damaged."
        case .unreadable(.ods): "The file isn’t an OpenDocument spreadsheet (.ods), or it’s damaged."
        case .encrypted: "The file is protected with a password. Save a copy without one, then import that."
        case .tooLarge: "There’s too much in the table: DogTags reads and writes up to 200,000 rows and 1,000 columns."
        }
    }
}

/// Reads and writes tables: comma- and tab-separated text, Excel workbooks and OpenDocument spreadsheets. Only the cells'
/// values matter here: formulas are read as their last results, and formatting only to tell dates from numbers.
public enum TableFile {
    /// The sheets in a file, in order, hidden ones left out; there's always one at least. A text file has one, whichever of
    /// the two text formats it's said to be: its separator (a comma, a semicolon or a tab) is worked out from what's in it,
    /// and every cell is text, as it's written.
    ///
    /// Empty rows and cells after the last one with something in it are left out, so rows may be shorter than each other. In
    /// spreadsheets a date's time is left out, a time alone is text ("14:30"), yes-or-no cells are "TRUE" and "FALSE",
    /// errors are empty, and a number shown with zeros in front ("00123") is text, as it's shown. A formula that was never
    /// worked out has no result to read, and is empty.
    ///
    /// `encoding` says how a text file's characters are stored; without it, that's worked out (see `detectedEncoding`). With
    /// the wrong one the text comes out garbled, with U+FFFD for whatever can't be read, but nothing is thrown for it.
    /// Spreadsheets say it themselves, so it makes no difference to them.
    ///
    /// Throws a `TableFileError`, and takes time in proportion to the file: read large ones off the main thread.
    public static func read(_ data: Data, format: TableFormat, encoding: TableEncoding? = nil) throws -> [DataTable] {
        do {
            let tables = switch format {
            case .csv, .tsv: [try TableText.read(data, encoding: encoding)]
            case .xlsx: try XLSXReader.read(data)
            case .ods: try ODSReader.read(data)
            }
            // Every sheet hidden: there's nothing to choose from.
            guard !tables.isEmpty else { throw TableFileError.unreadable(format) }
            return tables
        } catch {
            throw friendly(error, format: format)
        }
    }

    /// How a text file's characters are stored, as `read` works it out; nil for a file that isn't text, such as a workbook.
    /// With only a few names in a file it can be wrong, so let people choose another when they see it is.
    public static func detectedEncoding(of data: Data) -> TableEncoding? {
        data.count <= TableLimits.fileSize ? TableTextEncoding.detect(data) : nil
    }

    /// A file with this one sheet, its first row in bold and its columns wide enough to read. Dates and numbers are written as
    /// real ones in spreadsheets, and everything else as text; so is a "number" that would change by becoming one, such as
    /// "007" or anything past 15 digits, and a date before 1900 in an Excel workbook.
    ///
    /// Values are written exactly as they are, also in text files, where a spreadsheet app may take one that starts with "=",
    /// "+", "-" or "@" for a formula. The usual guard, an apostrophe in front, would become part of the value: phone numbers
    /// ("+351 …") and handles ("@ana") would come back changed when the file is imported again, or go wrong in whatever else
    /// reads it. The spreadsheet formats don't have the problem, since they say which cells are text.
    ///
    /// Text files have numbers with a decimal comma where `locale` writes one, as its spreadsheet apps write and read them:
    /// "1.234" would be taken for over a thousand there.
    ///
    /// Line breaks are written as "\n". Only characters nobody sees can be left out: NUL in text files, and in OpenDocument
    /// spreadsheets, which can't hold them, control characters other than tabs and line breaks.
    ///
    /// Throws `TableFileError.tooLarge` for a table that `read` wouldn't take back, or with a cell of more than 32,767
    /// characters in an Excel workbook, which can't hold it.
    public static func write(_ table: DataTable, format: TableFormat, locale: Locale = .current) throws -> Data {
        do {
            // Building it again checks its size, and leaves out what's empty at the ends.
            var builder = TableBuilder()
            var budget = TableBudget()
            for (row, cells) in table.rows.enumerated() {
                for (column, cell) in cells.enumerated() { try builder.set(cell, row: row, column: column, budget: &budget) }
            }
            let table = DataTable(name: table.name, rows: builder.rows)
            return switch format {
            case .csv, .tsv: try TableText.write(table, format: format, locale: locale)
            case .xlsx: try XLSXWriter.write(table)
            case .ods: try ODSWriter.write(table)
            }
        } catch {
            throw friendly(error, format: format)
        }
    }

    private static func friendly(_ error: Error, format: TableFormat) -> TableFileError {
        if let error = error as? TableFileError { return error }
        return error as? ZipError == .tooLarge ? .tooLarge : .unreadable(format)
    }
}
