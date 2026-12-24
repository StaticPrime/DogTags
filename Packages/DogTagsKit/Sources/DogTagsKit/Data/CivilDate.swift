import Foundation

/// A day in the Gregorian calendar, with no time and no time zone, so nothing can move it to the day before or after. It's
/// what a date field holds, whatever calendar the Mac uses.
struct CivilDate: Hashable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    /// The years a date can be in: the ones "2026-12-24" has room for.
    static let years = 1...9999

    /// Nil when there's no such day, as in February 30.
    init?(year: Int, month: Int, day: Int) {
        guard Self.years.contains(year), (1...12).contains(month), day >= 1, day <= Self.days(inMonth: month, of: year) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// A day exactly as records keep it: "2026-12-24".
    init?(stored: String) {
        guard stored.utf8.count == 10 else { return nil }
        var numbers = [0, 0, 0], part = 0
        for (place, byte) in stored.utf8.enumerated() {
            if place == 4 || place == 7 {
                guard byte == UInt8(ascii: "-") else { return nil }
                part += 1
            } else {
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
                numbers[part] = numbers[part] * 10 + Int(byte - UInt8(ascii: "0"))
            }
        }
        self.init(year: numbers[0], month: numbers[1], day: numbers[2])
    }

    /// The day it is at a moment, in a time zone.
    init?(_ date: Date, in timeZone: TimeZone) {
        let seconds = date.timeIntervalSince1970
        guard seconds.isFinite, abs(seconds) < 1e12 else { return nil }
        self.init(daysSince1970: Int(((seconds + Double(timeZone.secondsFromGMT(for: date))) / 86_400).rounded(.down)))
    }

    /// Counting days on from January 1, 1970, in 400-year eras that begin on March 1, so the leap day comes last.
    init?(daysSince1970 days: Int) {
        guard (-719_162...2_932_896).contains(days) else { return nil }
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        self.init(year: yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month: month, day: dayOfYear - (153 * shiftedMonth + 2) / 5 + 1)
    }

    var daysSince1970: Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    /// "2026-12-24".
    var stored: String {
        func padded(_ number: Int, _ width: Int) -> String {
            let digits = String(number)
            return String(repeating: "0", count: max(width - digits.count, 0)) + digits
        }
        return "\(padded(year, 4))-\(padded(month, 2))-\(padded(day, 2))"
    }

    /// Noon of the day in Greenwich, as far as can be from either of the days beside it.
    var noon: Date { Date(timeIntervalSince1970: Double(daysSince1970) * 86_400 + 43_200) }

    /// The day so many years and months on, then so many days. A day the month doesn't have becomes its last: a month after
    /// January 31 is February 28, or 29. Nil past the years a date can be in.
    func adding(years: Int, months: Int, days: Int) -> CivilDate? {
        let (yearsInMonths, tooManyYears) = years.multipliedReportingOverflow(by: 12)
        let (moved, tooManyMonths) = yearsInMonths.addingReportingOverflow(months)
        guard !tooManyYears, !tooManyMonths, abs(Double(moved)) < 1e6 else { return nil }
        let month = year * 12 + self.month - 1 + moved
        guard month >= 12, month < (Self.years.upperBound + 1) * 12 else { return nil }
        let day = min(day, Self.days(inMonth: month % 12 + 1, of: month / 12))
        guard abs(Double(days)) < 1e8, let start = CivilDate(year: month / 12, month: month % 12 + 1, day: day) else { return nil }
        return days == 0 ? start : CivilDate(daysSince1970: start.daysSince1970 + days)
    }

    static func days(inMonth month: Int, of year: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }
}

extension CivilDate: Comparable {
    static func < (lhs: CivilDate, rhs: CivilDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}
