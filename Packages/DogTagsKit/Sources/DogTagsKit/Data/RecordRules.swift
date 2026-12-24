import Foundation

extension VisibilityRule {
    /// Whether the rule shows its layer for a record.
    public func isMet(by record: BadgeRecord, in data: BadgeData, context: ValueContext = ValueContext()) -> Bool {
        isMet(by: RecordReader(FieldIndex.index(for: data.fields), record: record, context: context))
    }

    func isMet(by reader: RecordReader) -> Bool {
        // Conditions on fields the badge no longer has are passed over. With none left, the layer shows.
        let conditions = conditions.compactMap { condition in reader.index.index(of: condition.field).map { (condition, $0) } }
        guard !conditions.isEmpty else { return true }
        switch match {
        case .all: return conditions.allSatisfy { $0.isMet(by: reader, field: $1) }
        case .any: return conditions.contains { $0.isMet(by: reader, field: $1) }
        }
    }
}

extension RuleCondition {
    fileprivate func isMet(by reader: RecordReader, field: Int) -> Bool {
        let hasPicture = reader.index.fields[field].kind == .picture && reader.record.pictures[self.field] != nil
        let value = reader.value(field).trimmed, wanted = self.value.trimmed
        switch test {
        case .isEmpty: return value.isEmpty && !hasPicture
        case .isNotEmpty: return !value.isEmpty || hasPicture
        case .equals: return order(of: value, against: wanted, reader: reader) == .orderedSame
        case .doesNotEqual: return order(of: value, against: wanted, reader: reader) != .orderedSame
        // Nothing is more or less than a value that isn't there.
        case .isLessThan: return !value.isEmpty && !wanted.isEmpty && order(of: value, against: wanted, reader: reader) == .orderedAscending
        case .isGreaterThan: return !value.isEmpty && !wanted.isEmpty && order(of: value, against: wanted, reader: reader) == .orderedDescending
        case .contains: return wanted.isEmpty || matches(field, reader: reader) { $0.contains($1) }
        // A condition that doesn't say what to look for yet hides nothing.
        case .doesNotContain: return wanted.isEmpty || !matches(field, reader: reader) { $0.contains($1) }
        case .beginsWith: return matches(field, reader: reader) { $0.hasPrefix($1) }
        case .endsWith: return matches(field, reader: reader) { $0.hasSuffix($1) }
        }
    }

    /// Compares by value when both sides are numbers, or both dates, and otherwise as text: without case, and with the
    /// numbers in it by their value ("A9" before "A10").
    private func order(of value: String, against wanted: String, reader: RecordReader) -> ComparisonResult {
        if let first = reader.number(from: value), let second = reader.number(from: wanted) { return Self.order(first, second) }
        if let first = reader.day(from: value), let second = reader.day(from: wanted) { return Self.order(first, second) }
        if BadgeData.key(for: value) == BadgeData.key(for: wanted) { return .orderedSame }
        let order = value.compare(wanted, options: [.caseInsensitive, .numeric], locale: reader.context.locale)
        guard order == .orderedSame else { return order }
        // Alike but for zeros in front ("E-07" and "E-7"): close, but not the same.
        return value.compare(wanted, options: .caseInsensitive) == .orderedDescending ? .orderedDescending : .orderedAscending
    }

    private static func order<Value: Comparable>(_ first: Value, _ second: Value) -> ComparisonResult {
        first == second ? .orderedSame : first < second ? .orderedAscending : .orderedDescending
    }

    /// Whether the value matches what's wanted, without case; a date as it's shown or as it's kept.
    private func matches(_ field: Int, reader: RecordReader, _ test: (String, String) -> Bool) -> Bool {
        let wanted = BadgeData.key(for: value)
        if test(BadgeData.key(for: reader.value(field)), wanted) { return true }
        return reader.isDate(field) && test(BadgeData.key(for: reader.display(field)), wanted)
    }
}
