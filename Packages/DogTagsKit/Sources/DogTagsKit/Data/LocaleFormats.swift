import Foundation

/// The order a date's numbers are written in.
enum DateOrder: Sendable {
    case dayMonthYear, monthDayYear, yearMonthDay
}

/// How a locale writes dates and numbers, and reads what's typed. Formatters are slow to make, so there's one of these for
/// each locale, and it keeps the ones it has made. Safe from any thread.
final class LocaleFormats: @unchecked Sendable {
    let locale: Locale
    let decimalSeparator: String
    let groupingSeparator: String
    /// Whether its dates are written in the calendar records keep them in.
    private let isGregorian: Bool

    private let lock = NSRecursiveLock()
    private var dateFormatters: [DateFormat: DateFormatter] = [:]
    private var numberFormatters: [String: NumberFormatter] = [:]
    private var knownWords: DateWords?
    /// What the locale writes for the digits 0 to 9 and for a minus sign.
    private lazy var ownDigits: (digits: [String], minus: String) = {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .none
        return ((0...9).map { formatter.string(from: $0 as NSNumber) ?? String($0) }, formatter.minusSign ?? "-")
    }()
    /// A design uses a handful; a damaged file can ask for any number.
    private static let formatterLimit = 64

    enum DateFormat: Hashable, Sendable {
        case style(DateFormatter.Style)
        /// A Unicode date pattern: "MMM d, yyyy".
        case pattern(String)
    }

    private init(_ locale: Locale) {
        self.locale = locale
        decimalSeparator = locale.decimalSeparator ?? "."
        groupingSeparator = locale.groupingSeparator ?? ","
        isGregorian = [.gregorian, .iso8601].contains(locale.calendar.identifier)
    }

    // MARK: One for each locale

    private static let shared = Shared()

    private final class Shared: @unchecked Sendable {
        let lock = NSLock()
        var formats: [Locale: LocaleFormats] = [:]
    }

    static func formats(for locale: Locale) -> LocaleFormats {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        if let known = shared.formats[locale] { return known }
        if shared.formats.count >= 16 { shared.formats.removeAll() }
        let formats = LocaleFormats(locale)
        shared.formats[locale] = formats
        return formats
    }

    /// The same on every Mac, for what machines read.
    static let fixed = formats(for: Locale(identifier: "en_US_POSIX"))

    // MARK: Writing

    /// A day in a style or pattern, in the locale's own calendar.
    func text(for day: CivilDate, as format: DateFormat) -> String {
        lock.lock()
        defer { lock.unlock() }
        return dateFormatter(format).string(from: day.noon)
    }

