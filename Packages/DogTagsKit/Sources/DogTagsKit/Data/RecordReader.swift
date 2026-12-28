import Foundation

/// Works out one record's values, each computed field once however many use it.
final class RecordReader {
    /// What the values are written for.
    enum Purpose {
        /// People: dates and numbers the way the locale writes them.
        case people
        /// Barcodes and magnetic stripes, which have to come out the same on every Mac: dates as they're kept, and formats in
        /// plain English with the digits 0 to 9.
        case machines
    }

    let index: FieldIndex
    let record: BadgeRecord
    let context: ValueContext
    private let purpose: Purpose
    private var computed: [Int: String] = [:]
    /// Which fields have nothing of the person's in them, as far as they've been asked about (see `isBlank`).
    private var blanks: [Int: Bool] = [:]
    /// Values as they've been shown: damaged files can ask for the same long one thousands of times.
    private var shown: [Shown: String] = [:]

    private struct Shown: Hashable {
        var field: Int
        var format: TokenFormat?
    }

    /// The most text tokens add to the text they're in, in bytes. It's past anything a badge can show, and keeps a damaged
    /// file's fields that double each other from filling the memory.
    static let longestMerge = 200_000
    /// The most text computed fields may come to together, in bytes. Past it, the rest are empty.
    static let longestComputed = 40 * longestMerge
    private var computedRoom = longestComputed

    init(_ index: FieldIndex, record: BadgeRecord, context: ValueContext, purpose: Purpose = .people) {
        self.index = index
        self.record = record
        self.context = context
        self.purpose = purpose
    }

    /// How what's typed is read, and how values are written.
    private lazy var reading = LocaleFormats.formats(for: context.locale)
    private lazy var writing = purpose == .people ? reading : .fixed
    /// The values the same on every Mac, for rules.
    private lazy var fixed = RecordReader(index, record: record, context: context, purpose: .machines)
    private lazy var today = CivilDate(context.date, in: context.timeZone)

    // MARK: Values as they're kept

    func value(_ field: Int) -> String {
        switch index.fields[field].kind {
        case .picture: return ""
        case .computed:
            if let known = computed[field] { return known }
            for step in index.steps(for: field) where computed[step] == nil {
                let value = computedRoom > 0 ? workOut(step) : ""
                computed[step] = value
                computedRoom -= value.utf8.count
            }
            return computed[field] ?? ""
        case .text, .number, .date, .serial: return record[index.fields[field].id]
        }
    }

    /// The value for rules to go by. It's as it's kept, and computed text has the same dates and numbers in it on every Mac.
    func valueForRules(_ field: Int) -> String {
        purpose == .people && isComputedText(field) ? fixed.value(field) : value(field)
    }

    func isComputedText(_ field: Int) -> Bool {
        if case .combined? = index.fields[field].formula { index.fields[field].kind == .computed } else { false }
    }

    /// The fields whose formulas this version doesn't know that a field's value depends on, itself included.
    func unknownFormulas(of field: Int) -> [Int] {
        guard index.hasUnknownFormulas, index.fields[field].kind == .computed else { return [] }
        return index.steps(for: field).filter { index.fields[$0].hasUnknownFormula }
    }

    /// A computed field's value, once the ones it uses are known.
    private func workOut(_ field: Int) -> String {
        guard !index.isCircular(field) else { return "" }
        switch index.fields[field].formula {
        case nil: return ""
        case .today?: return today?.stored ?? ""
        case let .dateAfter(base, years, months, days)?:
            let start: CivilDate? = if let base { index.index(of: base).flatMap(day) } else { today }
            return start?.adding(years: years, months: months, days: days)?.stored ?? ""
        case let .combined(text)?: return merge(text)
        }
    }

    /// Whether a field has nothing of the person's in it: it's empty, or it's worked out only from fields that are, as
    /// "E-{ID}" is with no ID.
    func isBlank(_ field: Int) -> Bool {
        if let known = blanks[field] { return known }
        for step in index.steps(for: field) where blanks[step] == nil {
            var isBlank = value(step).trimmed.isEmpty
            if !isBlank, case .combined? = index.fields[step].formula {
                let used = index.uses(of: step)
                isBlank = !used.isEmpty && used.allSatisfy { blanks[$0] ?? value($0).trimmed.isEmpty }
            }
            blanks[step] = isBlank
        }
        return blanks[field] ?? false
    }

