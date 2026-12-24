import Foundation
import Testing
@testable import DogTagsKit

/// What's written to a magnetic stripe's tracks, against the tables in ISO/IEC 7811 and bits worked out by hand.
@Suite struct StripeWritingTests {
    private func text(_ bits: [Bool]) -> String { bits.map { $0 ? "1" : "0" }.joined() }

    /// The standard's own tables, as they're printed: the lowest bit first and the parity last.
    private static let digits: [(Character, String)] = [
        ("0", "00001"), ("1", "10000"), ("2", "01000"), ("3", "11001"), ("4", "00100"), ("5", "10101"), ("6", "01101"), ("7", "11100"),
        ("8", "00010"), ("9", "10011"), (":", "01011"), ("<", "00111"), ("=", "10110"), (">", "01110"),
    ]
    private static let letters: [(Character, String)] = [
        (" ", "0000001"), ("0", "0000100"), ("9", "1001100"), ("A", "1000011"), ("B", "0100011"), ("M", "1011011"), ("Z", "0101111"), ("/", "1111001"),
        ("^", "0111110"), ("-", "1011000"), (".", "0111000"),
    ]

    @Test(arguments: [StripeTrack.two, .three]) func digitsHaveTheStandardsBits(_ track: StripeTrack) throws {
        for (character, bits) in Self.digits {
            let written = text(try track.bits(try track.marked(String(character))))
            #expect(written.hasPrefix("11010" + bits + "11111") && written.count == 20, "\(character): \(written)")
        }
    }

    @Test func lettersHaveTheStandardsBits() throws {
        for (character, bits) in Self.letters {
            let written = text(try StripeTrack.one.bits(try StripeTrack.one.marked(String(character))))
            #expect(written.hasPrefix("1010001" + bits + "1111100") && written.count == 28, "\(character): \(written)")
        }
    }

