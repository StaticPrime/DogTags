import Foundation

/// How a table's rows become records.
public struct ImportOptions: Hashable, Sendable {
    /// Whether the first row names the columns.
    public var hasHeader: Bool
    /// Where each column goes, by the column's number. Columns not listed are left out.
    public var columns: [ColumnMapping]
    public var mode: ImportMode

    public init(hasHeader: Bool = true, columns: [ColumnMapping] = [], mode: ImportMode = .add) {
        self.hasHeader = hasHeader
        self.columns = columns
        self.mode = mode
    }
}

/// A column and the field it goes into.
public struct ColumnMapping: Hashable, Codable, Sendable {
    /// Counting from 0.
    public var column: Int
    /// The column's name when the mapping was made, so a linked file's columns are found again after they move.
    public var header: String?
    public var field: FieldID

    public init(column: Int, header: String? = nil, field: FieldID) {
        self.column = column
        self.header = header
        self.field = field
    }
}

public enum ImportMode: Hashable, Sendable {
    /// Every row is a new record.
    case add
    /// A row whose value for `matching` is a record's updates that record; other rows are added. With `removesMissing`,
    /// records no row matches are deleted. Pictures, and fields no column goes into, are kept.
    case update(matching: FieldID, removesMissing: Bool)
    /// The rows take the place of every record.
    case replace
}

/// What an import did.
public struct ImportResult: Hashable, Sendable {
    public var added: Int
    public var updated: Int
    public var unchanged: Int
    public var removed: Int
    /// Rows with nothing in any of the columns imported.
    public var skipped: Int
    /// Values kept as they were typed because they aren't the date or number their field holds: "Row 12: “soon” isn’t a date."
    public var warnings: [String]

    public init(added: Int = 0, updated: Int = 0, unchanged: Int = 0, removed: Int = 0, skipped: Int = 0, warnings: [String] = []) {
        self.added = added
        self.updated = updated
        self.unchanged = unchanged
        self.removed = removed
        self.skipped = skipped
        self.warnings = warnings
    }
}

/// Bringing tables' rows in as records, and writing records out as a table.
public enum RecordImport {
    /// PLACEHOLDER (data worker): whether a table's first row looks like its columns' names.
    public static func looksLikeHeader(_ table: DataTable) -> Bool { true }

    /// PLACEHOLDER (data worker): the fields a table's columns should go into: `data`'s fields whose names match the headers
    /// (allowing for case, spaces and punctuation), and new fields for the rest, each of the kind its values look like. The new
    /// fields are returned, not added.
    public static func suggestion(for table: DataTable, hasHeader: Bool, data: BadgeData) -> (columns: [ColumnMapping], newFields: [DataField]) {
        ([], [])
    }

    /// PLACEHOLDER (data worker): brings a table's rows into `data`, whose fields already include the ones mapped to.
    @discardableResult
    public static func apply(_ table: DataTable, options: ImportOptions, to data: inout BadgeData, context: ValueContext = ValueContext()) -> ImportResult {
        ImportResult()
    }

    /// PLACEHOLDER (data worker): the options with each column found again by its header, after a linked file's columns have
    /// moved. Nil when a mapped column is gone.
    public static func realigned(_ options: ImportOptions, to table: DataTable) -> ImportOptions? { options }

    /// PLACEHOLDER (data worker): records as a table, the fields' names in its first row. Computed fields are worked out;
    /// pictures are their files' names.
    public static func table(of records: [BadgeRecord], in data: BadgeData, context: ValueContext = ValueContext()) -> DataTable { DataTable() }
}

/// Finding whose picture each file is, by its name.
public enum PictureMatching {
    public struct Match: Hashable, Sendable {
        /// The file's place in the names given.
        public var file: Int
        /// The record it belongs to; nil when no record, or more than one, fits.
        public var record: RecordID?

        public init(file: Int, record: RecordID?) {
            self.file = file
            self.record = record
        }
    }

    /// PLACEHOLDER (data worker): matches files to records by comparing their names (without extensions) with the records'
    /// values: an ID number, "Ana Silva", "silva_ana", "Silva, Ana 2"; a field that itself holds file names counts too. A
    /// name that could be two people's matches neither.
    public static func match(_ fileNames: [String], to data: BadgeData, context: ValueContext = ValueContext()) -> [Match] {
        fileNames.indices.map { Match(file: $0, record: nil) }
    }
}

// MARK: Reading and writing

extension ImportOptions: Codable {
    private enum CodingKeys: String, CodingKey { case hasHeader, columns, mode }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(hasHeader: container.decode(.hasHeader, or: true), columns: container.decodeLossyArray(.columns),
                  mode: container.decode(.mode, or: .add))
    }
}

extension ImportMode: Codable {
    private enum CodingKeys: String, CodingKey { case type, matching, removesMissing }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "update":
            self = .update(matching: try container.decode(FieldID.self, forKey: .matching),
                           removesMissing: container.decode(.removesMissing, or: false))
        case "replace": self = .replace
        default: self = .add
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .add: try container.encode("add", forKey: .type)
        case let .update(matching, removesMissing):
            try container.encode("update", forKey: .type)
            try container.encode(matching, forKey: .matching)
            try container.encode(removesMissing, forKey: .removesMissing)
        case .replace: try container.encode("replace", forKey: .type)
        }
    }
}
