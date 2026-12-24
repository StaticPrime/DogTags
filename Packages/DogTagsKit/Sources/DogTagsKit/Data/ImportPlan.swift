import Foundation

/// A table on its way into a badge's records, while it's being decided where each column goes: what an import sheet shows and
/// changes. It starts out with the likeliest choices. Nothing changes in the badge until `apply`'s result is put there.
///
/// Making one, and applying it, take time in proportion to the table: do both off the main thread for a large one.
public struct ImportPlan: Sendable {
    /// Where a column goes.
    public enum Destination: Hashable, Sendable {
        case nowhere
        /// A field the badge has.
        case field(FieldID)
        /// A field to add for it.
        case newField(DataField)
    }

    public struct Column: Identifiable, Hashable, Sendable {
        /// The column's place in the table, from 0.
        public let id: Int
        /// Its heading; "" when it has none.
        public let header: String
        /// Its first few values that differ.
        public let samples: [String]
        public fileprivate(set) var destination: Destination
        /// The new field it would go into.
        fileprivate var proposal: DataField

        /// What to call it: its heading, or "Column 3".
        public var title: String { header.isEmpty ? "Column \(id + 1)" : header }

        /// The field it goes into, new or not.
        public var field: FieldID? {
            switch destination {
            case .nowhere: nil
            case let .field(id): id
            case let .newField(field): field.id
            }
        }
    }

    public let table: DataTable
    /// The badge's data as it is.
    public let data: BadgeData
    /// Whether the first row names the columns.
    public let hasHeader: Bool
    /// The columns with anything in them.
    public private(set) var columns: [Column]
    /// Whether a row whose value for `key` is a record's updates that record. Otherwise every row is a new record.
    public var updates: Bool
    /// The field that says whose row is whose.
    public var key: FieldID?
    /// The field a linked file's rows were matched by, while no column goes into it.
    private var earlierKey: FieldID?
    /// Whether records no row is about are deleted, when `updates` is on.
    public var removesMissing = false

    /// The kinds of field a column can become.
    public static let newKinds: [FieldKind] = [.text, .number, .date, .serial]
    private static let sampleCount = 3
    /// How many rows are gone through for a column's samples.
    private static let sampleRows = 1_000
    /// How many rows are gone through to find the field that tells people apart.
    private static let keyRows = 5_000

    /// The likeliest plan for a table. `hasHeader` nil works out whether it has headings.
    public init(_ table: DataTable, data: BadgeData, hasHeader: Bool? = nil, context: ValueContext = ValueContext()) {
        let hasHeader = hasHeader ?? RecordImport.looksLikeHeader(table, context: context)
        let suggested = RecordImport.suggestion(for: table, hasHeader: hasHeader, data: data, context: context)
        // What each column would be as a new field, for the ones that have a field already too.
        let fresh = RecordImport.suggestion(for: table, hasHeader: hasHeader, data: BadgeData(), context: context)
        self.table = table
        self.data = data
        self.hasHeader = hasHeader
        let destinations = Dictionary(suggested.columns.map { ($0.column, $0.field) }, uniquingKeysWith: { first, _ in first })
        columns = zip(fresh.columns, fresh.newFields).map { mapping, proposal in
            var destination = Destination.nowhere, proposal = proposal
            if let field = destinations[mapping.column] {
                if let new = suggested.newFields.first(where: { $0.id == field }) {
                    destination = .newField(new)
                    proposal = new
                } else {
                    destination = .field(field)
                }
            }
            return Column(id: mapping.column, header: hasHeader ? table[0, mapping.column].text.trimmed.shortened(to: 80) : "",
                          samples: Self.samples(of: mapping.column, in: table, from: hasHeader ? 1 : 0), destination: destination, proposal: proposal)
        }
        updates = false
        key = suggestedKey
        updates = key.map { hasRecordsInTable($0, context: context) } ?? false
    }