    /// A number in a pattern such as "#,##0.00"; nil when it has more digits than can be written exactly.
    func text(for number: ExactNumber, pattern: String) -> String? {
        guard number.digitCount <= 34, let value = Decimal(string: number.text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return numberFormatter(pattern).string(from: value as NSDecimalNumber)
    }

    /// A number as records keep it ("1250.50") the way the locale writes it, digit for digit and with no group separators:
    /// "1250,50" in Germany. Text that isn't one stays as it is.
    func text(forStored number: String) -> String {
        guard ExactNumber(stored: number) != nil else { return number }
        lock.lock()
        defer { lock.unlock() }
        let (digits, minus) = ownDigits
        return number.trimmed.utf8.reduce(into: "") { text, byte in
            switch byte {
            case UInt8(ascii: "-"): text += minus
            case UInt8(ascii: "."): text += decimalSeparator
            default: text += digits[Int(byte - UInt8(ascii: "0"))]
            }
        }
    }

    private func dateFormatter(_ format: DateFormat) -> DateFormatter {
        if let known = dateFormatters[format] { return known }
        if dateFormatters.count >= Self.formatterLimit { dateFormatters.removeAll() }
        let formatter = makeDateFormatter(calendar: locale.calendar)
        switch format {
        case let .style(style):
            formatter.dateStyle = style
            formatter.timeStyle = .none
        case let .pattern(pattern):
            formatter.dateFormat = pattern
        }
        dateFormatters[format] = formatter
        return formatter
    }

    /// A formatter for days, which are told apart at noon in Greenwich whatever time zone the Mac is in.
    private func makeDateFormatter(calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        var calendar = calendar
        calendar.timeZone = Self.greenwich
        formatter.calendar = calendar
        formatter.timeZone = Self.greenwich
        formatter.isLenient = false
        // Days are counted by today's calendar all the way back, not by the one before it.
        if calendar.identifier == .gregorian { formatter.gregorianStartDate = .distantPast }
        return formatter
    }

    private static let greenwich = TimeZone(secondsFromGMT: 0) ?? .gmt

    private func numberFormatter(_ pattern: String) -> NumberFormatter {
        if let known = numberFormatters[pattern] { return known }
        if numberFormatters.count >= Self.formatterLimit { numberFormatters.removeAll() }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.positiveFormat = pattern
        formatter.negativeFormat = "-" + pattern
        formatter.roundingMode = .halfUp
        numberFormatters[pattern] = formatter
        return formatter
    }

    // MARK: Reading

    /// The number `text` is, as the locale writes them or plainly; nil when it isn't one.
    func number(from text: String) -> ExactNumber? {
        ExactNumber(text, decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator)
    }

    /// The same in the form records keep: "1250.50".
    func storedNumber(from text: String) -> String? {
        ExactNumber.stored(text, decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator)
    }

    /// The day `text` is: as records keep it, the way the locale writes dates, or in the common ways besides. Nil when it
    /// isn't a date, or could be two. `order` is the order its numbers are in, when it's known to be other than the locale's.
    /// Two-digit years are the ones from 80 years before `today` on.
    func day(from text: String, today: CivilDate?, order: DateOrder? = nil) -> CivilDate? {
        guard text.utf8.count <= 200 else { return nil }
        /// A year from the last centuries, or it's a year of the locale's own calendar.
        func isLikely(_ day: CivilDate) -> Bool { isGregorian || day.year >= 1800 }
        if let day = CivilDate(stored: text), isLikely(day) { return day }
        let reading = DateReading(text)
        // Hebrew dates are written in letters.
        guard reading.hasDigits || !isGregorian else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if reading.isYearFirst, reading.usesDashes, let day = reading.day(order: .yearMonthDay, words: words, today: today), isLikely(day) {
            return day
        }
        let words = words, order = order ?? words.order
        // The locale's own way first where only its formatters know the words, or how its years count.
        if words.needsFormatters, words.mayBeInOwnStyle(reading), let day = dayInOwnStyle(reading.text, today: today) { return day }
        // Years of two digits are the ones of the locale's calendar, or nobody's.
        return reading.day(order: order, words: words, today: isGregorian ? today : nil)
            ?? (isGregorian ? nil : dayInOwnCalendar(reading, order: order, today: today))
    }

    /// The day `text` is as the locale's own styles write it, in its own calendar.
    private func dayInOwnStyle(_ text: String, today: CivilDate?) -> CivilDate? {
        for style in [DateFormatter.Style.short, .medium, .long, .full] {
            let formatter = dateFormatter(.style(style))
            formatter.twoDigitStartDate = today?.adding(years: -DateReading.yearsBack, months: 0, days: 0)?.noon
            // Within a couple of centuries, or it's a year of some other calendar.
            if let date = formatter.date(from: text),
               let day = CivilDate(date, in: Self.greenwich), (1850...2250).contains(day.year) { return day }
        }
        return nil
    }

    /// The day three numbers are in the locale's calendar, when its year has two digits: "24/12/69" in Thailand, for 2569.
    private func dayInOwnCalendar(_ reading: DateReading, order: DateOrder, today: CivilDate?) -> CivilDate? {
        guard reading.words.isEmpty, reading.numbers.count == 3, reading.numbers.allSatisfy({ $0.utf8.count <= 2 }),
              reading.numbers[order == .yearMonthDay ? 0 : 2].utf8.count == 2, let today else { return nil }
        let numbers = reading.numbers.compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        var calendar = locale.calendar
        calendar.timeZone = Self.greenwich
        let now = calendar.dateComponents([.era, .year], from: today.noon)
        // Years that begin again with each era don't have more digits to leave out.
        guard let thisYear = now.year, thisYear > 1_000 else { return nil }
        var parts = switch order {
        case .dayMonthYear: DateComponents(year: numbers[2], month: numbers[1], day: numbers[0])
        case .monthDayYear: DateComponents(year: numbers[2], month: numbers[0], day: numbers[1])
        case .yearMonthDay: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])
        }
        parts.era = now.era
        parts.year = parts.year.map { DateReading.year($0, from: thisYear - DateReading.yearsBack) }
        parts.hour = 12
        // The calendar moves a day a month doesn't have into the next one.
        guard let date = calendar.date(from: parts) else { return nil }
        let found = calendar.dateComponents([.month, .day], from: date)
        return found.month == parts.month && found.day == parts.day ? CivilDate(date, in: Self.greenwich) : nil
    }

    /// Whether a column of dates is in another order than the locale's: nil unless some of its dates can only be in that
    /// order, and none only in the locale's.
    func order(of texts: some Sequence<String>) -> DateOrder? {
        var dayFirst = false, monthFirst = false
        for text in texts {
            guard let numbers = DateReading(text).trailingYearNumbers else { continue }
            if numbers.first > 12, numbers.second <= 12 { dayFirst = true }
            if numbers.second > 12, numbers.first <= 12 { monthFirst = true }
        }
        guard dayFirst != monthFirst else { return nil }
        return dayFirst ? .dayMonthYear : .monthDayYear
    }

    // MARK: The words in dates

    /// The words a locale's dates are written with.
    struct DateWords {
        /// Months by their names, long and short, in the locale's language and English, as `DateReading.plain` has them.
        var months: [String: Int] = [:]
        /// The days of the week, and words between a date's parts: "24 de diciembre de 2026".
        var others: Set<String> = []
        var order = DateOrder.dayMonthYear
        /// Whether its dates can't be read by these words alone: its calendar isn't Gregorian, or its months have names of
        /// several words.
        var needsFormatters = false
        /// Every word in a year of dates as the locale writes them, in its own calendar.
        var ownWords: Set<String> = []
        /// Whether it writes days and years as digits, not letters.
        var usesDigits = true

        /// Whether it's worth asking the formatters, which are slow to say no: a column can hold thousands of other texts.
        func mayBeInOwnStyle(_ reading: DateReading) -> Bool {
            reading.words.isEmpty || !usesDigits || !ownWords.isDisjoint(with: reading.words)
        }

        /// The month a word names, in full or shortened ("Sept"); nil when it could be two.
        func month(_ word: String) -> Int? {
            if let month = months[word] { return month }
            guard word.count >= 3 else { return nil }
            let found = Set(months.filter { $0.key.hasPrefix(word) }.values)
            return found.count == 1 ? found.first : nil
        }
    }

    private var words: DateWords {
        if let knownWords { return knownWords }
        let words = makeWords()
        knownWords = words
        return words
    }

    private func makeWords() -> DateWords {
        var words = DateWords()
        words.others = ["st", "nd", "rd", "th", "of", "the", "er", "º", "ª", "年", "月", "日", "년", "월", "일"]
        let gregorian = Calendar(identifier: .gregorian)
        let english = DateFormatter()
        english.locale = Locale(identifier: "en_US_POSIX")
        let own = makeDateFormatter(calendar: gregorian)
        for formatter in [own, english] {
            let names = [formatter.monthSymbols, formatter.standaloneMonthSymbols, formatter.shortMonthSymbols,
                         formatter.shortStandaloneMonthSymbols]
            for list in names.compactMap(\.self) {
                for (index, name) in list.enumerated() {
                    let parts = DateReading(name).words
                    // The locale's own names come first: "mar" is March in English and French, but not everywhere.
                    if parts.count == 1, !DateReading(name).hasDigits, words.months[parts[0]] == nil { words.months[parts[0]] = index + 1 }
                }
            }
            let weekdays = [formatter.weekdaySymbols, formatter.standaloneWeekdaySymbols, formatter.shortWeekdaySymbols,
                            formatter.shortStandaloneWeekdaySymbols]
            for name in weekdays.compactMap(\.self).joined() { words.others.formUnion(DateReading(name).words) }
        }
        // What the locale puts between a date's parts, from a date written out.
        if let day = CivilDate(year: 2026, month: 12, day: 24) {
            for style in [DateFormatter.Style.medium, .long, .full] {
                own.dateStyle = style
                own.timeStyle = .none
                words.others.formUnion(DateReading(own.string(from: day.noon)).words.filter { words.months[$0] == nil })
            }
        }
        // The Mac's own short style first: it can be changed in System Settings.
        own.dateStyle = .short
        words.order = Self.order(ofPattern: own.dateFormat) ?? .dayMonthYear

        words.needsFormatters = !isGregorian
        for step in 0..<26 {
            guard let day = CivilDate(year: 2026, month: 1, day: 3)?.adding(years: 0, months: 0, days: step * 15) else { continue }
            for style in [DateFormatter.Style.medium, .long, .full] {
                let shown = dateFormatter(.style(style)).string(from: day.noon), reading = DateReading(shown)
                words.ownWords.formUnion(reading.words)
                if !reading.hasDigits { words.usesDigits = false }
                if !words.needsFormatters, reading.day(order: words.order, words: words, today: day) != day { words.needsFormatters = true }
            }
        }
        return words
    }

    private static func order(ofPattern pattern: String?) -> DateOrder? {
        guard let pattern, let day = pattern.firstIndex(of: "d"), let month = pattern.firstIndex(where: { "ML".contains($0) }),
              let year = pattern.firstIndex(where: { "yur".contains($0) }) else { return nil }
        if year < day, year < month { return .yearMonthDay }
        return day < month ? .dayMonthYear : .monthDayYear
    }
}

