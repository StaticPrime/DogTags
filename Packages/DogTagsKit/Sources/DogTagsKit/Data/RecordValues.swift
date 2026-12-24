import Foundation

/// What working out a record's values depends on besides the record: the day, and how dates are written.
public struct ValueContext: Sendable {
    /// The day the badge is printed (or looked at): what "today" is.
    public var date: Date
    public var locale: Locale
    public var timeZone: TimeZone

    public init(date: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) {
        self.date = date
        self.locale = locale
        self.timeZone = timeZone
    }
}

extension BadgeData {
    /// A field's value for a record as records keep it: typed text, a date as "2026-12-24", a number as "1250.5", a computed
    /// field worked out. "" when there's none, and for pictures. `field` can be one that's still being set up, before the badge has it.
    public func value(of field: DataField, in record: BadgeRecord, context: ValueContext = ValueContext()) -> String {
        if field.kind.isTyped { return record[field.id] }
        let (index, place) = Self.index(for: fields, with: field)
        return RecordReader(index, record: record, context: context).value(place)
    }

    /// The value as it's shown on a badge, in a token's format when it has one.
    public func displayValue(of field: DataField, in record: BadgeRecord, format: String? = nil,
                             context: ValueContext = ValueContext()) -> String {
        let (index, place) = Self.index(for: fields, with: field)
        return RecordReader(index, record: record, context: context).display(place, format: format)
    }

    /// The fields' index with `field` as it's given, and where it is there.
    private static func index(for fields: [DataField], with field: DataField) -> (FieldIndex, Int) {
        let index = FieldIndex.index(for: fields)
        guard let place = index.index(of: field.id) else { return (FieldIndex.index(for: fields + [field]), fields.count) }
        if index.fields[place] == field { return (index, place) }
        var changed = fields
        changed[place] = field
        return (FieldIndex.index(for: changed), place)
    }

    /// `text` with each token that names a field replaced by the record's value, as it's shown on a badge. (A barcode's value
    /// is merged a little differently, so it's the same on every Mac: read it from `BadgeDesign.merged(with:)`.)
    public func merging(_ text: String, for record: BadgeRecord, context: ValueContext = ValueContext()) -> String {
        RecordReader(FieldIndex.index(for: fields), record: record, context: context).merge(text)
    }

    /// What to call a record in lists and the print history: its name fields, or else its first text, or else "Record 3".
    /// For many records at once, `titles(context:)` is quicker.
    public func title(of record: BadgeRecord, context: ValueContext = ValueContext()) -> String {
        Self.name(of: record, index: FieldIndex.index(for: fields), context: context)
            ?? Self.numberedTitle(index(ofRecord: record.id) ?? records.count)
    }

    /// What to call each of the records, in their order.
    public func titles(context: ValueContext = ValueContext()) -> [String] {
        let index = FieldIndex.index(for: fields)
        return records.enumerated().map { Self.name(of: $1, index: index, context: context) ?? Self.numberedTitle($0) }
    }

    private static func numberedTitle(_ place: Int) -> String { "Record \(place + 1)" }

    /// The longest title: longer than any name, and short enough to list.
    private static let longestTitle = 200

    /// A record's name from its fields; nil when it has none.
    private static func name(of record: BadgeRecord, index: FieldIndex, context: ValueContext) -> String? {
        let reader = RecordReader(index, record: record, context: context)
        func text(_ field: Int) -> String? {
            let text = reader.display(field).shortened(to: longestTitle)
            return text.isEmpty ? nil : text
        }
        for field in index.fullNames {
            if let name = text(field) { return name }
        }
        let parts = [index.firstName, index.lastName].compactMap(\.self).compactMap(text)
        if !parts.isEmpty { return parts.joined(separator: " ") }
        for field in index.texts {
            if let value = text(field) { return value }
        }
        return nil
    }

    /// What's typed for a date field as it's kept ("2026-12-24"), read the way the Mac writes dates and in the common ways
    /// besides; nil when it isn't a date.
    public static func storedDate(from typed: String, context: ValueContext = ValueContext()) -> String? {
        LocaleFormats.formats(for: context.locale).day(from: typed.trimmed, today: CivilDate(context.date, in: context.timeZone))?.stored
    }

    /// What's typed for a number field as it's kept, the same on every Mac: the digits 0 to 9, "." for the decimal point, "-"
    /// for a minus sign and no group separators. It's read the way the Mac writes numbers ("1.250,50" is "1250.50" in Germany),
    /// or plainly, and keeps every digit typed, zeros at either end too. Nil when it isn't a number.
    ///
    /// It's for what a person types, not for values that are kept already: "1.234" is over a thousand when it's typed in
    /// Germany, and a little over one when it's kept. `shownNumber` turns those into what a person would type.
    public static func storedNumber(from typed: String, context: ValueContext = ValueContext()) -> String? {
        LocaleFormats.formats(for: context.locale).storedNumber(from: typed)
    }

    /// A number as it's kept ("1250.50") the way the Mac writes it, for showing and editing: "1250,50" in Germany. Nil when it
    /// isn't a number as records keep them. `storedNumber` gives back what went in.
    public static func shownNumber(from stored: String, context: ValueContext = ValueContext()) -> String? {
        ExactNumber(stored: stored) == nil ? nil : LocaleFormats.formats(for: context.locale).text(forStored: stored)
    }

    /// What's typed for a field of this kind as records keep it: dates and numbers in the one form they have on every Mac.
    /// Anything else, and a date or number that can't be read, stays as it's typed.
    public static func storedValue(from typed: String, kind: FieldKind, context: ValueContext = ValueContext()) -> String {
        switch kind {
        case .date: storedDate(from: typed, context: context) ?? typed
        case .number: storedNumber(from: typed, context: context) ?? typed
        case .text, .serial, .picture, .computed: typed
        }
    }

    /// Puts a field's values in the form its kind keeps them in, after a text field with dates or numbers typed in it was made
    /// a field for those.
    public mutating func storeValues(of field: FieldID, context: ValueContext = ValueContext()) {
        guard let kind = self.field(id: field)?.kind, kind == .date || kind == .number else { return }
        for index in records.indices {
            guard let value = records[index].values[field] else { continue }
            let stored = Self.storedValue(from: value, kind: kind, context: context)
            if stored != value { records[index].values[field] = stored }
        }
    }
}
