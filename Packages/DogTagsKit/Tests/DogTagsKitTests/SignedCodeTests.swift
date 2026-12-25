import CryptoKit
import Foundation
import Testing
@testable import DogTagsKit

/// The format of signed codes. Badges are printed with it, so what's here can never change.
struct SignedCodeTests {
    private func check(_ text: String, _ keyring: SigningKeyring, on date: Date = SigningSamples.today) -> CodeCheck {
        keyring.check(text, on: date, in: SigningSamples.greenwich)
    }

    /// Codes made elsewhere, by the format's description alone, are read as they always will have to be.
    @Test func theFormatNeverChanges() throws {
        let keyring = try SigningSamples.keyring(), key = try #require(keyring.key(SigningSamples.id))
        #expect(key.publicKey == SigningSamples.publicKey)
        #expect(check(SigningSamples.numberText, keyring) == .genuine(SigningSamples.number, by: key))
        #expect(check(SigningSamples.nameText, keyring) == .genuine(SigningSamples.name, by: key))
        // And the bytes DogTags signs are the ones they have.
        for (code, text) in [(SigningSamples.number, SigningSamples.numberText), (SigningSamples.name, SigningSamples.nameText)] {
            let bytes = try #require(Base45.decode(text.utf8.dropFirst(4)))
            #expect(try code.unsignedBytes() == Array(bytes.dropLast(64)))
            #expect(SignedCode.text(try code.unsignedBytes(), signature: bytes.suffix(64)) == text)
        }
        #expect(SignedCode.message(for: [65, 66]) == Data("DogTags signed code 1\nAB".utf8))
    }

    @Test func aCodeIsAsLongAsItSays() throws {
        let keyring = try SigningSamples.keyring()
        // 98 bytes are 151 characters: a QR code of 41 squares a side.
        let text = try keyring.sign(SignedCode(key: SigningSamples.id, value: String(repeating: "A", count: 24)))
        #expect(text.utf8.count == 151 && text.hasPrefix("DT1:"))
        #expect(try BarcodeEncoder.encode(text, as: .qr).columns == 41)
        #expect(try BarcodeEncoder.encode(text, as: .qr, correction: .low).columns == 37)
    }

    // MARK: Days

    @Test func theDaysThereIsRoomFor() throws {
        let keyring = try SigningSamples.keyring()
        #expect(SignedCode.firstExpiry == "2000-01-02" && SignedCode.lastExpiry == "2179-06-06")
        for day in [SignedCode.firstExpiry, "2024-02-29", "2027-06-30", "2100-02-28", SignedCode.lastExpiry] {
            let text = try keyring.sign(SignedCode(key: SigningSamples.id, value: "A", expiry: day))
            #expect(check(text, keyring, on: .distantPast).summary == "expired A \(day)", "there's no telling what day it is")
            #expect(check(text, keyring, on: Date(timeIntervalSince1970: 0)).summary == "genuine A \(day)")
        }
        for day in ["2000-01-01", "1999-12-31", "2179-06-07", "9999-12-31", "0001-01-01"] {
            #expect(throws: BarcodeError.cannotSign(.expiryOutOfRange(day))) { try keyring.sign(SignedCode(key: SigningSamples.id, value: "A", expiry: day)) }
        }
        for day in ["", "2027-02-29", "2027-13-01", "2027-6-30", "soon", "2027-06-30 ", "+027-06-30"] {
            #expect(throws: BarcodeError.cannotSign(.noExpiry)) { try keyring.sign(SignedCode(key: SigningSamples.id, value: "A", expiry: day)) }
        }
    }

