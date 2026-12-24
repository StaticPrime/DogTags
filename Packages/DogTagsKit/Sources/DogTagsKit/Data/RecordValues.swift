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
    /// PLACEHOLDER (data worker): a field's value for a record as records keep it: typed text, a date as "2026-12-24", a
    /// computed field worked out. "" when there's none, and for pictures.
    public func value(of field: DataField, in record: BadgeRecord, context: ValueContext = ValueContext()) -> String {
        record[field.id]
    }

    /// PLACEHOLDER (data worker): the value as it's shown on a badge, in a token's format when it has one.
    public func displayValue(of field: DataField, in record: BadgeRecord, format: String? = nil,
                             context: ValueContext = ValueContext()) -> String {
        value(of: field, in: record, context: context)
    }

    /// PLACEHOLDER (data worker): `text` with each token that names a field replaced by the record's value.
    public func merging(_ text: String, for record: BadgeRecord, context: ValueContext = ValueContext()) -> String { text }

    /// PLACEHOLDER (data worker): what to call a record in lists and the print history: its name fields, or else its first
    /// value, or else "Record 3".
    public func title(of record: BadgeRecord, context: ValueContext = ValueContext()) -> String {
        "Record \((index(ofRecord: record.id) ?? 0) + 1)"
    }

    /// PLACEHOLDER (data worker): what's typed for a date field as it's kept ("2026-12-24"), read the way the Mac writes
    /// dates and in the common ways besides; nil when it isn't a date.
    public static func storedDate(from typed: String, context: ValueContext = ValueContext()) -> String? { nil }
}
