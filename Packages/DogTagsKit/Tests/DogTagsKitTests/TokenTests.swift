import Foundation
import Testing
@testable import DogTagsKit

/// Finding fields' tokens in text, and renaming them.
@Suite struct TokenTests {
    private func names(_ text: String) -> [String] {
        FieldTokens.tokens(in: text).map { token in token.format.map { "\(token.name)|\($0)" } ?? token.name }
    }

    @Test func tokensAreFound() {
        let text = "Hi {Full Name}, until {Expires|MMM d, yyyy}!"
        let tokens = FieldTokens.tokens(in: text)
        #expect(tokens.map(\.name) == ["Full Name", "Expires"])
        #expect(tokens.map(\.format) == [nil, "MMM d, yyyy"])
        #expect(tokens.map { String(text[$0.range]) } == ["{Full Name}", "{Expires|MMM d, yyyy}"])
    }

    @Test func oddTextIsReadSafely() {
        #expect(names("").isEmpty && names("{").isEmpty && names("}").isEmpty && names("{}").isEmpty && names("{ }").isEmpty)
        #expect(names("{|upper}").isEmpty && names("{Name").isEmpty && names("Name}").isEmpty)
        #expect(names("{{Name}}") == ["Name"])
        #expect(names("{a {b} c}") == ["b"])
        #expect(names("{Name|a|b}") == ["Name|a|b"])
        #expect(names("{Name|}") == ["Name|"])
        #expect(names("{ Name }") == ["Name"])
        #expect(names("{Na\nme}{Na\r\nme}{Na\u{2028}me}{B}") == ["B"])
        #expect(names("{Имя}{名前}{👩‍👩‍👧}{É}") == ["Имя", "名前", "👩‍👩‍👧", "É"])
        // A mark that combines with a brace doesn't hide it.
        #expect(names("{A}\u{301}{B}") == ["A", "B"])
    }

    @Test func tokensInTextFromElsewhereAreFound() {
        let text = NSString(string: "Ünïcode {Name} 👋 {ID|0000}") as String
        #expect(FieldTokens.tokens(in: text).map { String(text[$0.range]) } == ["{Name}", "{ID|0000}"])
    }

    @Test func fieldsNamesAreChecked() {
        for name in ["Name", "E-mail (work)", "#", "名前", "a:b", " Name "] { #expect(FieldTokens.isValidName(name), "\(name)") }
        for name in ["", " ", "\t", "a{b", "a}b", "a|b", "a\nb", "a\rb", "a\r\nb", "a\u{2028}b", "a\u{85}b", "\u{200B}", "{\u{301}"] {
            #expect(!FieldTokens.isValidName(name), "\(name.debugDescription)")
        }
    }

    @Test func renamingKeepsFormatsAndOtherText() {
        #expect(FieldTokens.renaming("name", to: "Full Name", in: "{Name}, { NAME |upper} {Named} {ID} Name") == "{Full Name}, {Full Name|upper} {Named} {ID} Name")
        #expect(FieldTokens.renaming("Name", to: "Bad}Name", in: "{Name}") == "{Name}")
        #expect(FieldTokens.renaming("Other", to: "New", in: "{Name}") == "{Name}")
        #expect(FieldTokens.renaming("A", to: "B", in: "{A}") == "{B}")
        #expect(FieldTokens.renaming("A", to: "B", in: "x{A}{A}y") == "x{B}{B}y")
    }

    @Test func aFieldsTokenIsFoundAgain() {
        let field = DataField(name: "Expires", kind: .date)
        #expect(FieldTokens.token(for: field) == "{Expires}")
        #expect(FieldTokens.tokens(in: FieldTokens.token(for: field, format: "yyyy")).first?.format == "yyyy")
    }

    /// Random braces, bars and letters: every token found is where it says, and renaming one field leaves the rest.
    @Test func randomTextIsSafe() {
        var random = SeededRandom(1)
        let pieces = ["{", "}", "|", "Name", "ID", " ", "\n", "\r\n", "é", "e\u{301}", "👩‍👩‍👧", "\u{301}", "\u{0}", "0000", "'", "MMM", "\u{200F}"]
        let data = RecordSamples.data(["Name", "ID"], [["{ID}", "}{"]])
        for _ in 0..<20_000 {
            let text = (0..<Int.random(in: 0...12, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            var end = text.startIndex
            for token in FieldTokens.tokens(in: text) {
                #expect(token.range.lowerBound >= end)
                end = token.range.upperBound
                let found = text[token.range]
                #expect(found.utf8.first == UInt8(ascii: "{") && found.utf8.last == UInt8(ascii: "}"))
                #expect(FieldTokens.isValidName(token.name))
            }
            let renamed = FieldTokens.renaming("Name", to: "Other", in: text)
            #expect(FieldTokens.tokens(in: renamed).count == FieldTokens.tokens(in: text).count)
            _ = data.merging(text, for: data.records[0], context: RecordSamples.context())
        }
    }
}
