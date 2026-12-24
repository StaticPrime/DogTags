import Foundation

/// A way of writing a field's value on the card, for a menu: its format and what it looks like.
public struct FieldFormatChoice: Identifiable, Hashable, Sendable {
    /// What goes after the bar in the field's token, "MMM yyyy"; nil for the usual way.
    public var format: String?
    /// A value written this way: "Dec 2026".
    public var example: String

    public var id: String { format ?? "" }

    public init(format: String?, example: String) {
        self.format = format
        self.example = example
    }
}

extension DataField {
    /// Whether its values are days: a date, or a computed one.
    public var isDate: Bool {
        switch (kind, formula) {
        case (.date, _), (.computed, .today?), (.computed, .dateAfter?): true
        default: false
        }
    }

    /// Whether how it's written on the card can be chosen (see `format`).
    public var hasFormat: Bool { isDate || kind == .number }

    /// The usual ways of writing its values, the plain one first: today's date for a date, and an example number for a number.
    /// Empty for fields that are only ever written one way.
    public func formatChoices(context: ValueContext = ValueContext()) -> [FieldFormatChoice] {
        let formats: [String?]
        if isDate {
            formats = [nil, "short", "long", "MMM yyyy", "MM/yyyy", "yyyy-MM-dd", "yyyy"]
        } else if kind == .number {
            formats = [nil, "000000", "#,##0", "#,##0.00"]
        } else {
            return []
        }
        return formats.map { FieldFormatChoice(format: $0, example: example(in: $0, context: context)) }
    }

    /// What a format makes of today's date or an example number. A format there's no such thing as shows the plain way.
    public func example(in format: String?, context: ValueContext = ValueContext()) -> String {
        let day = isDate ? CivilDate(context.date, in: context.timeZone)?.stored : nil
        // Read as a plain date or number: a computed field's own value isn't there to be written.
        let field = DataField(id: id, name: name, kind: isDate ? .date : kind)
        return BadgeData(fields: [field]).displayValue(of: field, in: BadgeRecord(values: [id: day ?? "1234"]), format: format, context: context)
    }

    /// Whether `format` is one that says how to write this field's values.
    public func canUse(_ format: String) -> Bool {
        switch TokenFormat(format) {
        case .date?: isDate
        case .number?, .padded?: kind == .number
        case .text?, nil: false
        }
    }
}

extension BadgeData {
    /// A person who isn't there, for showing what a badge looks like before it has records. Text fields hold their own names
    /// ("Full Name"), dates are today, numbers are an example and a serial number is the next one. No pictures.
    public func exampleRecord(context: ValueContext = ValueContext()) -> BadgeRecord {
        var record = BadgeRecord()
        for field in fields {
            switch field.kind {
            case .text: record[field.id] = field.name
            case .number: record[field.id] = "1234"
            case .date: record[field.id] = CivilDate(context.date, in: context.timeZone)?.stored ?? ""
            case .serial: record[field.id] = field.serial.map { $0.text(for: $0.next) } ?? ""
            case .picture, .computed: break
            }
        }
        return record
    }
}
