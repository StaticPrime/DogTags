import Foundation

/// Calendar dates as days from 1970-01-01, as tables write them ("2026-12-24"), and times of day ("14:30").
enum TableDate {
    /// Days from 1970-01-01 to a date of the Gregorian calendar.
    static func days(year: Int, month: Int, day: Int) -> Int {
        let shifted = month <= 2 ? year - 1 : year
        let era = (shifted >= 0 ? shifted : shifted - 399) / 400
        let yearOfEra = shifted - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    /// "2026-12-24" for days from 1970-01-01, in the years 1 to 9999.
    static func text(days: Int) -> String {
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        return padded(yearOfEra + era * 400 + (month <= 2 ? 1 : 0), 4) + "-" + padded(month, 2) + "-" + padded(day, 2)
    }

    /// "14:30", or "14:30:15" when there are seconds; hours keep counting past 24.
    static func clock(seconds: Int) -> String {
        let minutes = padded(seconds / 3600, 2) + ":" + padded(seconds / 60 % 60, 2)
        return seconds % 60 == 0 ? minutes : minutes + ":" + padded(seconds % 60, 2)
    }

    /// Reads "2024-03-01", "2024-03-01T13:30:00.5Z" or "T13:30" as days from 1970-01-01 and seconds from midnight. A time
    /// zone is passed over: spreadsheets hold the time on the clock. Nil when it isn't a date.
    static func parse(_ text: String) -> (days: Int?, seconds: Int?)? {
        var rest = Array(text.utf8)[...]
        while rest.first == 0x20 { rest.removeFirst() }
        while rest.last == 0x20 { rest.removeLast() }
        func number(_ count: Int) -> Int? {
            guard rest.count >= count, rest.prefix(count).allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
            defer { rest = rest.dropFirst(count) }
            return rest.prefix(count).reduce(0) { $0 * 10 + Int($1 - 0x30) }
        }
        func skip(_ byte: UInt8) -> Bool {
            guard rest.first == byte else { return false }
            rest.removeFirst()
            return true
        }
        let dash = UInt8(ascii: "-"), colon = UInt8(ascii: ":")
        var days: Int?
        if rest.first != UInt8(ascii: "T") {
            guard let year = number(4), skip(dash), let month = number(2), skip(dash), let day = number(2), year >= 1,
                  (1...12).contains(month), (1...length(ofMonth: month, year: year)).contains(day) else { return nil }
            days = self.days(year: year, month: month, day: day)
        }
        guard !rest.isEmpty else { return (days, nil) }
        guard skip(UInt8(ascii: "T")) || skip(0x20), let hour = number(2), skip(colon), let minute = number(2), hour <= 24, minute < 60 else {
            return nil
        }
        var second = 0
        if skip(colon) {
            guard let value = number(2), value <= 60 else { return nil }
            second = value
        }
        return (days, hour * 3600 + minute * 60 + second)
    }

    private static func length(ofMonth month: Int, year: Int) -> Int {
        switch month {
        case 2: year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    private static func padded(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return text.count >= width ? text : String(repeating: "0", count: width - text.count) + text
    }
}