    /// The plan for a linked file whose columns aren't the ones it was linked with: the ones that are still there go where they
    /// did, and others only where a field has their name.
    public init(_ table: DataTable, data: BadgeData, keeping options: ImportOptions, context: ValueContext = ValueContext()) {
        self.init(table, data: data, hasHeader: options.hasHeader, context: context)
        var free = Set(columns.indices), used = Set<FieldID>(), kept: [Int: FieldID] = [:]
        for mapping in options.columns where data.field(id: mapping.field)?.kind.isTyped == true {
            let header = mapping.header?.trimmed ?? ""
            func isSame(_ column: Column) -> Bool {
                guard !header.isEmpty else { return column.header.isEmpty && column.id == mapping.column }
                return BadgeData.key(for: column.header) == BadgeData.key(for: header) || FieldNames.Meaning(column.header).hasSameName(as: FieldNames.Meaning(header))
            }
            guard let place = columns.indices.first(where: { free.contains($0) && isSame(columns[$0]) }) else { continue }
            free.remove(place)
            kept[place] = mapping.field
            used.insert(mapping.field)
        }
        for place in columns.indices {
            if let field = kept[place] {
                columns[place].destination = .field(field)
            } else if case let .field(field) = columns[place].destination, used.insert(field).inserted {
                continue
            } else {
                columns[place].destination = .nowhere
            }
        }
        if case let .update(matching, removes) = options.mode {
            updates = true
            removesMissing = removes
            key = columns.contains { $0.field == matching } ? matching : nil
            if key == nil { earlierKey = matching }
        }
    }

    private static func samples(of column: Int, in table: DataTable, from start: Int) -> [String] {
        var samples: [String] = []
        for row in table.rows.dropFirst(start).prefix(sampleRows) where row.count > column {
            let text = row[column].text.shortened(to: 40)
            guard !text.isEmpty, !samples.contains(text) else { continue }
            samples.append(text)
            if samples.count == sampleCount { break }
        }
        return samples
    }

    // MARK: Choosing

    /// How many rows there are, headings aside.
    public var rowCount: Int { max(table.rows.count - (hasHeader ? 1 : 0), 0) }

    /// Leaves a column out.
    public mutating func leaveOut(column id: Int) { edit(id) { $0.destination = .nowhere } }

    /// Puts a column in a field the badge has.
    public mutating func send(column id: Int, to field: FieldID) {
        guard data.field(id: field)?.kind.isTyped == true else { return }
        edit(id) { $0.destination = .field(field) }
    }

    /// Makes a new field of a kind for a column. It keeps its name when it was already going into one; otherwise it's named after
    /// the column.
    public mutating func send(column id: Int, toNewFieldOf kind: FieldKind) {
        guard Self.newKinds.contains(kind), let place = columns.firstIndex(where: { $0.id == id }) else { return }
        var name = columns[place].proposal.name
        if case let .newField(field) = columns[place].destination { name = field.name } else { name = unusedName(name, for: id) }
        let serial = kind == .serial ? SerialFormat(continuing: values(of: id)) : nil
        // The same id whatever the kind, so the choice of a field to match by isn't lost.
        edit(id) { $0.destination = .newField(DataField(id: $0.proposal.id, name: name, kind: kind, serial: serial)) }
    }

    /// Names the new field a column goes into.
    public mutating func rename(column id: Int, to name: String) {
        edit(id) { column in
            guard case var .newField(field) = column.destination else { return }
            field.name = name
            column.destination = .newField(field)
        }
    }

    private mutating func edit(_ id: Int, _ change: (inout Column) -> Void) {
        guard let place = columns.firstIndex(where: { $0.id == id }) else { return }
        change(&columns[place])
        if let key, !keyChoices.contains(where: { $0.id == key }) { self.key = suggestedKey }
        if key == nil, let earlierKey, column(for: earlierKey) != nil { key = earlierKey }
    }

    private func column(for field: FieldID) -> Column? { columns.first { $0.field == field } }

    private func unusedName(_ name: String, for column: Int) -> String {
        let others = newFields(besides: column)
        func isTaken(_ name: String) -> Bool {
            data.field(named: name) != nil || others.contains { BadgeData.key(for: $0.name) == BadgeData.key(for: name) }
        }
        guard isTaken(name) else { return name }
        return (2...(data.fields.count + others.count + 2)).lazy.map { "\(name) \($0)" }.first { !isTaken($0) } ?? name
    }

    private func newFields(besides column: Int? = nil) -> [DataField] {
        columns.compactMap { if case let .newField(field) = $0.destination, $0.id != column { field } else { nil } }
    }

    /// The fields there will be: the badge's, then the new ones, in the columns' order.
    public var fields: [DataField] { data.fields + newFields() }

    private func values(of column: Int) -> [String] { table.rows.dropFirst(hasHeader ? 1 : 0).map { $0.count > column ? $0[column].text.trimmed : "" } }

