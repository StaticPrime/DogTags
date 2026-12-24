import Foundation
import Testing
@testable import DogTagsKit

/// What tokens' formats do to values.
@Suite struct TokenFormatTests {
    private func show(_ value: String, _ format: String?, kind: FieldKind = .text, locale: String = "en_US") -> String {
        let field = DataField(name: "Value", kind: kind)
        let data = RecordSamples.data([field], [[value]])
        return data.displayValue(of: field, in: data.records[0], format: format, context: RecordSamples.context(locale))
    }

    @Test func textFormats() {
        #expect(show("Ana Silva", "upper") == "ANA SILVA")
        #expect(show("Ana Silva", "lower") == "ana silva")
        #expect(show("ana maria silva", "initials") == "AMS")
        #expect(show("Ana Maria Silva", "first") == "Ana")
        #expect(show("Ana Maria Silva", "last") == "Silva")
        #expect(show("Silva, Ana", "first") == "Silva")
        #expect(show("  Ana  ", "last") == "Ana")
        #expect(show("élodie (bo) 3rd", "initials") == "ÉB3")
        #expect(show("Ana", " UPPER ") == "ANA")
        #expect(show("", "upper").isEmpty)
    }

    @Test func titleCaseLeavesNamesTheirCapitals() {
        #expect(show("ANA SILVA", "title") == "Ana Silva")
        #expect(show("jean-luc o'neil", "title") == "Jean-Luc O'Neil")
        #expect(show("ana’s team", "title") == "Ana’s Team")
        #expect(show("Ronan McDonald", "title") == "Ronan McDonald")
        #expect(show("straße 5b  élan", "title") == "Straße 5b  Élan")
        #expect(show("(security) team", "title") == "(Security) Team")
        #expect(show("山田 太郎", "title") == "山田 太郎")
    }

    @Test func caseFollowsTheLocale() {
        #expect(show("izmir", "upper", locale: "tr_TR") == "İZMİR")
        #expect(show("izmir", "upper", locale: "en_US") == "IZMIR")
    }

    @Test func zerosAreAddedToWholeNumbers() {
        #expect(show("42", "0000") == "0042")
        #expect(show("123456", "0000") == "123456")
        #expect(show("007", "0000") == "0007")
        #expect(show("00042", "000") == "00042")
        #expect(show("-7", "000") == "-007")
        #expect(show("1024", "00000", kind: .number) == "01024" && show("007.0", "0000", kind: .number) == "0007")
        #expect(show("12345678901234567890123", "0000000000000000000000000") == "0012345678901234567890123")
        #expect(show("12.5", "0000") == "12.5")
        #expect(show("E-12", "0000") == "E-12")
        #expect(show("٤٢", "0000", locale: "ar") == "0042")
        #expect(show("42", "0000", locale: "ar") == "0042")
    }

    @Test func numberPatterns() {
        #expect(show("1250.5", "#,##0") == "1,251")
        #expect(show("1250.5", "#,##0.00") == "1,250.50")
        #expect(show("1250.5", "0.00") == "1250.50")
        #expect(show("0.125", "0.00") == "0.13")
        #expect(show("-3", "0.0") == "-3.0")
        #expect(show("1250.5", "$#,##0.00") == "$1,250.50")
        #expect(show("0.5", "0%") == "50%")
        #expect(show("1234567.891", "#,##0.##") == "1,234,567.89")
        #expect(show("1250.5", "#,##0.00", locale: "de_DE") == "1.250,50")
        #expect(show("1.250,5", "#,##0.00", locale: "de_DE") == "1.250,50" && show("1.250,5", "#,##0.00") == "1,250.50")
        // Over a thousand on one Mac and a little over one on another: it stays as it was typed.
        #expect(show("1,250", "0.00") == "1,250" && show("1,250", "0.00", locale: "de_DE") == "1,250")
        #expect(show("1.234", "0.00", kind: .number) == "1.23" && show("1.234", "0.00", kind: .number, locale: "de_DE") == "1,23")
        #expect(show("1250.5", "#,##0.00", locale: "en_GB") == "1,250.50")
        #expect(show("1250.5", "#,##0.00", locale: "ja_JP") == "1,250.50")
        #expect(show("123456789012345678.25", "#,##0.00") == "123,456,789,012,345,678.25")
        #expect(show("many", "#,##0") == "many")
    }

