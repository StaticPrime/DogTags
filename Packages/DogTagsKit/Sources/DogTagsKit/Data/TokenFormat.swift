import Foundation

/// What a token's format asks for: "{Name|upper}", "{Number|0000}", "{Expires|MMM yyyy}".
enum TokenFormat: Hashable, Sendable {
    case text(TextFormat)
    /// "0000": a whole number with zeros in front, up to this many digits.
    case padded(Int)
    /// "#,##0.00".
    case number(String)
    /// "short", "medium" or "long", or a Unicode date pattern.
    case date(LocaleFormats.DateFormat)

    enum TextFormat: String, Sendable {
        case upper, lower, title, initials
        /// The first word, and the last.
        case first, last
    }

    /// Nil for a format there's no such thing as.
    init?(_ typed: String) {
        let format = typed.trimmed
        guard !format.isEmpty, format.utf8.count <= 100 else { return nil }
        let name = format.lowercased()
        if let text = TextFormat(rawValue: name) {
            self = .text(text)
        } else if let style = ["short": DateFormatter.Style.short, "medium": .medium, "long": .long][name] {
            self = .date(.style(style))
        } else if format.utf8.allSatisfy({ $0 == UInt8(ascii: "0") }) {
            self = .padded(format.utf8.count)
        } else if Self.isNumberPattern(format) {
            self = .number(format)
        } else if let pattern = Self.datePattern(format) {
            self = .date(.pattern(pattern))
        } else {
            return nil
        }
    }

    /// Whether it's a pattern for numbers: digits' places, with group separators and a decimal point, and signs, spaces or a
    /// currency's symbol around them.
    private static func isNumberPattern(_ format: String) -> Bool {
        func isPlace(_ character: Character) -> Bool { "#0,.".contains(character) }
        guard let start = format.firstIndex(where: isPlace), let end = format.lastIndex(where: isPlace) else { return false }
        let around = format[..<start] + format[format.index(after: end)...]
        guard around.unicodeScalars.allSatisfy({ " \u{A0}\u{202F}%+-()/:".unicodeScalars.contains($0)
                  || ($0.properties.generalCategory == .currencySymbol && $0 != "¤") }) else { return false }
        let parts = format[start...end].split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = parts.first, format[start...end].contains(where: { "#0".contains($0) }) else { return false }
        // Places that are always written come next to the point, and there are digits on both sides of every separator.
        let places = whole.filter { $0 != "," }
        guard !places.drop(while: { $0 == "#" }).contains("#"), whole.first != ",", whole.last != ",", !whole.contains(",,") else { return false }
        return parts.count == 1 || (!parts[1].contains(",") && !parts[1].drop(while: { $0 == "0" }).contains("0"))
    }

    /// `format` as a Unicode date pattern; nil when it has letters that stand for nothing in a date. The letters people often
    /// type instead are put right: a date has no minutes for "mm" to be, "YYYY" (the year a week belongs to) is a year early
    /// or late at New Year, and "DD" (the day of the year) next to a month means the day of the month.
    private static func datePattern(_ format: String) -> String? {
        var isQuoted = false, letters = Set<Character>()
        for character in format {
            if character == "'" {
                isQuoted.toggle()
            } else if !isQuoted, character.isASCII, character.isLetter {
                guard "GyYuUrQqMmLwWdDFEec".contains(character) else { return nil }
                letters.insert(character)
            }
        }
        guard !isQuoted, !letters.isEmpty else { return nil }
        let hasMonth = !letters.isDisjoint(with: "MmL")
        var result = ""
        for character in format {
            if character == "'" { isQuoted.toggle() }
            switch character {
            case "m" where !isQuoted: result.append("M")
            case "Y" where !isQuoted && letters.isDisjoint(with: "wW"): result.append("y")
            case "D" where !isQuoted && hasMonth: result.append("d")
            default: result.append(character)
            }
        }
        return result
    }
}

extension TokenFormat.TextFormat {
    func apply(to text: String, locale: Locale) -> String {
        switch self {
        case .upper: text.uppercased(with: locale)
        case .lower: text.lowercased(with: locale)
        case .title: Self.titled(text, locale: locale)
        case .initials: Self.initials(of: text, locale: locale)
        case .first: Self.words(of: text).first ?? ""
        case .last: Self.words(of: text).last ?? ""
        }
    }

    /// The words, without the commas between them ("Silva, Ana").
    private static func words(of text: String) -> [String] {
        text.split { $0.isWhitespace }.map { $0.trimmingCharacters(in: [",", ";"]) }.filter { !$0.isEmpty }
    }

    private static func initials(of text: String, locale: Locale) -> String {
        words(of: text).compactMap { $0.first { $0.isLetter || $0.isNumber } }.map { String($0).uppercased(with: locale) }.joined()
    }

    /// Each word with a capital first, and after a hyphen or an apostrophe ("Jean-Luc", "O’Neil", but "Ana’s"). A word whose
    /// letters already mix capitals and small ones ("McDonald") is left as it is.
    private static func titled(_ text: String, locale: Locale) -> String {
        var result = "", word: [Character] = []
        func finish() {
            defer { word.removeAll() }
            let letters = word.filter(\.isCased)
            guard !letters.isEmpty else { return result.append(contentsOf: word) }
            if letters.contains(where: \.isUppercase), letters.contains(where: \.isLowercase) { return result.append(contentsOf: word) }
            var isStart = true
            for (index, character) in word.enumerated() {
                if character.isLetter {
                    result += isStart ? String(character).uppercased(with: locale) : String(character).lowercased(with: locale)
                    isStart = false
                } else {
                    result.append(character)
                    if character == "'" || character == "’" {
                        isStart = word[(index + 1)...].prefix { $0.isLetter }.count > 1
                    } else {
                        isStart = !character.isNumber
                    }
                }
            }
        }
        for character in text {
            if character.isWhitespace {
                finish()
                result.append(character)
            } else {
                word.append(character)
            }
        }
        finish()
        return result
    }
}
