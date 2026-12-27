import Foundation
import Testing
@testable import DogTagsKit

/// Messages for phones as bytes, against the standards' own examples, and links as people type them.
@Suite struct ChipMessageTests {
    private func bytes(_ messages: ChipMessage...) throws -> [UInt8] { try ChipMessageFormat.bytes(messages) }
    private func link(_ words: String) -> ChipMessage { ChipMessage(kind: .link, words: words) }
    private func text(_ words: String) -> ChipMessage { ChipMessage(kind: .text, words: words) }

    // MARK: Records

    /// The URI record's examples: a site with the standard's short prefix, and a phone number.
    @Test func linksAreAsTheStandardHasThem() throws {
        #expect(try bytes(link("http://www.nfc.com")) == [0xD1, 0x01, 0x08, 0x55, 0x01, 0x6E, 0x66, 0x63, 0x2E, 0x63, 0x6F, 0x6D])
        #expect(try bytes(link("tel:+35891234567")) == [0xD1, 0x01, 0x0D, 0x55, 0x05, 0x2B, 0x33, 0x35, 0x38, 0x39, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37])
        // One with no prefix in the list has a zero.
        #expect(try bytes(link("geo:1,2")) == [0xD1, 0x01, 0x08, 0x55, 0x00] + Array("geo:1,2".utf8))
    }

    /// The text record's example.
    @Test func textIsAsTheStandardHasIt() throws {
        #expect(try bytes(text("Hello, World!")) == [0xD1, 0x01, 0x10, 0x54, 0x02, 0x65, 0x6E, 0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x2C, 0x20, 0x57, 0x6F, 0x72, 0x6C, 0x64, 0x21])
        #expect(try bytes(text("é")) == [0xD1, 0x01, 0x05, 0x54, 0x02, 0x65, 0x6E, 0xC3, 0xA9])
    }

