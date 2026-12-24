import Foundation
import Testing
@testable import DogTagsKit

/// Reading numbers as locales write them.
@Suite struct RecordNumberTests {
    private func read(_ text: String, _ locale: String = "en_US") -> String? {
        LocaleFormats.formats(for: Locale(identifier: locale)).number(from: text)?.text
    }

    @Test func plainNumbersAreReadAnywhere() {
        for locale in ["en_US", "en_GB", "de_DE", "ar", "ar_EG", "ja_JP", "fr_FR", "de_CH", "en_IN", "sv_SE"] {
            #expect(read("42", locale) == "42" && read("-42", locale) == "-42" && read("1250.5", locale) == "1250.5" && read("007", locale) == "7")
            #expect(read("0.50", locale) == "0.5" && read("-0", locale) == "0" && read("+3", locale) == "3" && read(".5", locale) == "0.5")
            #expect(read("1,250.50", locale) == "1250.5" && read("1.250,50", locale) == "1250.5" && read("0,123", locale) == "0.123")
        }
    }

    @Test func separatorsAreTheLocales() {
        #expect(read("1,234") == "1234" && read("1.234") == "1.234" && read("1,234,567") == "1234567" && read("1,5") == "1.5")
        #expect(read("1,234", "de_DE") == "1.234" && read("1.234", "de_DE") == "1234" && read("1.234.567,8", "de_DE") == "1234567.8")
        #expect(read("1 234,5", "fr_FR") == "1234.5" && read("1\u{202F}234\u{202F}567", "fr_FR") == "1234567" && read("1’234.5", "de_CH") == "1234.5")
        #expect(read("12,34,567", "en_IN") == "1234567" && read("١٬٢٥٠٫٥", "ar_EG") == "1250.5" && read("−5", "sv_SE") == "-5")
    }

    @Test func whatIsntANumberIsRefused() {
        for text in ["", "-", ".", ",", "+", "1-2", "555 0100", "555-0100", "1.2.3", "10.0.0.1", "12E4", "0x10", "inf", "nan", "1,,2", "1,2,3", "12%", "$5", "5.",
                     "--5", "½", "٣x", "1,23,4", String(repeating: "9", count: 200)] {
            #expect(read(text) == nil, "\(text)")
        }
    }

    @Test func longNumbersAreExact() throws {
        let formats = LocaleFormats.formats(for: Locale(identifier: "en_US"))
        let first = try #require(formats.number(from: "12345678901234567890")), second = try #require(formats.number(from: "12345678901234567891"))
        #expect(first != second && first < second && first == formats.number(from: "0012345678901234567890.0"))
    }

    // MARK: As records keep them

    private func stored(_ typed: String, _ locale: String = "en_US") -> String? {
        BadgeData.storedNumber(from: typed, context: RecordSamples.context(locale))
    }

    @Test func numbersAreKeptInOneForm() {
        #expect(stored("1,250.50") == "1250.50" && stored("1.250,50", "de_DE") == "1250.50" && stored("1 250,50", "fr_FR") == "1250.50")
        #expect(stored("1,234") == "1234" && stored("1,234", "de_DE") == "1.234" && stored("1.234", "de_DE") == "1234" && stored("1.234") == "1.234")
        #expect(stored("١٬٢٥٠٫٥٠", "ar_EG") == "1250.50" && stored("۱۲۳", "fa_IR") == "123" && stored("−5", "sv_SE") == "-5" && stored("1’250.5", "de_CH") == "1250.5")
        // Every digit typed.
        #expect(stored(" 007 ") == "007" && stored("0.50") == "0.50" && stored("-0012.300") == "-0012.300" && stored("12345678901234567890.10") == "12345678901234567890.10")
        #expect(stored("+5") == "5" && stored(".5") == "0.5" && stored("-,5", "de_DE") == "-0.5" && stored("-0") == "0" && stored("-0.0") == "0.0")
        for typed in ["", " ", "n/a", "1.2.3", "555-0100", "12E4", "5.", "½", String(repeating: "9", count: 65)] { #expect(stored(typed) == nil, "\(typed)") }
    }

    @Test func onlyOneFormIsReadBack() {
        for text in ["1250.5", "-3", "007", "0.50", " 42 ", "1.234"] { #expect(ExactNumber(stored: text) != nil, "\(text)") }
        for text in ["", "-", ".", "1,250", "1,250.50", "+5", ".5", "5.", "--5", "- 5", "1 250", "٤٢", "1.2.3", "1e5", "−5", String(repeating: "9", count: 65)] {
            #expect(ExactNumber(stored: text) == nil, "\(text)")
            #expect(BadgeData.shownNumber(from: text) == nil, "\(text)")
        }
        // Text that's the same number whichever mark the decimals have.
        #expect(["1,250.50", "1.250,50", "1250,50", "٤٢", "1250.5"].compactMap(ExactNumber.init(anywhere:)).map(\.text) == ["1250.5", "1250.5", "1250.5", "42", "1250.5"])
        #expect(ExactNumber(anywhere: "1,250") == nil && ExactNumber(anywhere: "1.250")?.text == "1.25" && ExactNumber(anywhere: "E-12") == nil)
    }

    /// What's shown for editing is what's kept, in every locale there is.
    @Test func whatsShownIsReadBackTheSame() {
        for identifier in Locale.availableIdentifiers {
            let context = RecordSamples.context(identifier)
            for kept in ["1.234", "1234", "-12.345", "0.50", "007", "1234567.891", "0", "-0.125"] {
                let shown = BadgeData.shownNumber(from: kept, context: context) ?? ""
                #expect(BadgeData.storedNumber(from: shown, context: context) == kept, "\(identifier): \(kept) as \(shown)")
            }
        }
    }

    @Test func otherKindsKeepWhatsTyped() {
        let german = RecordSamples.context("de_DE")
        #expect(BadgeData.storedValue(from: "1.250,5", kind: .number, context: german) == "1250.5" && BadgeData.storedValue(from: "24.12.2026", kind: .date, context: german) == "2026-12-24")
        #expect(BadgeData.storedValue(from: "n/a", kind: .number, context: german) == "n/a" && BadgeData.storedValue(from: "1.250,5", kind: .text, context: german) == "1.250,5")
        // A field that becomes one for numbers.
        var data = RecordSamples.data([DataField(name: "Rate"), DataField(name: "Note")], [["1.250,5", "1.250,5"], ["n/a", ""], ["", "x"]])
        data.fields[0].kind = .number
        for field in data.fields { data.storeValues(of: field.id, context: german) }
        #expect(data.records.map { record in data.fields.map { record[$0.id] } } == [["1250.5", "1.250,5"], ["n/a", ""], ["", "x"]])
    }

    @Test func numbersAreInOrder() throws {
        let formats = LocaleFormats.formats(for: Locale(identifier: "en_US"))
        let ordered = ["-1000", "-12.5", "-12.45", "-1", "0", "0.05", "0.5", "1", "9", "10", "10.1", "10.11", "100"].compactMap(formats.number(from:))
        #expect(ordered.count == 13 && ordered.shuffled().sorted() == ordered)
    }
}