    /// The check character: each place's ones, even in number across the whole track.
    @Test func checkCharactersAreWorkedOut() throws {
        // 1011 ^ 0001 ^ 1111 = 0101, and two ones make the parity 1.
        #expect(text(try StripeTrack.two.bits(";1?")) == "11010" + "10000" + "11111" + "10101")
        // 1 to 7 cancel out, 8 ^ 9 is 1, and 0 adds nothing: the same as for 1.
        #expect(text(try StripeTrack.two.bits(";1234567890?")) == "11010" + "10000" + "01000" + "11001" + "00100" + "10101" + "01101" + "11100"
            + "00010" + "10011" + "00001" + "11111" + "10101")
        // 000101 ^ 100001 ^ 011111 = 111011, and five ones make the parity 0.
        #expect(text(try StripeTrack.one.bits("%A?")) == "1010001" + "1000011" + "1111100" + "1101110")
    }

    @Test func marksAreAdded() throws {
        #expect(try StripeTrack.one.marked("ANA SILVA^000123") == "%ANA SILVA^000123?")
        #expect(try StripeTrack.two.marked("000123=20281231") == ";000123=20281231?")
        #expect(try StripeTrack.three.marked("7") == ";7?")
        // An empty track is left alone.
        for track in StripeTrack.allCases {
            #expect(try track.marked("").isEmpty)
            #expect(try track.bits("").isEmpty)
        }
    }

    @Test func smallLettersBecomeCapitals() throws {
        #expect(try StripeTrack.one.marked("Ana Silva") == "%ANA SILVA?")
        #expect(StripeTrack.one.allows("a") && StripeTrack.one.changesLetters(of: "Ana") && !StripeTrack.one.changesLetters(of: "ANA 7"))
        #expect(StripeTrack.one.written("straße é ı") == "STRAßE é ı")
        #expect(try StripeTrack.one.bits("%ana?") == StripeTrack.one.bits("%ANA?"))
        #expect(!StripeTrack.two.allows("a") && !StripeTrack.two.changesLetters(of: "a") && StripeTrack.two.written("a") == "a")
    }

    @Test func whatEachTrackTakes() {
        let ascii = (0..<128).map { Character(UnicodeScalar($0)!) }
        #expect(String(ascii.filter(StripeTrack.one.allows)) == " !\"#$&'()*+,-./0123456789:;<=>@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_abcdefghijklmnopqrstuvwxyz")
        for track in [StripeTrack.two, .three] { #expect(String(ascii.filter(track.allows)) == "0123456789:<=>") }
        // Not the like of them either: other scripts' digits, wide letters, letters with accents, line breaks.
        for character in ["é", "e\u{301}", "٣", "１", "Ａ", "ı", "ſ", "\r\n", "🙂", "7\u{301}", "7\u{FE0F}\u{20E3}"] as [Character] {
            for track in StripeTrack.allCases { #expect(!track.allows(character), "\(character)") }
        }
    }

    @Test(arguments: [(StripeTrack.one, 76), (.two, 37), (.three, 104)]) func tracksHoldSoMany(_ track: StripeTrack, most: Int) throws {
        #expect(track.capacity == most)
        let full = try track.marked(String(repeating: "7", count: most))
        // The marks and the check character make it the standard's 79, 40 and 107.
        #expect(full.count == most + 2)
        #expect(try track.bits(full).count == (most + 3) * (track == .one ? 7 : 5))
        #expect(throws: StripeError.tooLong(track, count: most + 1, most: most)) { try track.marked(String(repeating: "7", count: most + 1)) }
        #expect(throws: StripeError.tooLong(track, count: most + 1, most: most)) { try track.bits("\(track.startMark)\(String(repeating: "7", count: most + 1))?") }
    }

    @Test func bitsAreOnlyForMarkedText() {
        for (track, text) in [(StripeTrack.one, "ANA"), (.one, ";ANA?"), (.two, "12?"), (.two, ";12"), (.two, "?"), (.three, ";")] {
            #expect(throws: StripeError.notMarked(track), "\(text)") { try track.bits(text) }
        }
        #expect(throws: StripeError.characterNotAllowed(";", .two)) { try StripeTrack.two.bits(";1;2?") }
        #expect(throws: StripeError.characterNotAllowed("?", .one)) { try StripeTrack.one.bits("%A?B?") }
    }

    @Test func errorsAreSentences() {
        func message(_ track: StripeTrack, _ text: String) -> String {
            do { return try track.marked(text) } catch { return error.localizedDescription }
        }
        #expect(message(.two, "12A") == "Track 2 takes only digits and : < = >, not “A”.")
        #expect(message(.three, "1 2") == "Track 3 takes only digits and : < = >, not spaces.")
        #expect(message(.two, "1\n2") == "Track 2 takes only digits and : < = >, not line breaks.")
        #expect(message(.one, "José") == "Track 1 takes plain letters, digits and most punctuation, not “é”.")
        #expect(message(.one, "%ANA?") == "Track 1 can’t have “%” in it: it marks where the track starts, and is added for you.")
        #expect(message(.two, "12?") == "Track 2 can’t have “?” in it: it marks where the track ends, and is added for you.")
        #expect(message(.two, String(repeating: "1", count: 40)) == "Track 2 holds 37 characters, and this is 40.")
        #expect(StripeError.notMarked(.one).localizedDescription == "Track 1 needs its start and end marks.")
    }

    /// Reads bits back as a card reader does, checking every parity.
    private func read(_ bits: [Bool], _ track: StripeTrack) -> String? {
        let places = track == .one ? 6 : 4, first: UInt8 = track == .one ? 0x20 : 0x30
        guard bits.count.isMultiple(of: places + 1) else { return nil }
        var codes: [UInt8] = []
        for start in stride(from: 0, to: bits.count, by: places + 1) {
            let character = bits[start...(start + places)]
            guard !character.count(where: \.self).isMultiple(of: 2) else { return nil }
            codes.append(character.dropLast().reversed().reduce(0) { $0 << 1 | ($1 ? 1 : 0) })
        }
        guard codes.reduce(0, ^) == 0 else { return nil }
        return String(decoding: codes.dropLast().map { $0 + first }, as: UTF8.self)
    }

    /// Random text, of what tracks take and what they don't: it's written so it reads back, or there's a sentence saying why not.
    @Test(arguments: StripeTrack.allCases) func randomTextIsWrittenOrRefused(_ track: StripeTrack) throws {
        var random = SeededRandom(UInt64(track.rawValue) + 40), written = 0
        let usual = (0..<128).map { Character(UnicodeScalar($0)!) }.filter(track.allows)
        let odd: [Character] = ["%", ";", "?", "{", "}", "|", "~", "\u{0}", "\u{7F}", "\n", "\r\n", "é", "e\u{301}", "٣", "👩‍👩‍👧", "\u{202E}", "\u{FEFF}"]
        for _ in 0..<3_000 {
            let isOdd = Int.random(in: 0...3, using: &random) == 0
            let text = String((0..<Int.random(in: 0...120, using: &random)).map { _ in
                (isOdd && Int.random(in: 0...9, using: &random) == 0 ? odd : usual).randomElement(using: &random)!
            })
            do {
                let marked = try track.marked(text)
                written += 1
                #expect(read(try track.bits(marked), track) ?? "" == marked)
                #expect(marked.isEmpty ? text.isEmpty : marked == "\(track.startMark)\(track == .one ? text.uppercased() : text)?")
            } catch {
                #expect(text.count > track.capacity || text.contains { !track.allows($0) })
                #expect((error as? StripeError)?.errorDescription?.hasPrefix(track.title) == true)
            }
            // Text with no marks, or damaged ones, is refused or written, and never traps.
            _ = try? track.bits(text)
            _ = try? track.bits("\(track.startMark)\(text)?")
        }
        #expect(written > 300)
    }
}
