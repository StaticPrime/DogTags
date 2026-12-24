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
        case let .unreadable(format): "The file isn’t a \(format.title) file, or it’s damaged."
        case .encrypted: "The file is protected with a password. Save a copy without one, then import that."
        case .tooLarge: "The file is too large to import."
        }
    }
}

/// Reads and writes tables: comma- and tab-separated text, Excel workbooks and OpenDocument spreadsheets. Only the cells'
/// values matter here: formulas are read as their last results, and formatting only to tell dates from numbers.
public enum TableFile {
    /// PLACEHOLDER (tables worker): the sheets in a file, in order, hidden ones left out. A text file has one.
    public static func read(_ data: Data, format: TableFormat) throws -> [DataTable] {
        throw TableFileError.unreadable(format)
    }

    /// PLACEHOLDER (tables worker): a file with this one sheet.
    public static func write(_ table: DataTable, format: TableFormat) throws -> Data {
        Data()
    }
}