/// A date as it was typed, taken apart: its numbers, and the words among them.
struct DateReading {
    /// The text tidied: digits as 0 to 9, plain spaces, no invisible marks and no time of day.
    let text: String
    private(set) var numbers: [Substring] = []
    /// Lowercase, without accents or the points that shorten them.
    private(set) var words: [String] = []

    init(_ typed: String) {
        text = Self.withoutTime(Self.tidied(typed))
        var word = ""
        func isPoint(_ scalar: Unicode.Scalar) -> Bool { scalar == "." || scalar == "'" || scalar == "’" }
        let scalars = text.unicodeScalars
        var position = scalars.startIndex
        while position != scalars.endIndex {
            let scalar = scalars[position]
            if ("0"..."9").contains(scalar) {
                if !word.isEmpty { words.append(Self.plain(word)); word = "" }
                let start = position
                while position != scalars.endIndex, ("0"..."9").contains(scalars[position]) { position = scalars.index(after: position) }
                numbers.append(text[start..<position])
                continue
            }
            if scalar.properties.isAlphabetic || [.nonspacingMark, .spacingMark].contains(scalar.properties.generalCategory) {
                word.unicodeScalars.append(scalar)
            } else if !isPoint(scalar), !word.isEmpty {
                words.append(Self.plain(word))
                word = ""
            }
            position = scalars.index(after: position)
        }
        if !word.isEmpty { words.append(Self.plain(word)) }
    }