    /// The first record says it's first, the last that it's last, and blank ones aren't there.
    @Test func severalGoInOneMessage() throws {
        #expect(try bytes(link("https://a.bc"), text("  "), text("x"), link(""), text("y"))
            == [0x91, 0x01, 0x05, 0x55, 0x04, 0x61, 0x2E, 0x62, 0x63, 0x11, 0x01, 0x04, 0x54, 0x02, 0x65, 0x6E, 0x78, 0x51, 0x01, 0x04, 0x54, 0x02, 0x65, 0x6E, 0x79])
        #expect(try bytes().isEmpty && bytes(text(""), link(" ")).isEmpty)
    }

    /// Past 255 bytes, a record's length takes four.
    @Test func longRecordsHaveLongLengths() throws {
        #expect(try bytes(text(String(repeating: "a", count: 252))).prefix(4) == [0xD1, 0x01, 0xFF, 0x54])
        let long = try bytes(text(String(repeating: "a", count: 300)))
        #expect(long.prefix(11) == [0xC1, 0x01, 0x00, 0x00, 0x01, 0x2F, 0x54, 0x02, 0x65, 0x6E, 0x61] && long.count == 310)
        #expect(ChipMessageArea.wrapped(long, room: 496).prefix(5) == [0x03, 0xFF, 0x01, 0x36, 0xC1])
    }

    @Test func theyReadBackTheSame() throws {
        for count in [1, 2, 7] {
            let sent = (0..<count).map { $0.isMultiple(of: 2) ? text(String(repeating: "né\($0)", count: 60 * $0 + 1)) : link("https://www.example.org/\($0)") }
            let read = ChipMessageFormat.messages(in: try ChipMessageFormat.bytes(sent))
            #expect(ChipSamples.words(read) == sent.map { "\($0.kind.rawValue) \($0.words)" })
        }
    }

    /// Every message cut short is no message, wherever it's cut.
    @Test func partOfAMessageIsNone() throws {
        let whole = try bytes(link("https://a.bc"), text("Ana Silva"), text(String(repeating: "x", count: 260)))
        #expect(whole.indices.allSatisfy { ChipMessageFormat.messages(in: Array(whole.prefix($0))) == nil })
        #expect(ChipMessageFormat.messages(in: whole)?.count == 3 && ChipMessageFormat.messages(in: whole + [0]) == nil)
        // Lengths past the end, and pieces.
        #expect(ChipMessageFormat.messages(in: [0xC1, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0x54]) == nil)
        #expect(ChipMessageFormat.messages(in: [0xF1, 0x01, 0x01, 0x54, 0x00]) == nil)
        // One of a kind that isn't known is passed over.
        #expect(ChipMessageFormat.messages(in: [0xD2, 0x01, 0x01, 0x61, 0x00])?.isEmpty == true)
    }

    // MARK: Around them

    @Test func theWrappingSaysHowLongItIs() {
        #expect(ChipMessageArea.wrapped([1, 2], room: 48) == [0x03, 0x02, 1, 2, 0xFE])
        // With no room for an end mark, it goes without.
        #expect(ChipMessageArea.wrapped([1, 2], room: 4) == [0x03, 0x02, 1, 2])
        #expect(ChipMessageArea.wrapped([UInt8](repeating: 7, count: 254), room: 496).prefix(3) == [0x03, 0xFE, 7])
        #expect(ChipMessageArea.wrapped([UInt8](repeating: 7, count: 255), room: 496).prefix(5) == [0x03, 0xFF, 0x00, 0xFF, 7])
    }

    /// What each chip is known to hold.
    @Test func newCardsHaveTheRoomTheyreSoldWith() {
        #expect(ChipKind.writable.map(\.room) == [137, 492, 868, 46, 0, 0, 0] && ChipKind.other("x").room == 0)
        for count in 0...900 {
            let room = ChipMessageArea.room(in: count)
            #expect(room == 0 || ChipMessageArea.wrapped([UInt8](repeating: 1, count: room), room: 0).count <= count)
            #expect(count < 2 || ChipMessageArea.wrapped([UInt8](repeating: 1, count: room + 1), room: 0).count > count)
        }
        #expect(ChipMessageArea.room(in: -5) == 0)
    }

    @Test func areasAreReadAsPhonesReadThem() {
        #expect(ChipMessageArea.message(in: [0x01, 0x03, 0xA0, 0x0C, 0x34, 0x03, 0x02, 9, 8, 0xFE]) == [9, 8])
        #expect(ChipMessageArea.message(in: [0, 0, 0xFD, 0x01, 5, 0x03, 0x01, 9]) == [9])
        #expect(ChipMessageArea.message(in: [0x03, 0x00, 0xFE]) == [])
        for none: [UInt8] in [[], [0], [0xFE, 0x03, 0x01, 9], [0x03], [0x03, 0x02, 9], [0x03, 0xFF], [0x03, 0xFF, 0xFF, 0xFF, 9], [0xFD, 0xFF, 0x00]] {
            #expect(ChipMessageArea.message(in: none) == nil)
        }
        #expect(ChipMessageArea.start(in: [0x01, 0x03, 0xA0, 0x0C, 0x34, 0x03, 0x00]) == 5)
        #expect(ChipMessageArea.start(in: [0x01, 0x03, 0, 0, 0, 0x02, 0x03, 0, 0, 0, 0x01, 0x03, 0, 0, 0]) == 10)
        #expect([[], [0x01, 0x03], [0x03, 0x00], [0x01, 0x09, 0, 0, 0]].allSatisfy { ChipMessageArea.start(in: $0) == 0 })
    }

    // MARK: Links

    @Test(arguments: [
        ("www.example.org", "https://www.example.org"), ("example.org/staff?id=7#top", "https://example.org/staff?id=7#top"),
        ("  https://example.org ", "https://example.org"), ("HTTPS://WWW.Example.ORG/Ab", "https://www.example.org/Ab"),
        ("example.org:8080/a", "https://example.org:8080/a"), ("192.168.1.20/door", "https://192.168.1.20/door"), ("http://localhost:8080", "http://localhost:8080"),
        ("https://ana:x@example.org/", "https://ana:x@example.org/"), ("http://[fe80::1]:80/a", "http://[fe80::1]:80/a"),
        ("https://example.org/Ana Silva", "https://example.org/Ana%20Silva"), ("https://example.org/a%20b c", "https://example.org/a%20b%20c"),
        ("https://example.org/?n=100%", "https://example.org/?n=100%25"), ("https://example.org/José", "https://example.org/Jos%C3%A9"),
        ("https://münchen.example/ä", "https://xn--mnchen-3ya.example/%C3%A4"),
        ("ana@example.org", "mailto:ana@example.org"), ("mailto:ana@example.org?subject=My badge", "mailto:ana@example.org?subject=My%20badge"),
        ("+351 912 345 678", "tel:+351912345678"), ("(555) 010-1234", "tel:5550101234"), ("555.010.1234", "tel:5550101234"),
        ("TEL:555 0100", "tel:5550100"), ("tel:*100#", "tel:*100%23"), ("sms:+1 555 0100", "sms:+15550100"), ("sms:+1 555 0100?body=Lost badge, room #7", "sms:+15550100?body=Lost%20badge,%20room%20%237"), ("sms:+1 555 0100&body=I am late", "sms:+15550100&body=I%20am%20late"), ("geo:38.7,-9.1", "geo:38.7,-9.1"),
        ("sftp://files.example.org/a", "sftp://files.example.org/a")
    ])
    func linksAreFinished(_ typed: String, _ address: String) throws {
        #expect(try ChipLinks.address(for: typed) == address)
        #expect(ChipMessage(kind: .link, words: typed).address == address)
        // Finished again, it stays.
        #expect(try ChipLinks.address(for: address) == address)
    }

    @Test(arguments: ["", "Ana Silva", "https://", "http:///a", "https://?a", "https:example.org", "https://a b.example/", "https://example.org:port/", "https://example.org:99999/", "https://example.org:/", "https://.", "https://a..b",
                      "http://[fe80::1/", "http://[x]/", "0042", "000123", "E-0001", "tel:", "tel:none", "mailto:", "mailto:ana", "ana@", "@example.org", "ana@example", "urn:",
                      "file://", "a\nb.example", "https://example.org/a\tb", "+", "+12", String(repeating: "5", count: 21), "1.2.3.400", "https://ex%61mple.org/", ".", "@", ":", "://", "🐶"])
    func linksThatCantBeOpenedSayWhy(_ typed: String) {
        #expect(ChipMessage(kind: .link, words: typed).address == nil)
        do {
            _ = try ChipLinks.address(for: typed)
            Issue.record("It was taken.")
        } catch {
            guard case let .badLink(why)? = error as? ChipError else {
                Issue.record("It’s another error.")
                return
            }
            // It's about somebody, so it isn't repeated.
            #expect(why.hasSuffix(".") && (typed.count < 3 || !why.contains(typed)))
        }
    }

    @Test func theLongestPrefixIsUsed() {
        #expect(ChipLinks.prefixes.count == 0x24)
        for (code, prefix) in ChipLinks.prefixes.enumerated() where code > 0 { #expect(ChipLinks.abridged(prefix + "x") == [UInt8(code), 0x78]) }
        #expect(ChipLinks.abridged("https://www") == [0x04] + Array("www".utf8) && ChipLinks.abridged("") == [0])
    }
}
