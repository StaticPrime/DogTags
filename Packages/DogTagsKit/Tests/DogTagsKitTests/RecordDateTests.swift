import Foundation
import Testing
@testable import DogTagsKit

/// Dates: the calendar, reading what's typed, and writing it in other locales and time zones.
@Suite struct RecordDateTests {
    private func stored(_ typed: String, _ locale: String = "en_US") -> String? {
        BadgeData.storedDate(from: typed, context: RecordSamples.context(locale))
    }

    // MARK: The calendar

    @Test func daysCountOnAndBack() throws {
        #expect(RecordSamples.day("1970-01-01").daysSince1970 == 0)
        #expect(RecordSamples.day("2000-03-01").daysSince1970 == 11_017)
        #expect(CivilDate(daysSince1970: -719_162)?.stored == "0001-01-01" && CivilDate(daysSince1970: -719_163) == nil)
        #expect(CivilDate(daysSince1970: 2_932_896)?.stored == "9999-12-31" && CivilDate(daysSince1970: 2_932_897) == nil)
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var last: CivilDate?
        // Every day for a few centuries, against the system's calendar.
        for days in -80_000...80_000 {
            let day = try #require(CivilDate(daysSince1970: days))
            #expect(day.daysSince1970 == days)
            if let last { #expect(last < day) }
            last = day
            guard days % 37 == 0 else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day.noon)
            #expect(parts.year == day.year && parts.month == day.month && parts.day == day.day)
        }
    }

    @Test func onlyRealDaysAreDates() {
        #expect(CivilDate(year: 2026, month: 2, day: 29) == nil && CivilDate(year: 2024, month: 2, day: 29) != nil)
        #expect(CivilDate(year: 1900, month: 2, day: 29) == nil && CivilDate(year: 2000, month: 2, day: 29) != nil)
        #expect(CivilDate(year: 2026, month: 13, day: 1) == nil && CivilDate(year: 2026, month: 0, day: 1) == nil && CivilDate(year: 0, month: 1, day: 1) == nil)
        for text in ["", "2026-12-24 ", "2026-1-24", "2026/12/24", "2026-02-30", "+026-12-24", "２０２６-12-24", "2026-12-2é"] {
            #expect(CivilDate(stored: text) == nil, "\(text)")
        }
    }

    @Test func monthsAndLeapDaysClamp() {
        func moved(_ day: String, _ years: Int = 0, _ months: Int = 0, _ days: Int = 0) -> String? {
            RecordSamples.day(day).adding(years: years, months: months, days: days)?.stored
        }
        #expect(moved("2026-01-31", 0, 1) == "2026-02-28")
        #expect(moved("2024-01-31", 0, 1) == "2024-02-29")
        #expect(moved("2024-02-29", 1) == "2025-02-28" && moved("2024-02-29", 4) == "2028-02-29")
        #expect(moved("2026-03-31", 0, -1) == "2026-02-28" && moved("2026-01-15", 0, -1) == "2025-12-15")
        #expect(moved("2026-12-24", 2, 6, 10) == "2029-07-04")
        #expect(moved("2026-01-31", 0, 1, 1) == "2026-03-01")
        #expect(moved("2026-12-24", 0, 0, -365) == "2025-12-24")
        #expect(moved("2026-12-24", 8000) == nil && moved("2026-12-24", -2026) == nil && moved("2026-12-24", .max, .max, .max) == nil)
        #expect(moved("2026-12-24", .min, .min, .min) == nil && moved("2026-12-24", 0, 0, .min) == nil)
    }

    // MARK: Reading

    @Test func datesAreReadTheLocalesWay() {
        #expect(stored("12/24/2026") == "2026-12-24" && stored("5/6/2026") == "2026-05-06")
        #expect(stored("5/6/2026", "en_GB") == "2026-06-05" && stored("24.12.2026", "de_DE") == "2026-12-24")
        #expect(stored("24. Dezember 2026", "de_DE") == "2026-12-24" && stored("3. März 2026", "de_DE") == "2026-03-03")
        #expect(stored("2026/5/6", "ja_JP") == "2026-05-06" && stored("26/5/6", "ja_JP") == "2026-05-06")
        #expect(stored("2026年5月6日", "ja_JP") == "2026-05-06" && stored("２０２６年５月６日", "ja_JP") == "2026-05-06")
        #expect(stored("٢٤/١٢/٢٠٢٦", "ar") == "2026-12-24" && stored("٢٤ ديسمبر، ٢٠٢٦", "ar_EG") == "2026-12-24")
        #expect(stored("24 de diciembre de 2026", "es_ES") == "2026-12-24" && stored("1er janvier 2027", "fr_FR") == "2027-01-01")
    }

