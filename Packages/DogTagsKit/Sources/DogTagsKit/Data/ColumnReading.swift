import Foundation

extension BadgeData {
    /// The field a column called `name` was given when a field had its name already: the first of `name`, "`name` 2" and so on
    /// that isn't in `taken`. Nil when there's none, or it isn't one that's typed.
    fileprivate func fieldMade(for name: String, unless taken: Set<FieldID>) -> DataField? {
        var number = 1
        while let field = field(named: number == 1 ? name : "\(name) \(number)") {
            if !taken.contains(field.id) { return field.kind.isTyped ? field : nil }
            number += 1
        }
        return nil
    }
}

/// Working out what a table's columns are, from their headers and their values.
struct ColumnReading {
    let table: DataTable
    private let formats: LocaleFormats
    private let today: CivilDate?

    /// The most columns looked at: far more than a badge has fields.
    static let columnLimit = 1_000
    /// How many of a column's values say what kind it is.
    private static let sampleSize = 500
    /// The longest name made from a header.
    private static let nameLength = 80

    init(_ table: DataTable, context: ValueContext) {
        self.table = table
        formats = LocaleFormats.formats(for: context.locale)
        today = CivilDate(context.date, in: context.timeZone)
    }

    /// What one value looks like.
    private enum Look: Hashable {
        case number, date, email, other
    }

    private func look(of cell: TableCell) -> Look {
        let text = cell.text.trimmed
        switch cell.kind {
        case .date: return .date
        case .number: return .number
        case .text: break
        }
        // A number that would lose something as one (zeros in front, a plus sign, digits past what spreadsheets keep) is an
        // ID or a phone number.
        if let number = formats.number(from: text) {
            return RecordImport.hasLeadingZeros(text) || text.hasPrefix("+") || number.digitCount > 15 ? .other : .number
        }
        // Digits alone aren't taken for a date, though "20261224" can be typed as one.
        if text.utf8.count >= 6, text.contains(where: \.isNumber), formats.day(from: text, today: today) != nil { return .date }
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !text.contains(" ") ? .email : .other
    }

    /// A column's first values below a row, without the empty ones.
    private func sample(of column: Int, from start: Int, limit: Int = sampleSize) -> [TableCell] {
        var cells: [TableCell] = []
        for row in table.rows.dropFirst(start) where row.count > column && !row[column].text.trimmed.isEmpty {
            cells.append(row[column])
            if cells.count == limit { break }
        }
        return cells
    }

    // MARK: The header

    var looksLikeHeader: Bool {
        guard let first = table.rows.first else { return false }
        let cells = first.prefix(Self.columnLimit).enumerated().filter { !$1.text.trimmed.isEmpty }
        guard !cells.isEmpty, cells.allSatisfy({ look(of: $1) == .other }) else { return false }
        // One common name settles it ("Name", "Emp #").
        if cells.contains(where: { FieldNames.role(of: $1.text) != nil }) { return true }
        var evidence = 0
        for (column, cell) in cells {
            let values = sample(of: column, from: 1, limit: 100)
            guard !values.isEmpty else { continue }
            let text = BadgeData.key(for: cell.text)
            if values.contains(where: { BadgeData.key(for: $0.text) == text }) {
                // Names of columns don't come up again as values; departments do.
                evidence -= 2
            } else if values.filter({ look(of: $0) != .other }).count * 2 > values.count {
                evidence += 2
            } else if text.contains(where: \.isNumber), values.filter({ Self.shape($0.text) == Self.shape(cell.text) }).count * 2 > values.count {
                // A code like the ones under it: "E-1001" over "E-1002".
                evidence -= 2
            }
        }
        // Most files name their columns.
        return evidence >= 0
    }

    /// A value with every letter and every digit alike: "E-1001" is "a-9999".
    private static func shape(_ text: String) -> String {
        String(text.trimmed.prefix(40).map { $0.isNumber ? "9" : $0.isLetter ? "a" : $0 })
    }

    // MARK: The fields columns go into

