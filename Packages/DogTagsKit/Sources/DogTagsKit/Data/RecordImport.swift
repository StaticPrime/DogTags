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
    /// A row whose value for `matching` is a record's updates that record; other rows are added. Values are the same whatever
    /// their case and the spaces in them, and numbers and serial numbers however they're written. With `removesMissing`,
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
    /// Values kept as they were typed because they aren't the date or number their field holds ("Row 12: “soon” isn’t a date."),
    /// and rows or records left out because others share their key.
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
    /// Whether a table's first row looks like its columns' names.
    public static func looksLikeHeader(_ table: DataTable, context: ValueContext = ValueContext()) -> Bool {
        ColumnReading(table, context: context).looksLikeHeader
    }

    /// The fields a table's columns should go into: `data`'s fields whose names match the headers (allowing for case, spaces
    /// and punctuation), and new fields for the rest, each of the kind its values look like. The new fields are returned, not
    /// added. Empty columns are left out, and so are columns named like a computed field, which is never filled in.
    public static func suggestion(for table: DataTable, hasHeader: Bool, data: BadgeData,
                                  context: ValueContext = ValueContext()) -> (columns: [ColumnMapping], newFields: [DataField]) {
        ColumnReading(table, context: context).suggestion(hasHeader: hasHeader, data: data)
    }

    /// Brings a table's rows into `data`, whose fields already include the ones mapped to. An empty cell empties its field,
    /// but a record always keeps its serial number, and new records are given the next where the file has none.
    @discardableResult
    public static func apply(_ table: DataTable, options: ImportOptions, to data: inout BadgeData, context: ValueContext = ValueContext()) -> ImportResult {
        var run = ImportRun(table, options: options, data: data, context: context)
        run.apply(to: &data)
        return run.result
    }

    /// The options with each column found again by its header, after a linked file's columns have moved. Nil when a mapped
    /// column is gone.
    public static func realigned(_ options: ImportOptions, to table: DataTable) -> ImportOptions? {
        let headers = table.rows.first ?? [], width = table.columnCount
        guard options.hasHeader else {
            return options.columns.allSatisfy { (0..<width).contains($0.column) } ? options : nil
        }
        /// The columns whose headers are `header`: exactly, or failing that, allowing for punctuation.
        func columns(named header: String) -> [Int] {
            let key = BadgeData.key(for: header)
            let same = headers.indices.filter { BadgeData.key(for: headers[$0].text) == key }
            let plain = FieldNames.plain(header)
            guard same.isEmpty, !plain.isEmpty else { return same }
            return headers.indices.filter { FieldNames.plain(headers[$0].text) == plain }
        }
        var options = options, found: [String: [Int]] = [:], used = Set<Int>()
        // Columns that share a header are told apart by their order.
        for place in options.columns.indices.sorted(by: { options.columns[$0].column < options.columns[$1].column }) {
            let mapping = options.columns[place], header = mapping.header?.trimmed ?? ""
            if header.isEmpty {
                // A column with no name can only be where it was.
                guard (0..<width).contains(mapping.column), table[0, mapping.column].text.trimmed.isEmpty else { return nil }
                continue
            }
            let key = BadgeData.key(for: header)
            var places = found[key] ?? columns(named: header)
            // Two names can be alike ("Email" and "E-mail") when only one of their columns is left.
            guard !places.isEmpty, used.insert(places[0]).inserted else { return nil }
            options.columns[place].column = places.removeFirst()
            found[key] = places
        }
        return options
    }

    /// Records as a table, the fields' names in its first row. Computed fields are worked out; pictures are their files'
    /// names.
    public static func table(of records: [BadgeRecord], in data: BadgeData, context: ValueContext = ValueContext()) -> DataTable {
        let index = FieldIndex.index(for: data.fields)
        let rows = records.map { record in
            let reader = RecordReader(index, record: record, context: context)
            return data.fields.indices.map { cell(for: $0, reader: reader) }
        }
        return DataTable(rows: [data.fields.map { TableCell($0.name) }] + rows)
    }

    private static func cell(for index: Int, reader: RecordReader) -> TableCell {
        let field = reader.index.fields[index]
        if field.kind == .picture {
            guard let picture = reader.record.pictures[field.id] else { return .empty }
            return TableCell(picture.originalName ?? picture.asset.rawValue)
        }
        let value = reader.value(index)
        if value.isEmpty { return .empty }
        if reader.isDate(index) { return TableCell(value, kind: CivilDate(stored: value) == nil ? .text : .date) }
        // A number a spreadsheet would round, or take the zeros off, stays text.
        if field.kind == .number, let number = reader.number(from: value), number.digitCount <= 15, !hasLeadingZeros(value) {
            // In a text file, "1.234" would be read back as over a thousand where points separate groups: "1,234" is kept.
            if reader.number(from: number.text) == number { return TableCell(number.text, kind: .number) }
        }
        return TableCell(value)
    }

    /// Whether a number is written with zeros in front that it would lose as one: "007", but not "0.5".
    static func hasLeadingZeros(_ text: String) -> Bool {
        let digits = text.trimmed.drop { $0 == "-" || $0 == "+" }
        return digits.first == "0" && digits.dropFirst().first?.isNumber == true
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
