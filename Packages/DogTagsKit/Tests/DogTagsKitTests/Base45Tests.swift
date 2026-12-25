import Foundation
import Testing
@testable import DogTagsKit

/// Base 45, against RFC 9285's own examples and everything that isn't it.
struct Base45Tests {
    private func text(_ bytes: [UInt8]) -> String { String(decoding: Base45.encode(bytes), as: UTF8.self) }

    @Test func theStandardsExamples() {
        for (bytes, expected) in [("AB", "BB8"), ("Hello!!", "%69 VD92EX0"), ("base-45", "UJCLQE7W581"), ("ietf!", "QED8WEX0")] {
            #expect(text(Array(bytes.utf8)) == expected)
            #expect(Base45.decode(expected.utf8) == Array(bytes.utf8))
        }
        #expect(text([]) == "" && Base45.decode("".utf8) == [])
        #expect(Base45.decode("FGW".utf8) == [0xFF, 0xFF])
    }

    @Test func everyPairAndEveryByteComesBack() {
        for first in UInt8.min...UInt8.max {
            #expect(Base45.decode(Base45.encode([first])) == [first])
            for second in stride(from: UInt8(first & 7), to: 248, by: 7) { #expect(Base45.decode(Base45.encode([first, second])) == [first, second]) }
        }
    }

    @Test func whatNoBytesMakeIsRefused() {
        // More than two bytes, or one, can hold.
        for text in ["GGW", ":::", "::", "V5", "BB8::"] { #expect(Base45.decode(text.utf8) == nil, "\(text)") }
        #expect(Base45.decode("U5".utf8) == [0xFF])
        // A length no bytes make.
        for text in ["B", "BB8B", "BB8BB8B"] { #expect(Base45.decode(text.utf8) == nil, "\(text)") }
        // Characters that aren't in it.
        for text in ["bb8", "BB=", "B\u{0}8", "BB\n", "ＢＢ８", "BBé"] { #expect(Base45.decode(text.utf8) == nil, "\(text)") }
    }

    /// Each value has one text, and no text has two, so a changed text is always changed bytes.
    @Test func noTwoTextsStandForTheSameBytes() {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)
        var seen = Set<[UInt8]>(), read = 0
        for first in alphabet {
            for second in alphabet {
                if let bytes = Base45.decode([first, second]) {
                    read += 1
                    #expect(seen.insert(bytes).inserted && Base45.encode(bytes) == [first, second])
                }
                for third in alphabet {
                    guard let bytes = Base45.decode([first, second, third]) else { continue }
                    read += 1
                    if !seen.insert(bytes).inserted || Base45.encode(bytes) != [first, second, third] { Issue.record("\([first, second, third])") }
                }
            }
        }
        #expect(read == 65_536 + 256)
    }

    /// So space around a scanned text can be taken away without taking any of it.
    @Test func noTextEndsInASpace() {
        for value in 0...0xFFFF { if Base45.encode([UInt8(value >> 8), UInt8(value & 0xFF)]).last == UInt8(ascii: " ") { Issue.record("\(value)") } }
        for byte in UInt8.min...UInt8.max { #expect(Base45.encode([byte]).last != UInt8(ascii: " ")) }
    }
}