    @Test func datePatterns() {
        for kind in [FieldKind.date, .text] {
            #expect(show("2026-12-24", "MMM d, yyyy", kind: kind) == "Dec 24, 2026")
            #expect(show("2026-12-24", "yyyyMMdd", kind: kind) == "20261224")
            #expect(show("2026-12-24", "EEEE", kind: kind) == "Thursday")
            #expect(show("2026-12-24", "d. MMMM yyyy", kind: kind, locale: "de_DE") == "24. Dezember 2026")
            #expect(show("2026-12-24", "'Until' MM/yy", kind: kind) == "Until 12/26")
        }
        #expect(show("2026-12-24", nil, kind: .text) == "2026-12-24")
        #expect(show("2026-12-24", "short", kind: .date) == "12/24/26")
        #expect(show("2026-12-24", "medium", kind: .date) == "Dec 24, 2026")
        #expect(show("2026-12-24", "Long", kind: .date) == "December 24, 2026")
        #expect(show("2026-12-24", "long", kind: .date, locale: "en_GB") == "24 December 2026")
        #expect(show("2026-12-24", "upper", kind: .date) == "DEC 24, 2026")
    }

    /// Patterns people type from habit mean what they look like: there are no minutes in a date, and the year is its own
    /// even when its last week belongs to the next.
    @Test func commonSlipsInDatePatternsArePutRight() {
        #expect(show("2026-12-31", "yyyy-mm-dd", kind: .date) == "2026-12-31")
        #expect(show("2026-12-31", "DD/MM/YYYY", kind: .date) == "31/12/2026")
        #expect(show("2026-12-31", "dd MMM YYYY", kind: .date) == "31 Dec 2026")
        #expect(show("2026-12-31", "yyyy-DDD", kind: .date) == "2026-365")
    }

    @Test func unknownFormatsShowTheValueAsItIs() {
        for format in ["", " ", "loud", "HH:mm", "'open", "--", "#0#", "0.0.0", "0,", "5", "short date", String(repeating: "y", count: 500)] {
            #expect(show("2026-12-24", format, kind: .date) == "Dec 24, 2026", "\(format)")
            #expect(show("Ana", format) == "Ana", "\(format)")
            #expect(show("12.5", format, kind: .number) == "12.5", "\(format)")
        }
        // Formats for something else.
        #expect(show("Ana", "short") == "Ana" && show("Ana", "yyyy") == "Ana" && show("2026-12-24", "0000", kind: .date) == "Dec 24, 2026")
    }

    /// With no format, a number has the locale's digits and decimal sign, and every digit that's kept.
    @Test func numbersFollowTheLocale() {
        #expect(show("1250.5", "#,##0.00", locale: "ar_EG") == "١٬٢٥٠٫٥٠" && show("1250.50", nil, kind: .number, locale: "ar_EG") == "١٢٥٠٫٥٠")
        #expect(show("1250.50", nil, kind: .number) == "1250.50" && show("1250.50", nil, kind: .number, locale: "de_DE") == "1250,50")
        #expect(show("-0012.3", nil, kind: .number, locale: "fr_FR") == "-0012,3" && show("1250.5", "upper", kind: .number, locale: "de_DE") == "1250,5")
        // Text stays as it was typed, and so does what isn't a number.
        #expect(show("1250.5", nil, locale: "de_DE") == "1250.5" && show("n/a", nil, kind: .number, locale: "de_DE") == "n/a")
    }
}
