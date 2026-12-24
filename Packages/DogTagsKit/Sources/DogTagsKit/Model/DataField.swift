import Foundation

public typealias FieldID = UUID

/// Something a badge keeps about each person: a name, a title, a photo, an ID number. A badge's fields are the columns of
/// its records. Text on the card names a field in braces, "{Full Name}", and shows each person's own.
public struct DataField: Identifiable, Hashable, Sendable {
    public var id: FieldID
    /// Shown over the field's column and typed in tokens. No two fields of a badge share a name, whatever their case.
    public var name: String
    public var kind: FieldKind
    /// How new records are numbered, for a serial number.
    public var serial: SerialFormat?
    /// How the value is worked out, for a computed field. Nil in one means the file has a formula this version of DogTags doesn't
    /// know (see `hasUnknownFormula`).
    public var formula: FieldFormula? {
        get { if case let .known(formula)? = keptFormula { formula } else { nil } }
        set { keptFormula = newValue.map(KeptFormula.known) }
    }
    private var keptFormula: KeptFormula?

    /// Whether it's a computed field whose formula this version of DogTags can't work out, from a newer one or a damaged file.
    /// It has no value, and `BadgeDesign.problems` says so. The file's own formula is kept until another is set.
    public var hasUnknownFormula: Bool { kind == .computed && formula == nil }
    /// How a date or a number is written on the card where its token has no format of its own: "MMM yyyy". Nil for the way
    /// the Mac writes dates and numbers. Barcodes and lists of records don't follow it.
    public var format: String?

    public init(id: FieldID = UUID(), name: String, kind: FieldKind = .text, serial: SerialFormat? = nil,
                formula: FieldFormula? = nil, format: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.serial = kind == .serial ? serial ?? SerialFormat() : nil
        keptFormula = kind == .computed ? .known(formula ?? .today) : nil
        self.format = format
    }
}

/// A formula, or what a file has in place of one this version knows.
private enum KeptFormula: Hashable, Sendable {
    case known(FieldFormula)
    case unknown(JSONValue)
}

public enum FieldKind: String, Codable, CaseIterable, Sendable {
    case text
    /// Kept as "1250.5" and shown with the Mac's own decimal sign, or as a token's own format asks.
    case number
    /// Kept as "2026-12-24" and shown the way the Mac shows dates, or as a token's own format asks.
    case date
    /// A photo or a signature.
    case picture
    /// Given to each record as it's added, counting up.
    case serial
    /// Worked out from the other fields, never typed.
    case computed

    public var title: String {
        switch self {
        case .text: "Text"
        case .number: "Number"
        case .date: "Date"
        case .picture: "Picture"
        case .serial: "Serial Number"
        case .computed: "Computed"
        }
    }

    public var symbolName: String {
        switch self {
        case .text: "textformat"
        case .number: "number"
        case .date: "calendar"
        case .picture: "person.crop.rectangle"
        case .serial: "barcode"
        case .computed: "function"
        }
    }

    /// Whether a record keeps a value typed or imported for the field. (A serial number starts out given and can be
    /// changed; a computed value can't.)
    public var isTyped: Bool { self != .picture && self != .computed }
}

/// How serial numbers are written, and the next one to give: "EMP-000124".
public struct SerialFormat: Hashable, Sendable {
    public var prefix: String
    public var suffix: String
    /// Zeros are put in front until the number has this many digits.
    public var digits: Int
    /// The number the next record gets.
    public var next: Int
    /// How much each number is more than the last.
    public var step: Int

    public init(prefix: String = "", suffix: String = "", digits: Int = 6, next: Int = 1, step: Int = 1) {
        self.prefix = prefix
        self.suffix = suffix
        self.digits = digits
        self.next = next
        self.step = step
    }

    /// `number` as it's written on a badge.
    public func text(for number: Int) -> String {
        let count = String(number.magnitude)
        let zeros = String(repeating: "0", count: max(min(max(digits, 0), 30) - count.count, 0))
        return prefix + (number < 0 ? "-" : "") + zeros + count + suffix
    }

    /// The next serial number, counting on.
    public mutating func take() -> String {
        let text = text(for: next)
        let (sum, overflow) = next.addingReportingOverflow(step)
        next = overflow ? next : sum
        return text
    }
}

/// What a computed field works out.
public enum FieldFormula: Hashable, Sendable {
    /// The day the badge is printed (or looked at).
    case today
    /// A date so long after another field's date, or with no field, after the day it's printed: an expiry date.
    case dateAfter(field: FieldID?, years: Int, months: Int, days: Int)
    /// Text with other fields' tokens in it: "{Last Name}, {First Name}".
    case combined(String)
}

// MARK: Reading and writing

extension DataField: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, kind, serial, format
        case keptFormula = "formula"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try container.decode(FieldID.self, forKey: .id), name: try container.decode(String.self, forKey: .name),
                  kind: container.decode(.kind, or: .text), serial: container.decode(.serial, or: nil),
                  format: container.decode(.format, or: nil))
        // Another formula in place of one that can't be read would print something wrong, such as the day's date.
        if kind == .computed { keptFormula = container.decode(.keptFormula, or: nil) }
    }
}

extension KeptFormula: Codable {
    init(from decoder: Decoder) throws {
        self = if let formula = try? FieldFormula(from: decoder) { .known(formula) } else { .unknown(try JSONValue(from: decoder)) }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case let .known(formula): try formula.encode(to: encoder)
        case let .unknown(value): try value.encode(to: encoder)
        }
    }
}

extension SerialFormat: Codable {
    private enum CodingKeys: String, CodingKey { case prefix, suffix, digits, next, step }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(prefix: container.decode(.prefix, or: ""), suffix: container.decode(.suffix, or: ""),
                  digits: min(max(container.decode(.digits, or: 6), 1), 30), next: container.decode(.next, or: 1),
                  step: container.decode(.step, or: 1))
    }
}

extension FieldFormula: Codable {
    private enum CodingKeys: String, CodingKey { case type, field, years, months, days, text }

    /// The most years, months or days a date can be moved by: far past any badge's life, and safe for the calendar.
    static let longestSpan = 0...100_000

    /// Throws for a formula with anything in it that can't be read: without it, the rest would work out something else.
    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(besides: CodingKeys.self)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func span(_ key: CodingKeys) throws -> Int {
            min(max(try container.decodeIfPresent(Int.self, forKey: key) ?? 0, -Self.longestSpan.upperBound), Self.longestSpan.upperBound)
        }
        switch try container.decode(String.self, forKey: .type) {
        case "today": self = .today
        case "dateAfter":
            self = .dateAfter(field: try container.decodeIfPresent(FieldID.self, forKey: .field), years: try span(.years),
                              months: try span(.months), days: try span(.days))
        case "combined": self = .combined(try container.decodeIfPresent(String.self, forKey: .text) ?? "")
        case let type: throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown formula \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .today: try container.encode("today", forKey: .type)
        case let .dateAfter(field, years, months, days):
            try container.encode("dateAfter", forKey: .type)
            try container.encodeIfPresent(field, forKey: .field)
            try container.encode(years, forKey: .years)
            try container.encode(months, forKey: .months)
            try container.encode(days, forKey: .days)
        case let .combined(text):
            try container.encode("combined", forKey: .type)
            try container.encode(text, forKey: .text)
        }
    }
}