    @Test func storedAndCommonFormsAreReadAnywhere() {
        let forms = ["2026-12-24", " 2026-12-24 ", "2026/12/24", "2026.12.24", "20261224", "24 Dec 2026", "Dec 24, 2026", "December 24, 2026", "24-Dec-2026",
                     "24 DECEMBER 2026", "Thursday, December 24, 2026", "Thu 24 Dec 2026", "24th December 2026", "Dec. 24 2026", "24Dec2026", "2026 Dec 24",
                     "2026-12-24T00:00:00Z", "2026-12-24T23:59:59.999-11:00", "2026-12-24 00:00:00", "2026-12-24 23:59:59 UTC", "24/12/2026", "12/24/2026",
                     "24.12.2026", "12/24/2026 12:00 AM", "12/24/2026, 11:59 PM"]
        for locale in ["en_US", "en_GB", "de_DE", "ar", "ja_JP", "fr_FR", "th_TH", "ar_SA@calendar=islamic-umalqura", "ja_JP@calendar=japanese", "fa_IR"] {
            for form in forms { #expect(stored(form, locale) == "2026-12-24", "\(form) in \(locale)") }
        }
    }

    @Test func whatIsntADateIsRefused() {
        for locale in ["en_US", "en_GB", "de_DE", "ar", "ja_JP", "th_TH"] {
            for text in ["", " ", "soon", "2/30/2026", "30/2/2026", "2026-02-30", "Feb 30, 2026", "2026-13-01", "13/13/2026", "31/11/2026", "11/31/2026",
                         "12/24", "Dec 2026", "2026", "24", "1.2.3", "555-0100", "555-010-0100", "10.0.0.1", "Room 12 Dec 2026", "12/24/2026 or later",
                         "1/2/3/4", "24/12/20266", "99999999999999999999/1/1", "2026-12-24-01", "0/0/0", "12242026", "May", "E-1001", "\u{0}"] {
                #expect(stored(text, locale) == nil, "\(text) in \(locale)")
            }
            #expect(stored(String(repeating: "1/", count: 10_000), locale) == nil)
        }
    }

    @Test func datesThatCouldBeTwoAreReadOnlyInTheLocalesOrder() {
        #expect(stored("26/12/24") == nil && stored("26/12/24", "en_GB") == "2024-12-26" && stored("26/12/24", "ja_JP") == "2026-12-24")
        #expect(stored("5/6/2026", "ja_JP") == nil && stored("6/6/2026", "ja_JP") == "2026-06-06")
    }

    @Test func yearsOfTwoDigitsAreNearby() {
        #expect(stored("12/24/26") == "2026-12-24" && stored("1/2/45") == "2045-01-02" && stored("1/2/46") == "1946-01-02")
        #expect(stored("1/2/85") == "1985-01-02" && stored("1/2/00") == "2000-01-02" && stored("5-Mar-99") == "1999-03-05")
        let later = RecordSamples.context(date: Date(timeIntervalSince1970: 4_000_000_000))
        #expect(BadgeData.storedDate(from: "1/2/46", context: later) == "2046-01-02")
    }

    /// What a badge shows can be typed back in, in the locale's calendar too.
    @Test(arguments: ["en_US", "en_GB", "en_CA", "de_DE", "fr_FR", "es_ES", "it_IT", "pt_BR", "nl_NL", "sv_SE", "da_DK", "fi_FI", "pl_PL", "cs_CZ", "hu_HU",
                      "ro_RO", "tr_TR", "ru_RU", "uk_UA", "el_GR", "he_IL", "ar", "ar_EG", "hi_IN", "th_TH", "vi_VN", "id_ID", "ja_JP", "ko_KR", "zh_CN",
                      "zh_TW", "ar_SA@calendar=islamic-umalqura", "ja_JP@calendar=japanese", "fa_IR", "he_IL@calendar=hebrew", "luo", "nyn"])
    func datesShownCanBeTypedBack(_ locale: String) {
        let field = DataField(name: "Date", kind: .date), context = RecordSamples.context(locale)
        for day in ["2026-12-24", "2026-01-02", "2025-05-31", "2024-02-29", "2026-09-08", "2027-03-01"] {
            let data = RecordSamples.data([field], [[day]])
            for format in [nil, "medium", "long", "short"] {
                let shown = data.displayValue(of: field, in: data.records[0], format: format, context: context)
                #expect(!shown.isEmpty && BadgeData.storedDate(from: shown, context: context) == day, "\(shown) in \(locale)")
            }
        }
    }

    // MARK: Showing

    @Test func datesAreShownInTheLocalesMediumStyle() {
        let field = DataField(name: "Date", kind: .date), data = RecordSamples.data([field], [["2026-12-24"]])
        func shown(_ locale: String) -> String { data.displayValue(of: field, in: data.records[0], context: RecordSamples.context(locale)) }
        #expect(shown("en_US") == "Dec 24, 2026" && shown("en_GB") == "24 Dec 2026" && shown("de_DE") == "24.12.2026" && shown("ja_JP") == "2026/12/24")
        #expect(shown("th_TH").contains("2569") && shown("ar_EG").contains("٢٠٢٦"))
        #expect(shown("ar_SA@calendar=islamic-umalqura").contains("١٤٤٨"))
        #expect(data.value(of: field, in: data.records[0], context: RecordSamples.context("th_TH")) == "2026-12-24")
    }

    @Test func oldDatesArentMovedByOldCalendars() {
        let field = DataField(name: "Date", kind: .date), data = RecordSamples.data([field], [["1500-03-01"], ["0044-03-15"]])
        #expect(data.displayValue(of: field, in: data.records[0], format: "yyyy-MM-dd", context: RecordSamples.context()) == "1500-03-01")
        #expect(data.displayValue(of: field, in: data.records[1], format: "MMM d", context: RecordSamples.context()) == "Mar 15")
    }

    static let zones = ["GMT", "Pacific/Kiritimati", "Pacific/Pago_Pago", "America/New_York", "Europe/London", "America/Sao_Paulo", "Asia/Kolkata",
                        "Australia/Lord_Howe", "Asia/Tehran", "Africa/Casablanca", "Pacific/Apia"]

    @Test(arguments: zones) func timeZonesDontMoveDates(_ zone: String) {
        let field = DataField(name: "Date", kind: .date)
        // Days when clocks change somewhere, and the ends of years.
        for day in ["2026-03-08", "2026-03-29", "2026-10-25", "2026-11-01", "2018-11-04", "2026-01-01", "2026-12-31", "2011-12-30"] {
            let data = RecordSamples.data([field], [[day]])
            for hour in [0.0, 11.99, 12, 23.99] {
                let context = RecordSamples.context(date: RecordSamples.day(day).noon.addingTimeInterval((hour - 12) * 3600), zone: zone)
                #expect(data.displayValue(of: field, in: data.records[0], format: "yyyy-MM-dd", context: context) == day)
                #expect(BadgeData.storedDate(from: "\(day)T00:00:00Z", context: context) == day)
                #expect(BadgeData.storedDate(from: data.displayValue(of: field, in: data.records[0], context: context), context: context) == day)
            }
        }
    }

    /// "Today" is the day on the Mac's own clock, up to midnight and from it on, on days when the clocks change too.
    @Test(arguments: zones) func todayIsTheDayInTheTimeZone(_ zone: String) throws {
        let field = DataField(name: "Today", kind: .computed), data = RecordSamples.data([field], [[]])
        let timeZone = try #require(TimeZone(identifier: zone))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        for month in [3, 4, 9, 10, 11, 12] {
            for day in 1...31 {
                guard let wanted = CivilDate(year: 2026, month: month, day: day) else { continue }
                let start = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
                let next = try #require(calendar.date(byAdding: .day, value: 1, to: start))
                for moment in [start, start.addingTimeInterval(9_000), next.addingTimeInterval(-1)] {
                    let context = ValueContext(date: moment, locale: Locale(identifier: "ar_SA"), timeZone: timeZone)
                    #expect(data.value(of: field, in: data.records[0], context: context) == wanted.stored)
                }
            }
        }
    }

    @Test func impossibleMomentsHaveNoDay() {
        let field = DataField(name: "Today", kind: .computed), data = RecordSamples.data([field], [[]])
        for seconds in [Double.nan, .infinity, -.infinity, 1e300, 1e12] {
            let context = RecordSamples.context(date: Date(timeIntervalSince1970: seconds))
            #expect(data.value(of: field, in: data.records[0], context: context).isEmpty)
            #expect(BadgeData.storedDate(from: "2026-12-24", context: context) == "2026-12-24")
            _ = BadgeData.storedDate(from: "1/2/26", context: context)
        }
    }
}
