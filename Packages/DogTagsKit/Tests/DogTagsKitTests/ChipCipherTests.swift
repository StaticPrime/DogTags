import Foundation
import Testing
@testable import DogTagsKit

/// The arithmetic of MIFARE DESFire cards against answers that are known, for DogTags' own and for the simulated card's, which has another.
@Suite struct ChipCipherTests {
    static func bytes(_ hex: String) -> [UInt8] {
        let digits = hex.filter { !$0.isWhitespace }
        return stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(digits.dropFirst($0).prefix(2), radix: 16) }
    }

    private typealias Sim = SimulatedDESFire
    private let nistKey = bytes("2b7e151628aed2a6abf7158809cf4f3c")
    private let nistMessage = bytes("6bc1bee22e409f96e93d7e117393172a ae2d8a571e03ac9c9eb76fac45af8e51 30c81c46a35ce411e5fbc1191a0a52ef f69f2445df4f9b17ad2b417be66c3710")

    /// NIST SP 800-38A, appendix F.
    @Test func blocksAreEncryptedInAChain() throws {
        let start = [UInt8](0..<16), hidden = Self.bytes("7649abac8119b246cee98e9b12e9197d 5086cb9b507219ee95db113a917678b2 73bed6b8e3c1743b7116e69e22229516 3ff1caa1681fac09120eca307586e1a7")
        #expect(try ChipCipher.encrypt(nistMessage, key: nistKey, start: start) == hidden && ChipCipher.decrypt(hidden, key: nistKey, start: start) == nistMessage)
        #expect(Sim.encipher(Array(nistMessage[..<16]), nistKey) == Self.bytes("3ad77bb40d7a3660a89ecaf32466ef97") && Sim.decipher(Self.bytes("3ad77bb40d7a3660a89ecaf32466ef97"), nistKey) == Array(nistMessage[..<16]))
        #expect(try ChipCipher.encrypt([], key: nistKey) == [])
        for (message, key) in [([1, 2, 3], nistKey), (nistMessage, [1, 2, 3])] { #expect(throws: ChipError.refused(0)) { try ChipCipher.encrypt(message, key: key) } }
    }

    /// NIST SP 800-38B, appendix D.
    @Test func checksAreRight() throws {
        let known = [0: "bb1d6929e95937287fa37d129b756746", 16: "070a16b46b4d4144f79bdd9dd04a287c", 40: "dfa66747de9ae63030ca32611497c827", 64: "51f0bebf7e3b9d92fc49741779363cfe"]
        for (count, check) in known {
            #expect(try ChipCipher.check(Array(nistMessage[..<count]), key: nistKey) == Self.bytes(check))
            #expect(Sim.mac(Array(nistMessage[..<count]), nistKey, from: ChipCipher.zeros) == Self.bytes(check))
        }
        // The two agree on any length, wherever they go on from.
        var random = SeededRandom(5)
        for count in 0..<100 {
            func some(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8.random(in: 0...255, using: &random) } }
            let message = some(count), key = some(16), start = some(16)
            #expect(try ChipCipher.check(message, key: key, start: start) == Sim.mac(message, key, from: start) && ChipCipher.sum(message) == Sim.crc(message))
        }
    }

    @Test func sumsAreRight() {
        #expect(ChipCipher.sum(Self.bytes("04440F32763180 00")) == Self.bytes("99CE1AD4") && Sim.crc(Self.bytes("04440F32763180 00")) == Self.bytes("99CE1AD4"))
        // The usual one of "123456789" is CBF43926, and this isn't turned round.
        #expect(ChipCipher.sum(Array("123456789".utf8)) == Self.bytes("D9C60B34"))
    }

    /// AN10922's own, and one with less to go on.
    @Test func cardsGetKeysOfTheirOwn() throws {
        #expect(try ChipCipher.ownKey(from: Self.bytes("00112233445566778899AABBCCDDEEFF"), for: Self.bytes("04782E21801D80 3042F5") + Array("NXP Abu".utf8)) == Self.bytes("A8DD63A3B89D54B37CA802473FDA9175"))
        #expect(try ChipCipher.ownKey(from: Self.bytes("f3f9377698707b688eaf84abe39e3791"), for: Self.bytes("04deadbeeffeed")) == Self.bytes("0bb408baff98b6ee9f2e1585777f6a51"))
        // The bytes DogTags goes by: the number, and then the application's with its last byte first. Worked out with openssl.
        let own = ChipCipher.ownBytes(number: Self.bytes("04A1B2C3D4E5F6"), application: 0xF51800)
        #expect(own == Self.bytes("04A1B2C3D4E5F6 0018F5"))
        #expect(try ChipCipher.ownKey(from: Array(0xA0...0xAF), for: own) == Self.bytes("85E36792890CADA8D45B1CDCDC75A304"))
        // And as libfreefare works it out from the same number and application.
        #expect(try ChipCipher.ownKey(from: Array(0x10...0x1F), for: own) == Self.bytes("280E2ED0890C856BC9BEEC7758E9FCCD"))
        // Two whole blocks are the most, and there has to be something.
        #expect(try ChipCipher.ownKey(from: nistKey, for: [UInt8](repeating: 7, count: 31)) == Sim.mac([1] + [UInt8](repeating: 7, count: 31), nistKey, from: ChipCipher.zeros))
        for count in [0, 32] { #expect(throws: ChipError.refused(0)) { try ChipCipher.ownKey(from: nistKey, for: [UInt8](repeating: 7, count: count)) } }
    }

    // MARK: Signed in

    /// A new card's key, and an exchange with a real one that was published.
    private static let made = bytes("F44B26F5686F3A391CD38EBD10772281")
    private static let first = bytes("B969FDFE56FD91FC9DE6F6F213B8FD1E"), token = bytes("36AAD7DF6E436BA08D18613830A70D5A D43E3D3F4A8D47541EEE623A934E4774")
    private static let second = bytes("800DB680BC146BD121D6578F2D2E2059")
    private static let factory = [UInt8](repeating: 0, count: 16)

    /// The whole of it, byte by byte: signing in as with that real card, and then messages worked out with openssl.
    @Test func messagesAreRight() async throws {
        let script: [(told: [UInt8], answer: [UInt8])] = [
            (Self.bytes("90AA000001 00 00"), Self.first + [0x91, 0xAF]), (Self.bytes("90AF000020") + Self.token + [0], Self.second + [0x91, 0x00]),
            // The version of its first key is 0.
            (Self.bytes("9064000001 00 00"), Self.bytes("00BB96720652EE3F9F 9100")),
            // Key 1 becomes 10 11 12 … 1F.
            (Self.bytes("90C4000021 01 4615827235526410033FD29DEE4F1C2E F05F338E906913407835080FC00C2174 00"), Self.bytes("AD63027C2A122F8E 9100")),
            (Self.bytes("903D000017 02 000000 090000 D1A567BA615BD6A9ED74DC1F95A609F8 00"), Self.bytes("A92BCD8FE28ADCDD 9100")),
            (Self.bytes("90BD000007 02 000000 090000 00"), Self.bytes("64DBF6AD466D7CAAC39027D6D40F542B 9100"))
        ]
        let chip = HostileChip(Data()) { command, count in count <= script.count && command == script[count - 1].told ? script[count - 1].answer : [0x6F, 0x00] }
        var card = DESFireCard(ChipSession(chip))
        card.random = { Self.made }
        #expect(try await card.signIn(0, with: Self.factory))
        #expect(card.chain?.key == Self.bytes("F44B26F5C05DDD7110772281C4D066E8"))
        #expect(try await card.ask(.keyVersion, [0]) == [0])
        try await card.changeKey(1, from: Self.factory, to: Array(0x10...0x1F), isSignedIn: false)
        try await card.write(Array("Ana Silva".utf8), to: 2, at: 0)
        #expect(try await card.read(0..<9, of: 2, isOpen: false) == Array("Ana Silva".utf8))
    }

    /// The key it was signed in to with changed, on that same real card, right after. That was published too.
    @Test func aRealCardsOwnKeyChangeIsRight() throws {
        let hidden = Self.bytes("E9F85E219496C2B58C1090DC3935FAE9 E840CF61B383D9531946256B1F110C10"), told = Self.bytes("00102030405060708090A0B0B0A09080 10")
        var chain = DESFireCard.Chain(key: Self.bytes("F44B26F5C05DDD7110772281C4D066E8"))
        #expect(try chain.hide(told + ChipCipher.sum([0xC4, 0] + told)) == hidden)
        var card = SimulatedDESFire(number: ChipSamples.number)
        card.applications[1] = .init(keys: [.new])
        card.nextRandom = Self.bytes("C05DDD714FD788A6B7B754F3C4D066E8")
        for (told, answer) in [("905A000003 010000 00", "9100"), ("90AA000001 00 00", "B969FDFE56FD91FC9DE6F6F213B8FD1E 91AF"),
                               ("90AF000020 36AAD7DF6E436BA08D18613830A70D5A D43E3D3F4A8D47541EEE623A934E4774 00", "800DB680BC146BD121D6578F2D2E2059 9100")] {
            #expect(card.answer(Self.bytes(told)) == Self.bytes(answer))
        }
        #expect(card.answer(Self.bytes("90C4000021 00") + hidden + [0]) == [0x91, 0x00])
        #expect(card.applications[1]?.keys == [.init(Data(told[..<16]), version: 0x10)])
    }

    /// The simulated card says the same as the real one, byte by byte.
    @Test func theSimulatedCardsMessagesAreRight() async throws {
        var card = SimulatedDESFire(number: ChipSamples.number)
        card.applications[1] = .init(keys: [.new, .new], files: [2: .init(read: 0, write: 0, bytes: Data(count: 32))])
        // What a real one made up for that exchange.
        card.nextRandom = Self.bytes("C05DDD714FD788A6B7B754F3C4D066E8")
        let exchanges: [(told: String, answer: String)] = [
            ("905A000003 010000 00", "9100"), ("90AA000001 00 00", "B969FDFE56FD91FC9DE6F6F213B8FD1E 91AF"),
            ("90AF000020 36AAD7DF6E436BA08D18613830A70D5A D43E3D3F4A8D47541EEE623A934E4774 00", "800DB680BC146BD121D6578F2D2E2059 9100"),
            ("9064000001 00 00", "00BB96720652EE3F9F 9100"), ("90C4000021 01 4615827235526410033FD29DEE4F1C2E F05F338E906913407835080FC00C2174 00", "AD63027C2A122F8E 9100"),
            ("903D000017 02 000000 090000 D1A567BA615BD6A9ED74DC1F95A609F8 00", "A92BCD8FE28ADCDD 9100"), ("90BD000007 02 000000 090000 00", "64DBF6AD466D7CAAC39027D6D40F542B 9100")
        ]
        for (told, answer) in exchanges { #expect(card.answer(Self.bytes(told)) == Self.bytes(answer), "\(told)") }
        #expect(card.applications[1]?.keys[1] == .init(Data(0x10...0x1F)) && card.contents(ofFile: 2, in: 1, with: Data(count: 16)) == Data("Ana Silva".utf8) + Data(count: 23))
    }
}