    var hasDigits: Bool { !numbers.isEmpty }
    var isYearFirst: Bool { numbers.first?.utf8.count == 4 || numbers.first?.utf8.count == 8 }
    var usesDashes: Bool { words.isEmpty && !text.utf8.contains { $0 != UInt8(ascii: "-") && !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) } }

    /// The first two numbers of a date that ends in its year: "24/12/2026".
    var trailingYearNumbers: (first: Int, second: Int)? {
        guard words.isEmpty, numbers.count == 3, numbers[0].utf8.count <= 2, numbers[1].utf8.count <= 2, [2, 4].contains(numbers[2].utf8.count),
              let first = Int(numbers[0]), let second = Int(numbers[1]) else { return nil }
        return (first, second)
    }

    /// The day, its numbers in `order` where they could be in more than one. Without `today`, years need four digits.
    func day(order: DateOrder, words known: LocaleFormats.DateWords, today: CivilDate?) -> CivilDate? {
        let months = Set(words.filter { !known.others.contains($0) }.map(known.month))
        guard !months.contains(nil) else { return nil }
        // A word that's both a day of the week and a month ("mar" in Spanish) is the month when nothing else is.
        let named = months.compactMap(\.self).isEmpty ? Set(words.compactMap { known.months[$0] }) : Set(months.compactMap(\.self))
        if named.count == 1, numbers.count == 2, let month = named.first {
            let (day, year) = numbers[0].utf8.count == 4 ? (numbers[1], numbers[0]) : (numbers[0], numbers[1])
            guard day.utf8.count <= 2, let day = Int(day), let year = Self.year(year, today: today) else { return nil }
            return CivilDate(year: year, month: month, day: day)
        }
        guard months.isEmpty else { return nil }
        if numbers.count == 1, words.isEmpty, text.utf8.count == 8, let number = Int(numbers[0]), (1800...2200).contains(number / 10_000) {
            return CivilDate(year: number / 10_000, month: number / 100 % 100, day: number % 100)
        }
        guard numbers.count == 3, numbers[1].utf8.count <= 2, let second = Int(numbers[1]) else { return nil }
        if numbers[0].utf8.count == 4, numbers[2].utf8.count <= 2, let year = Int(numbers[0]), let day = Int(numbers[2]) {
            return CivilDate(year: year, month: second, day: day)
        }
        guard numbers[0].utf8.count <= 2, let first = Int(numbers[0]) else { return nil }
        if order == .yearMonthDay, numbers[2].utf8.count <= 2 {
            guard let year = Self.year(numbers[0], today: today), let day = Int(numbers[2]) else { return nil }
            return CivilDate(year: year, month: second, day: day)
        }
        guard let year = Self.year(numbers[2], today: today) else { return nil }
        let dayFirst = CivilDate(year: year, month: second, day: first), monthFirst = CivilDate(year: year, month: first, day: second)
        let isWritten = numbers[2].utf8.count == 4
        // Where one of the numbers is past 12 there's one way to read them; with a year of two digits, which could be the
        // year is a question too, so only the order expected will do.
        switch order {
        case .dayMonthYear: return dayFirst ?? (isWritten ? monthFirst : nil)
        case .monthDayYear: return monthFirst ?? (isWritten ? dayFirst : nil)
        case .yearMonthDay: return dayFirst == nil || monthFirst == nil || dayFirst == monthFirst ? dayFirst ?? monthFirst : nil
        }
    }

    /// How far back years of two digits go. The rest of their century is still to come.
    static let yearsBack = 80

    /// A year of four digits, or of two in the century that puts it from 80 years ago to 19 from now.
    private static func year(_ digits: Substring, today: CivilDate?) -> Int? {
        guard let number = Int(digits) else { return nil }
        if digits.utf8.count == 4 { return number }
        guard digits.utf8.count == 2, let today else { return nil }
        return year(number, from: today.year - yearsBack)
    }

    /// The first year ending in these two digits, from `earliest` on.
    static func year(_ digits: Int, from earliest: Int) -> Int {
        let year = earliest - earliest % 100 + digits
        return year < earliest ? year + 100 : year
    }

    // MARK: Tidying

    /// A word as words are compared: lowercase, without accents.
    static func plain(_ word: String) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func tidied(_ typed: String) -> String {
        let trimmed = typed.trimmed
        if trimmed.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) { return trimmed }
        var result = String.UnicodeScalarView()
        for scalar in trimmed.unicodeScalars {
            switch scalar {
            case "\u{200B}"..."\u{200F}", "\u{61C}", "\u{2066}"..."\u{2069}", "\u{202A}"..."\u{202E}", "\u{FEFF}": continue
            case "\u{2010}"..."\u{2015}", "\u{2212}": result.append("-")
            default:
                if scalar.properties.isWhitespace {
                    result.append(" ")
                } else if let digit = scalar.decimalDigit {
                    result.append(contentsOf: String(digit).unicodeScalars)
                } else {
                    result.append(scalar)
                }
            }
        }
        return String(result).trimmed
    }

    /// `text` without a time after the date, as spreadsheets and databases write them: "2026-12-24T00:00:00Z",
    /// "12/24/2026 12:00 AM". The day is the one written, whatever the time zone.
    private static func withoutTime(_ text: String) -> String {
        let bytes = text.utf8
        guard let colon = bytes.firstIndex(of: UInt8(ascii: ":")) else { return text }
        var start = colon, digits = 0
        while start != bytes.startIndex {
            let before = bytes.index(before: start)
            guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[before]) else { break }
            start = before
            digits += 1
        }
        guard (1...2).contains(digits), start != bytes.startIndex else { return text }
        let separator = bytes.index(before: start)
        guard [UInt8(ascii: " "), UInt8(ascii: "T"), UInt8(ascii: "t")].contains(bytes[separator]),
              bytes[start...].allSatisfy({ Self.timeBytes.contains($0) }) else { return text }
        return String(text[..<separator]).trimmingCharacters(in: [" ", ","])
    }

    private static let timeBytes = Set("0123456789:.,+- APMZUTCGapmzutcg".utf8)
}
