import Foundation

/// One import: reads the mapped columns of every row, then adds, updates and removes records.
struct ImportRun {
    private(set) var result = ImportResult()

    /// A field some column goes into. Rows keep their values in the order of these.
    private struct Target {
        var field: DataField
        /// The columns it's read from: the first that isn't empty counts.
        var columns: [Int]
    }

    private struct Row {
        /// As a spreadsheet numbers it, from 1.
        var number: Int
        var values: [String]
    }

    private let mode: ImportMode
    private let targets: [Target]
    /// The rows with something in them.
    private var rows: [Row] = []
    private var warningCount = 0

    /// The most warnings listed, before "and 212 more".
    static let warningLimit = 25

    init(_ table: DataTable, options: ImportOptions, data: BadgeData, context: ValueContext) {
        mode = options.mode
        var targets: [Target] = []
        for mapping in options.columns where mapping.column >= 0 {
            guard let field = data.field(id: mapping.field), field.kind.isTyped else { continue }
            if let place = targets.firstIndex(where: { $0.field.id == field.id }) {
                targets[place].columns.append(mapping.column)
            } else {
                targets.append(Target(field: field, columns: [mapping.column]))
            }
        }
        self.targets = targets
        read(table, from: options.hasHeader ? 1 : 0, context: context)
    }

    // MARK: Reading the rows

    private mutating func read(_ table: DataTable, from start: Int, context: ValueContext) {
        guard table.rows.count > start else { return }
        var converters = targets.map { ValueConverter($0.field.kind, context: context) }
        for (place, target) in targets.enumerated() where target.field.kind == .date {
            converters[place].findOrder(in: table, columns: target.columns, from: start)
        }
        rows.reserveCapacity(table.rows.count - start)
        for number in start..<table.rows.count {
            let cells = table.rows[number]
            var values = [String](repeating: "", count: targets.count), isEmpty = true
            for (place, target) in targets.enumerated() {
                for column in target.columns where column < cells.count {
                    let text = cells[column].text.trimmed
                    guard !text.isEmpty else { continue }
                    let (value, isRead) = converters[place].convert(text, kind: cells[column].kind)
                    if !isRead {
                        warn("Row \(number + 1): “\(text.shortened(to: 40))” isn’t a \(target.field.kind == .date ? "date" : "number").")
                    }
                    values[place] = value
                    isEmpty = false
                    break
                }
            }
            if isEmpty { result.skipped += 1 } else { rows.append(Row(number: number + 1, values: values)) }
        }
    }

    private mutating func warn(_ message: String) {
        warningCount += 1
        if warningCount <= Self.warningLimit { result.warnings.append(message) }
    }

    // MARK: Changing the records

    mutating func apply(to data: inout BadgeData) {
        defer {
            if warningCount > Self.warningLimit { result.warnings.append("and \((warningCount - Self.warningLimit).formatted()) more") }
        }
        // With no column to read there's nothing to put in the records' place.
        guard !targets.isEmpty else { return }
        var added: [Int] = []
        switch mode {
        case .add:
            added = Array(rows.indices)
        case .replace:
            result.removed = data.records.count
            data.records.removeAll()
            added = Array(rows.indices)
        case let .update(matching, removesMissing):
            guard let key = targets.firstIndex(where: { $0.field.id == matching }) else {
                let name = data.field(id: matching).map { "“\($0.name)”" } ?? "a field that’s gone"
                warn("Nothing was imported: rows are matched by \(name), and no column goes into it.")
                result.skipped += rows.count
                return
            }
            added = update(&data, key: key, removesMissing: removesMissing)
        }
        add(added, to: &data)
        result.added = added.count
    }

    /// Updates the records rows match, and removes the ones none does if asked. Returns the rows that match no record.
    private mutating func update(_ data: inout BadgeData, key: Int, removesMissing: Bool) -> [Int] {
        // Rows that share a key are about one person: the last is the one used.
        var rowsByKey: [String: Int] = [:], used: [Int] = [], unkeyed: [Int] = []
        for index in rows.indices {
            let value = rows[index].values[key]
            guard !value.isEmpty else {
                unkeyed.append(index)
                continue
            }
            let place = rowsByKey[BadgeData.key(for: value)]
            guard let place else {
                rowsByKey[BadgeData.key(for: value)] = used.count
                used.append(index)
                continue
            }
            let earlier = rows[used[place]].number, later = rows[index].number
            warn("Row \(earlier): “\(value.shortened(to: 40))” comes up again in row \(later), which was used instead.")
            used[place] = index
        }

        let keyField = targets[key].field.id
        var recordsByKey: [String: Int] = [:], isMatched = [Bool](repeating: false, count: data.records.count)
        for index in data.records.indices {
            let value = BadgeData.key(for: data.records[index][keyField])
            guard !value.isEmpty else { continue }
            if recordsByKey[value] == nil { recordsByKey[value] = index }
            isMatched[index] = rowsByKey[value] != nil
        }
        var added: [Int] = []
        for index in used {
            guard let record = recordsByKey[BadgeData.key(for: rows[index].values[key])] else {
                added.append(index)
                continue
            }
            if update(&data.records[record], from: rows[index].values) { result.updated += 1 } else { result.unchanged += 1 }
        }
        if !unkeyed.isEmpty {
            // A row with no key can't say whose it is, but one that came in before, with nothing changed since, isn't added
            // again at every refresh.
            let compared = targets.indices.filter { $0 != key && targets[$0].field.kind != .serial }
            var alike: [[String]: [Int]] = [:]
            for index in data.records.indices.reversed() where !isMatched[index] {
                alike[compared.map { data.records[index][targets[$0].field.id] }, default: []].append(index)
            }
            for index in unkeyed {
                if let record = alike[compared.map { rows[index].values[$0] }]?.popLast() {
                    isMatched[record] = true
                    result.unchanged += 1
                } else {
                    added.append(index)
                }
            }
            added.sort()
        }
        if removesMissing {
            let kept = zip(data.records, isMatched).filter(\.1).map(\.0)
            result.removed = data.records.count - kept.count
            if result.removed > 0 { data.records = kept }
        }
        return added
    }

