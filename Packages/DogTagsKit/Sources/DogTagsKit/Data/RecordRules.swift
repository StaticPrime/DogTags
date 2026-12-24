import Foundation

extension VisibilityRule {
    /// Whether the rule shows its layer for a record.
    public func isMet(by record: BadgeRecord, in data: BadgeData, context: ValueContext = ValueContext()) -> Bool {
        isMet(by: RecordReader(FieldIndex.index(for: data.fields), record: record, context: context))
    }

    func isMet(by reader: RecordReader) -> Bool { verdict(by: reader) ?? false }

    /// Whether the rule shows its layer, or nil when that comes down to something this version doesn't know.
    func verdict(by reader: RecordReader) -> Bool? {
        guard !isEmpty else { return true }
        guard unknownParts.isEmpty else { return nil }
        // Conditions on fields the badge no longer has are passed over. With none left, the layer shows.
        var verdicts = conditions.compactMap { condition -> Bool?? in
            guard let field = reader.index.index(of: condition.field) else { return nil }
            return .some(reader.unknownFormulas(of: field).isEmpty ? condition.isMet(by: reader, field: field) : nil)
        }
        verdicts += unknownConditions.filter { $0.field.map { reader.index.index(of: $0) != nil } ?? true }.map { _ in nil }
        guard !verdicts.isEmpty else { return true }
        // One condition is enough to decide: a false one for All, a true one for Any.
        let decides = match == .any
        if verdicts.contains(decides) { return decides }
        return verdicts.contains(nil) ? nil : !decides
    }
}

extension RuleCondition {
    fileprivate func isMet(by reader: RecordReader, field: Int) -> Bool {
        let hasPicture = reader.index.fields[field].kind == .picture && reader.record.pictures[self.field] != nil
        let value = reader.valueForRules(field).trimmed, wanted = self.value.trimmed
        func order(_ value: String) -> ComparisonResult { self.order(of: value, in: field, against: wanted, reader: reader) }
        // Computed text can be chosen from what a list shows, with its dates in the locale's words.
        func isSame() -> Bool { order(value) == .orderedSame || reader.isComputedText(field) && order(reader.value(field).trimmed) == .orderedSame }
        switch test {
        case .isEmpty: return value.isEmpty && !hasPicture
        case .isNotEmpty: return !value.isEmpty || hasPicture
        case .equals: return isSame()
        case .doesNotEqual: return !isSame()
        // Nothing is more or less than a value that isn't there.
        case .isLessThan: return !value.isEmpty && !wanted.isEmpty && order(value) == .orderedAscending
        case .isGreaterThan: return !value.isEmpty && !wanted.isEmpty && order(value) == .orderedDescending
        case .contains: return wanted.isEmpty || matches(field, reader: reader) { $0.contains($1) }
        // A condition that doesn't say what to look for yet hides nothing.
        case .doesNotContain: return wanted.isEmpty || !matches(field, reader: reader) { $0.contains($1) }
        case .beginsWith: return matches(field, reader: reader) { $0.hasPrefix($1) }
        case .endsWith: return matches(field, reader: reader) { $0.hasSuffix($1) }
        }
    }

    /// Compares by value when both sides are numbers, or both dates, and otherwise as text: without case, and with the
    /// numbers in it by their value ("A9" before "A10"). Text comes in the same order on every Mac.
    private func order(of value: String, in field: Int, against wanted: String, reader: RecordReader) -> ComparisonResult {
        if let first = reader.number(from: value, of: field), let second = reader.number(wanted: wanted, of: field) { return Self.order(first, second) }
        if let first = reader.day(from: value), let second = reader.day(from: wanted) { return Self.order(first, second) }
        if BadgeData.key(for: value) == BadgeData.key(for: wanted) { return .orderedSame }
        let order = value.compare(wanted, options: [.caseInsensitive, .numeric], locale: Self.orderLocale)
        guard order == .orderedSame else { return order }
        // Alike but for zeros in front ("E-07" and "E-7"): close, but not the same.
        return value.compare(wanted, options: .caseInsensitive) == .orderedDescending ? .orderedDescending : .orderedAscending
    }

    /// The language whose order text is compared in, whatever the Mac's.
    private static let orderLocale = Locale(identifier: "en_US")

    private static func order<Value: Comparable>(_ first: Value, _ second: Value) -> ComparisonResult {
        first == second ? .orderedSame : first < second ? .orderedAscending : .orderedDescending
    }

    /// Whether the value matches what's wanted, without case; a date, a number, or text worked out, as it's shown or as it's kept.
    private func matches(_ field: Int, reader: RecordReader, _ test: (String, String) -> Bool) -> Bool {
        let wanted = BadgeData.key(for: value)
        if test(BadgeData.key(for: reader.valueForRules(field)), wanted) { return true }
        if reader.isComputedText(field) { return test(BadgeData.key(for: reader.value(field)), wanted) }
        return (reader.isDate(field) || reader.index.fields[field].kind == .number) && test(BadgeData.key(for: reader.display(field)), wanted)
    }
}
