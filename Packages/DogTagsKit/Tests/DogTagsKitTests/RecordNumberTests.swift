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

    @Test func numbersAreInOrder() throws {
        let formats = LocaleFormats.formats(for: Locale(identifier: "en_US"))
        let ordered = ["-1000", "-12.5", "-12.45", "-1", "0", "0.05", "0.5", "1", "9", "10", "10.1", "10.11", "100"].compactMap(formats.number(from:))
        #expect(ordered.count == 13 && ordered.shuffled().sorted() == ordered)
    }
}