    /// Sets a record's values from a row. Returns whether any changed.
    private func update(_ record: inout BadgeRecord, from values: [String]) -> Bool {
        var isChanged = false
        for (place, target) in targets.enumerated() where record[target.field.id] != values[place] {
            // A person keeps the serial number they were given.
            if values[place].isEmpty, target.field.kind == .serial { continue }
            record[target.field.id] = values[place]
            isChanged = true
        }
        return isChanged
    }

    /// Adds a record for each of these rows, with serial numbers for the ones that bring none.
    private func add(_ added: [Int], to data: inout BadgeData) {
        // Counting goes on past the numbers in the file before any is given.
        for (place, target) in targets.enumerated() where target.field.kind == .serial {
            guard let field = data.fields.firstIndex(where: { $0.id == target.field.id }), var serial = data.fields[field].serial else { continue }
            for row in rows { serial.pass(row.values[place]) }
            data.fields[field].serial = serial
        }
        guard !added.isEmpty else { return }
        let firstNew = data.records.count
        data.records.reserveCapacity(firstNew + added.count)
        for index in added {
            var record = BadgeRecord()
            for (place, target) in targets.enumerated() where !rows[index].values[place].isEmpty {
                record.values[target.field.id] = rows[index].values[place]
            }
            data.records.append(record)
        }
        for field in data.fields.indices where data.fields[field].kind == .serial {
            let id = data.fields[field].id
            guard var serial = data.fields[field].serial, data.records[firstNew...].contains(where: { $0.values[id] == nil }) else { continue }
            var taken = Set(data.records.compactMap { $0.values[id] })
            for index in data.records.indices[firstNew...] where data.records[index].values[id] == nil {
                data.records[index][id] = serial.takeUnused(&taken)
            }
            data.fields[field].serial = serial
        }
    }
}

/// Turns a column's cells into what records keep.
private struct ValueConverter {
    private let kind: FieldKind
    private let formats: LocaleFormats
    private let today: CivilDate?
    private var order: DateOrder?
    /// Dates already read: columns say the same few over and over.
    private var known: [String: String?] = [:]

    init(_ kind: FieldKind, context: ValueContext) {
        self.kind = kind
        formats = LocaleFormats.formats(for: context.locale)
        today = CivilDate(context.date, in: context.timeZone)
    }

    /// Finds which order a column's dates are in, so "05/06/2026" is read like the "24/12/2026" under it.
    mutating func findOrder(in table: DataTable, columns: [Int], from start: Int) {
        order = formats.order(of: table.rows.dropFirst(start).lazy.flatMap { row in
            columns.lazy.filter { $0 < row.count && row[$0].kind == .text }.map { row[$0].text }
        })
    }

    /// The value to keep, and whether it's what the field holds. One that isn't is kept as it was typed.
    mutating func convert(_ text: String, kind cell: TableCell.Kind) -> (value: String, isRead: Bool) {
        switch kind {
        case .date:
            if CivilDate(stored: text) != nil, cell == .date { return (text, true) }
            if let known = known[text] { return (known ?? text, known != nil) }
            let value = formats.day(from: text, today: today, order: order)?.stored
            known[text] = .some(value)
            return (value ?? text, value != nil)
        case .number:
            guard cell == .number else { return (text, formats.number(from: text) != nil) }
            // A spreadsheet's "1.234" is a little over one, which reads as a thousand where points separate groups: it's
            // kept the way the locale writes it.
            let exact = ExactNumber(text, decimalSeparator: ".", groupingSeparator: ",")
            guard let exact, formats.number(from: text) != exact else { return (text, true) }
            return (exact.text.replacingOccurrences(of: ".", with: formats.decimalSeparator), true)
        case .text, .serial, .picture, .computed:
            return (text, true)
        }
    }
}

extension SerialFormat {
    /// The number in a serial number of this format, however many zeros it's written with; nil for text of another format.
    func number(in text: String) -> Int? {
        let text = text.trimmed
        guard text.utf8.count >= prefix.utf8.count + suffix.utf8.count, text.hasPrefix(prefix), text.hasSuffix(suffix) else { return nil }
        let number = text.dropFirst(prefix.count).dropLast(suffix.count)
        let digits = number.first == "-" ? number.dropFirst() : number
        guard !digits.isEmpty, digits.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else { return nil }
        return Int(number)
    }

    /// Makes the next number come after the one in `text`, if it's of this format, still counting by `step`.
    mutating func pass(_ text: String) {
        guard step != 0, let number = number(in: text), step > 0 ? number >= next : number <= next else { return }
        // The last number of the count that isn't past this one, then one more. A number so large that nothing can come
        // after it is left alone.
        let (distance, isFar) = number.subtractingReportingOverflow(next)
        let (steps, isUncountable) = distance.dividedReportingOverflow(by: step)
        guard !isFar, !isUncountable else { return }
        let (after, isPast) = (next + steps * step).addingReportingOverflow(step)
        if !isPast { next = after }
    }

    /// The next serial number no record has, which is then taken.
    mutating func takeUnused(_ taken: inout Set<String>) -> String {
        while true {
            let before = next, text = take()
            // Numbers that can't count on (the largest there is, or a step of none) repeat.
            if taken.insert(text).inserted || next == before { return text }
        }
    }
}