    @Test func aCodeIsGoodThroughItsLastDayWhereItIs() throws {
        let keyring = try SigningSamples.keyring(), text = SigningSamples.numberText
        func summary(_ moment: String, _ zone: String) throws -> String {
            keyring.check(text, on: try Date(moment, strategy: .iso8601), in: try #require(TimeZone(identifier: zone))).summary
        }
        #expect(try summary("2027-06-30T23:59:59Z", "GMT") == "genuine A-1042 2027-06-30")
        #expect(try summary("2027-07-01T00:00:00Z", "GMT") == "expired A-1042 2027-06-30")
        // Still the 30th in Honolulu, and already July in Auckland.
        #expect(try summary("2027-07-01T09:59:59Z", "Pacific/Honolulu") == "genuine A-1042 2027-06-30")
        #expect(try summary("2027-07-01T10:00:00Z", "Pacific/Honolulu") == "expired A-1042 2027-06-30")
        #expect(try summary("2027-06-30T11:59:59Z", "Pacific/Auckland") == "genuine A-1042 2027-06-30")
        #expect(try summary("2027-06-30T12:00:00Z", "Pacific/Auckland") == "expired A-1042 2027-06-30")
        #expect(check(SigningSamples.nameText, keyring, on: Date(timeIntervalSince1970: 1e11)).isGenuine)
        // A code with a day isn't good when there's no telling what day it is.
        #expect(!check(text, keyring, on: Date(timeIntervalSince1970: .infinity)).isGenuine)
        #expect(!check(text, keyring, on: Date(timeIntervalSince1970: .nan)).isGenuine)
    }

    // MARK: Reading

    @Test func spaceAroundAScannedTextIsNothing() throws {
        let keyring = try SigningSamples.keyring()
        for text in ["\(SigningSamples.numberText)\n", "  \(SigningSamples.numberText)\r\n", "\t\(SigningSamples.numberText)   ", "\u{A0}\(SigningSamples.numberText)\u{2028}"] {
            #expect(check(text, keyring).isGenuine)
        }
        #expect(check(" A-1042\n", keyring) == .notSigned("A-1042"))
    }

    @Test func otherTextsArentSigned() throws {
        let keyring = try SigningSamples.keyring()
        for text in ["", "A-1042", "DT1", "DT:", "dt1:ABC", "DT1.ABC", "XDT1:ABC", "DTX:ABC", "DT1234:ABC", "DT-1:ABC", "https://example.org/DT1:", "ＤＴ1:ABC", "DT1\u{301}:ABC"] {
            #expect(check(text, keyring) == .notSigned(text), "\(text)")
        }
    }

    @Test func whatCantBeReadSaysSo() throws {
        let keyring = try SigningSamples.keyring()
        let body = SigningSamples.numberText.dropFirst(4)
        // Other versions, whatever is in them.
        for text in ["DT2:\(body)", "DT0:\(body)", "DT12:\(body)", "DT999:", "DT2:", "DT01:\(body)"] { #expect(check(text, keyring) == .unreadable, "\(text)") }
        // Nothing in it, not base 45, a length no bytes make, and more than two bytes hold.
        for text in ["DT1:", "DT1:A", "DT1:hello", "DT1:\(body.lowercased())", "DT1:\(body)0", "DT1:\(body.dropLast())=", "DT1:::::::", "DT1:é", "DT1:\u{0}"] {
            #expect(check(text, keyring) == .unreadable, "\(text)")
        }
    }

    /// A text of a payload, signed properly with the example key, to see that it's the payload that's refused.
    private func text(id: [UInt8]? = nil, days: [UInt8] = [0, 0], value: [UInt8]) throws -> String {
        let signer = try Curve25519.Signing.PrivateKey(rawRepresentation: SigningSamples.privateKey)
        let unsigned = try (id ?? #require(SigningSamples.id.bytes)) + days + value
        return SignedCode.text(unsigned, signature: try signer.signature(for: SignedCode.message(for: unsigned)))
    }

    @Test func valuesHaveToBeText() throws {
        let keyring = try SigningSamples.keyring()
        #expect(check(try text(value: Array("é".utf8)), keyring).summary == "genuine é -")
        #expect(check(try text(value: Array("e\u{301}".utf8)), keyring).isGenuine)
        // A mark at the start that some readers drop, and what stands for bytes that aren't text, are text themselves.
        for value in ["\u{FEFF}A", "\u{FFFD}", "\u{0}"] {
            guard case let .genuine(code, _) = check(try text(value: Array(value.utf8)), keyring) else { Issue.record("\(value.debugDescription)"); continue }
            #expect(Array(code.value.utf8) == Array(value.utf8))
        }
        for value in [[], [0xFF], [0xC3], [0x41, 0xC3], [0xC0, 0x80], [0xED, 0xA0, 0x80], [0xF4, 0x90, 0x80, 0x80], [0xE2, 0x82]] as [[UInt8]] {
            #expect(check(try text(value: value), keyring) == .unreadable, "\(value)")
        }
        // Too short for a signature, with every length up to it.
        for length in 0...74 { #expect(check("DT1:" + String(decoding: Base45.encode([UInt8](repeating: 1, count: length)), as: UTF8.self), keyring) == .unreadable) }
    }

    @Test func onlySoMuchIsRead() throws {
        let keyring = try SigningSamples.keyring()
        #expect(SignedCode.longestValue == 2654)
        let most = String(repeating: "A", count: SignedCode.longestValue), text = try keyring.sign(SignedCode(key: SigningSamples.id, value: most))
        #expect(text.utf8.count == SignedCode.longestText && check(text, keyring).isGenuine)
        #expect(throws: BarcodeError.tooLong(.qr)) { try keyring.sign(SignedCode(key: SigningSamples.id, value: most + "A")) }
        // Signed all the same, it's more than is looked at.
        #expect(check(try self.text(value: Array((most + "AA").utf8)), keyring) == .unreadable)
        let enormous = String(repeating: "A", count: 20_000_000)
        #expect(check("DT1:" + enormous, keyring) == .unreadable)
        #expect(check(enormous, keyring) == .notSigned(enormous))
    }

    // MARK: Changing a code

    @Test func whoSignedItIsPartOfIt() throws {
        let keyring = try SigningSamples.keyring(), other = keyring.makeKey(named: "Other")
        // Another key's name on this one's signature.
        #expect(check(try text(id: other.id.bytes, value: Array("A".utf8)), keyring).summary == "forged A -")
        #expect(check(try text(id: [UInt8](repeating: 0, count: 8), value: Array("A".utf8)), keyring) == .unknownKey(SignedCode(key: SigningKeyID(rawValue: "0000000000000000"), value: "A")))
        #expect(check(SigningSamples.numberText, SigningKeyring()).summary == "unknown A-1042 2027-06-30")
    }

    @Test func aSignatureIsOnlyForCodes() throws {
        let keyring = try SigningSamples.keyring(), unsigned = try SigningSamples.number.unsignedBytes()
        let signer = try Curve25519.Signing.PrivateKey(rawRepresentation: SigningSamples.privateKey)
        // The same bytes signed for some other use.
        for message in [Data(unsigned), Data("DogTags signed code 2\n".utf8) + unsigned, Data("DogTags signed code 1".utf8) + unsigned] {
            #expect(check(SignedCode.text(unsigned, signature: try signer.signature(for: message)), keyring).summary == "forged A-1042 2027-06-30")
        }
    }

    /// Any one character changed for any other, taken out or put in, and the code isn't genuine any more.
    @Test(arguments: [SigningSamples.numberText, SigningSamples.nameText]) func noChangeGoesUnnoticed(_ text: String) throws {
        let keyring = try SigningSamples.keyring(), characters = Array(text)
        let others = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:") + ["a", "\n", "\u{A0}", "é", "\u{0}", "０"]
        for index in characters.indices {
            var changed = characters
            for other in others where other != characters[index] {
                changed[index] = other
                if check(String(changed), keyring).isGenuine { Issue.record("\(characters[index]) at \(index) became \(other)") }
            }
            changed.remove(at: index)
            if check(String(changed), keyring).isGenuine { Issue.record("\(characters[index]) at \(index) was taken out") }
            // Space after the end is no change.
            for other in others where !(index == 0 && other.isWhitespace) {
                changed = characters
                changed.insert(other, at: index)
                if check(String(changed), keyring).isGenuine { Issue.record("\(other) was put in at \(index)") }
            }
        }
        #expect(check(String(characters), keyring).isGenuine)
    }

    @Test func randomTextsAreNeverGenuine() throws {
        let keyring = try SigningSamples.keyring()
        var random = SeededRandom(45)
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8), genuine = Array(SigningSamples.numberText.utf8)
        for _ in 0..<2_000 {
            let length = Int.random(in: 0...300, using: &random)
            let made = "DT1:" + String(decoding: (0..<length).map { _ in alphabet.randomElement(using: &random)! }, as: UTF8.self)
            #expect(!check(made, keyring).isGenuine)
            // Damage all over a genuine one, bytes that aren't text included.
            var damaged = genuine
            for _ in 0..<Int.random(in: 1...6, using: &random) { damaged[Int.random(in: damaged.indices, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            if damaged != genuine { #expect(!check(String(decoding: damaged, as: UTF8.self), keyring).isGenuine) }
        }
    }
}