    /// The day a field holds, if it holds one.
    func day(_ field: Int) -> CivilDate? { day(from: value(field)) }

    func day(from text: String) -> CivilDate? {
        text.isEmpty ? nil : CivilDate(stored: text) ?? reading.day(from: text, today: today)
    }

    /// The number a value of a field is, the same one on every Mac. Number fields keep theirs in one form; what's typed in a text
    /// field counts when it can only be one number.
    func number(from value: String, of field: Int) -> ExactNumber? {
        index.fields[field].kind == .number ? ExactNumber(stored: value) : ExactNumber(anywhere: value)
    }

    /// The number a rule compares a field with. For a number field, one put in as it was typed is read the locale's way.
    func number(wanted text: String, of field: Int) -> ExactNumber? {
        number(from: text, of: field) ?? (index.fields[field].kind == .number ? reading.number(from: text) : nil)
    }

    // MARK: Values as they're shown

    func isDate(_ field: Int) -> Bool {
        switch (index.fields[field].kind, index.fields[field].formula) {
        case (.date, _), (.computed, .today?), (.computed, .dateAfter?): true
        default: false
        }
    }

    func display(_ field: Int, format: String? = nil) -> String {
        let format = format.flatMap(TokenFormat.init)
        if let known = shown[Shown(field: field, format: format)] { return known }
        let text = display(value(field), of: field, format: format)
        shown[Shown(field: field, format: format)] = text
        return text
    }

    private func display(_ value: String, of field: Int, format: TokenFormat?) -> String {
        guard !value.isEmpty else { return "" }
        /// The value as it's shown with no format.
        func plain() -> String {
            if index.fields[field].kind == .number { return purpose == .machines ? value : writing.text(forStored: value) }
            guard isDate(field), let day = day(from: value) else { return value }
            return purpose == .machines ? day.stored : writing.text(for: day, as: .style(.medium))
        }
        switch format {
        case nil: return plain()
        case let .text(format)?: return format.apply(to: Self.shortened(plain()), locale: writing.locale)
        case let .padded(digits)?:
            guard let number = number(from: value, of: field), number.fraction.isEmpty else { return plain() }
            // The zeros go in front of the digits typed: a value's own zeros aren't taken away.
            let whole = value.trimmed.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) ? value.trimmed : number.whole
            return (number.isNegative ? "-" : "") + String(repeating: "0", count: max(digits - whole.utf8.count, 0)) + whole
        case let .number(pattern)?:
            return number(from: value, of: field).flatMap { writing.text(for: $0, pattern: pattern) } ?? plain()
        case let .date(format)?:
            return day(from: value).map { writing.text(for: $0, as: format) } ?? plain()
        }
    }

    // MARK: Text

    /// As much of a value as a merge has room for, before a format goes through every word of it.
    private static func shortened(_ value: String) -> String {
        guard value.utf8.count > longestMerge else { return value }
        return String(value[..<value.utf8.index(value.startIndex, offsetBy: longestMerge)])
    }

    /// `text` with each token that names a field replaced by its value. The values aren't looked at for tokens. In a link, one that's what
    /// something is said to be ("?name=…") stays whole, whatever is in it. `written` is how text that has its own way of writing takes a value.
    func merge(_ text: String, isLink: Bool = false, written: ((String) -> String)? = nil) -> String {
        let tokens = FieldTokens.tokens(in: text)
        guard !tokens.isEmpty else { return text }
        var result = "", position = text.startIndex, room = Self.longestMerge, place = ChipLinks.Place()
        for token in tokens {
            guard let field = index.index(named: token.name) else { continue }
            result += text[position..<token.range.lowerBound]
            if isLink { place.pass(text[position..<token.range.lowerBound]) }
            position = token.range.upperBound
            guard room > 0 else { continue }
            // On the card, a token with no format of its own takes its field's.
            var value = display(field, format: token.format ?? (purpose == .people ? index.fields[field].format : nil))
            if isLink { if place.isInValue { value = ChipLinks.value(value) } else { place.pass(value) } }
            if let written { value = written(value) }
            if value.utf8.count <= room {
                result += value
                room -= value.utf8.count
            } else {
                result += value[..<value.utf8.index(value.startIndex, offsetBy: room)]
                room = 0
            }
        }
        return result + text[position...]
    }
}