    func suggestion(hasHeader: Bool, data: BadgeData) -> (columns: [ColumnMapping], newFields: [DataField]) {
        let headers = hasHeader ? (table.rows.first ?? []).map(\.text.trimmed) : []
        func header(_ column: Int) -> String { headers.indices.contains(column) ? headers[column] : "" }
        let start = hasHeader ? 1 : 0
        let columns = 0..<min(table.columnCount, Self.columnLimit)
        var fields: [Int: FieldID] = [:], leftOut = Set<Int>(), taken = Set<FieldID>()

        let meanings = columns.map { FieldNames.Meaning(header($0)) }, known = data.fields.map { FieldNames.Meaning($0.name) }
        let keys = data.fields.map { BadgeData.key(for: $0.name) }

        // Fields with the header's own name first, then ones for the same thing.
        for column in columns where !header(column).isEmpty {
            let key = BadgeData.key(for: header(column))
            let same = data.fields.indices.filter { keys[$0] == key || known[$0].hasSameName(as: meanings[column]) }.map { data.fields[$0] }
            if let field = same.first(where: { $0.kind.isTyped && !taken.contains($0.id) }) {
                fields[column] = field.id
                taken.insert(field.id)
            } else if same.contains(where: { $0.kind == .computed }) {
                leftOut.insert(column)
            }
        }
        func isFree(_ column: Int) -> Bool { fields[column] == nil && !leftOut.contains(column) }
        for column in columns where isFree(column) {
            guard let place = data.fields.indices.first(where: { data.fields[$0].kind.isTyped && !taken.contains(data.fields[$0].id)
                      && known[$0].isAlike(meanings[column]) }) else { continue }
            fields[column] = data.fields[place].id
            taken.insert(data.fields[place].id)
        }

        var newFields: [DataField] = [], names = Set(keys)
        for column in columns where isFree(column) {
            let values = sample(of: column, from: start)
            // A header over nothing is still a field to fill in; a column with neither is only space.
            guard !values.isEmpty || !header(column).isEmpty else { continue }
            var name = Self.fieldName(header(column)) ?? "Column \(column + 1)"
            if let place = data.fields.indices.first(where: { data.fields[$0].kind == .picture && known[$0].isAlike(meanings[column]) }) {
                // The names of the files with people's pictures: text, by which the pictures themselves can be found.
                guard !values.isEmpty else { continue }
                name = "\(data.fields[place].name) File"
                if let field = data.field(named: name), field.kind.isTyped, taken.insert(field.id).inserted {
                    fields[column] = field.id
                    continue
                }
            }
            // Columns that share a name went into "Phone" and "Phone 2" the last time, and ones with none into "Column 3".
            if let field = data.fieldMade(for: name, unless: taken) {
                taken.insert(field.id)
                fields[column] = field.id
                continue
            }
            let field = DataField(name: Self.unused(name, among: &names), kind: kind(of: values))
            newFields.append(field)
            fields[column] = field.id
        }
        let mappings = columns.compactMap { column in
            fields[column].map { ColumnMapping(column: column, header: header(column).isEmpty ? nil : header(column), field: $0) }
        }
        return (mappings, newFields)
    }

    /// The kind most values are, when the ones that aren't are rare slips. A column of IDs stays text if any has zeros in
    /// front.
    private func kind(of values: [TableCell]) -> FieldKind {
        guard !values.isEmpty else { return .text }
        let looks = values.map(look), slips = values.count / 20
        if looks.filter({ $0 == .date }).count >= values.count - slips { return .date }
        let hasIDs = values.contains { $0.kind == .text && RecordImport.hasLeadingZeros($0.text) }
        if !hasIDs, looks.filter({ $0 == .number }).count >= values.count - slips { return .number }
        return .text
    }

    /// A header as a field's name: on one line, without the marks tokens are made of. Nil when there's nothing left.
    private static func fieldName(_ header: String) -> String? {
        let marks: [Character: Character] = ["{": "(", "}": ")", "|": "/"]
        let name = String(header.prefix(nameLength * 4).map { marks[$0] ?? $0 }).shortened(to: nameLength)
        return FieldTokens.isValidName(name) ? name : nil
    }

    /// `name`, or with a number after it if there's a field called that: "Phone 2".
    private static func unused(_ name: String, among names: inout Set<String>) -> String {
        var unused = name, number = 2
        while !names.insert(BadgeData.key(for: unused)).inserted {
            unused = "\(name) \(number)"
            number += 1
        }
        return unused
    }
}