    /// The fields rows can be matched by: every one a column goes into.
    public var keyChoices: [DataField] {
        let filled = Set(columns.compactMap(\.field))
        return fields.filter { filled.contains($0.id) }
    }

    /// The field that tells people apart the best: an ID number, a serial number, an email address, or a name nobody shares.
    private var suggestedKey: FieldID? {
        var best: (rank: Int, field: FieldID)?
        for field in keyChoices where field.kind != .date {
            let rank: Int, isName: Bool
            switch FieldNames.role(of: field.name) {
            case .employeeID?, .badgeID?, .memberID?, .studentID?, .id?: (rank, isName) = (0, false)
            case .email?, .userName?: (rank, isName) = (field.kind == .serial ? 1 : 2, false)
            case .fullName?, .name?: (rank, isName) = (3, true)
            default:
                guard field.kind == .serial else { continue }
                (rank, isName) = (1, false)
            }
            guard best.map({ rank < $0.rank }) ?? true, let column = columns.first(where: { $0.field == field.id }) else { continue }
            let filled = values(of: column.id).prefix(Self.keyRows).filter { !$0.isEmpty }, distinct = Set(filled.map(BadgeData.key(for:))).count
            // A few typing slips are no reason to pass over an ID number, but two people can have one name.
            guard !filled.isEmpty, isName ? distinct == filled.count : distinct * 10 >= filled.count * 9 else { continue }
            best = (rank, field.id)
        }
        return best?.field
    }

    /// Whether any row is about a record there is.
    private func hasRecordsInTable(_ field: FieldID, context: ValueContext) -> Bool {
        let kind = data.field(id: field)?.kind ?? .text
        let known = Set(data.records.map { BadgeData.key(for: $0[field]) }).subtracting([""])
        guard !known.isEmpty, let column = columns.first(where: { $0.field == field }) else { return false }
        return values(of: column.id).contains { known.contains(BadgeData.key(for: BadgeData.storedValue(from: $0, kind: kind, context: context))) }
    }

    // MARK: Doing it

    /// What has to be put right before it can be done, in words for the person; nil when it's ready.
    public var problem: String? {
        guard rowCount > 0 else { return hasHeader && !table.rows.isEmpty ? "There are only headings, and nothing under them." : "There’s nothing in the table." }
        guard columns.contains(where: { $0.destination != .nowhere }) else { return "Choose a field for at least one column." }
        var names = Set(data.fields.map { BadgeData.key(for: $0.name) })
        for column in columns {
            guard case let .newField(field) = column.destination else { continue }
            if field.name.trimmed.isEmpty { return "Name the new field for “\(column.title)”." }
            guard FieldTokens.isValidName(field.name) else { return "A field’s name can’t have “{”, “}” or “|” in it." }
            guard names.insert(BadgeData.key(for: field.name)).inserted else { return "There’s already a field named “\(field.name.trimmed)”." }
        }
        if updates, key == nil || !keyChoices.contains(where: { $0.id == key }) { return "Choose the field that says whose row is whose." }
        return nil
    }

    /// Fields more than one column goes into. Each record gets the first of their values that isn't empty.
    public var sharedFields: [DataField] {
        let counts = Dictionary(grouping: columns.compactMap(\.field)) { $0 }.mapValues(\.count)
        return fields.filter { counts[$0.id] ?? 0 > 1 }
    }

    public var options: ImportOptions {
        let mode: ImportMode = if updates, let key { .update(matching: key, removesMissing: removesMissing) } else { .add }
        return ImportOptions(hasHeader: hasHeader, columns: columns.compactMap { column in
            column.field.map { ColumnMapping(column: column.id, header: column.header.isEmpty ? nil : table[0, column.id].text.trimmed, field: $0) }
        }, mode: mode)
    }

    /// The badge's data with the new fields and the rows in it, and what that did. `current` is the data as it is now, when records
    /// have changed since the plan was made; its fields have to be the same ones.
    public func apply(to current: BadgeData? = nil, context: ValueContext = ValueContext()) -> (data: BadgeData, result: ImportResult) {
        var changed = current ?? data
        changed.fields += newFields().map { field in
            var field = field
            field.name = field.name.trimmed
            return field
        }
        let result = RecordImport.apply(table, options: options, to: &changed, context: context)
        return (changed, result)
    }
}
