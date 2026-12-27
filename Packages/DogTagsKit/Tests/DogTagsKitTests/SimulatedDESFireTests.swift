import Foundation
import Testing
@testable import DogTagsKit

/// The MIFARE DESFire card that isn't there, by hand and not by `ChipSession`: what a real one does, and above all what it won't.
@Suite struct SimulatedDESFireTests {
    typealias Card = SimulatedDESFire
    private static func bytes(_ hex: String) -> [UInt8] { ChipCipherTests.bytes(hex) }
    private static let master = Data(repeating: 0x11, count: 16), writer = Data(repeating: 0x22, count: 16), reader = Data(repeating: 0x33, count: 16)

    /// A card with an application somebody made.
    private func card(_ generation: Card.Generation = .ev2, settings: UInt8 = 0x0B, read: UInt8 = 2, write: UInt8 = 1, communication: UInt8 = 3) -> Card {
        var card = Card(generation, number: ChipSamples.number)
        card.applications[0xF51800] = .init(settings: settings, keys: [.init(Self.master), .init(Self.writer), .init(Self.reader)],
                                            files: [1: .init(communication: communication, read: read, write: write, bytes: Data("Gate 7".utf8) + Data(count: 26))])
        return card
    }

    /// Whoever talks to it, with a chain of their own.
    private struct Talk {
        var card: Card
        var key: [UInt8] = [], last = [UInt8](repeating: 0, count: 16)

        mutating func say(_ command: UInt8, _ data: [UInt8] = []) -> [UInt8] {
            card.answer([0x90, command, 0, 0] + (data.isEmpty ? [0] : [UInt8(data.count)] + data + [0]))
        }

        /// In plain, while signed in: what comes back without its check, or nil when it's wrong or there's none.
        mutating func ask(_ command: UInt8, _ data: [UInt8] = []) -> [UInt8]? {
            last = Card.mac([command] + data, key, from: last)
            let answer = say(command, data)
            guard answer.count >= 10, answer.suffix(2) == [0x91, 0x00] else { return nil }
            last = Card.mac(answer.dropLast(10) + [0], key, from: last)
            return answer.dropLast(2).suffix(8).elementsEqual(last[..<8]) ? answer.dropLast(10) : nil
        }

        /// The last two bytes of the exchange's end.
        mutating func signIn(_ number: UInt8, _ key: Data) throws -> [UInt8] {
            let first = say(0xAA, [number]), key = [UInt8](key), mine = [UInt8](repeating: 0x5E, count: 16)
            guard first.count == 18 else { return first.suffix(2) }
            let theirs = try ChipCipher.decrypt(Array(first[..<16]), key: key)
            let answer = say(0xAF, try ChipCipher.encrypt(mine + theirs[1...] + theirs[..<1], key: key, start: Array(first[..<16])))
            self.key = Array(mine[..<4] + theirs[..<4] + mine[12...] + theirs[12...])
            last = [UInt8](repeating: 0, count: 16)
            return answer.suffix(2)
        }

        mutating func hidden(_ bytes: [UInt8]) throws -> [UInt8] {
            let sent = try ChipCipher.encrypt(bytes + [UInt8](repeating: 0, count: (16 - bytes.count % 16) % 16), key: key, start: last)
            last = sent.suffix(16)
            return sent
        }
    }

    private static let done: [UInt8] = [0x91, 0x00], here: [UInt8] = [0x00, 0x18, 0xF5]

    @Test func itSaysWhatItIsInThreeParts() {
        for (generation, major) in [(Card.Generation.first, 0), (.ev1, 1), (.ev2, 0x12), (.ev3, 0x33)] as [(Card.Generation, UInt8)] {
            var talk = Talk(card: Card(generation, number: ChipSamples.number))
            let first = talk.say(0x60)
            #expect(first.count == 9 && first[1] == 1 && first[3] == major && first.suffix(2) == [0x91, 0xAF])
            #expect(talk.say(0xAF).count == 9)
            let last = talk.say(0xAF)
            #expect(last.count == 16 && last.prefix(7).elementsEqual(ChipSamples.number) && last.suffix(2) == Self.done)
            #expect(talk.say(0xAF) == [0x91, 0xCA])
        }
        // One that gives another number each time keeps its own to itself.
        var shy = Talk(card: Card(number: ChipSamples.number, givesRandomNumbers: true))
        _ = shy.say(0x60)
        _ = shy.say(0xAF)
        #expect(shy.say(0xAF).prefix(7) == [0, 0, 0, 0, 0, 0, 0] && shy.card.shownNumber.count == 4 && shy.card.shownNumber[0] == 8)
    }

    @Test func whatsBadlySaidIsRefused() {
        var card = card()
        let wrong: [(String, String)] = [
            ("00A4040000", "6E00"), ("905A000003010000", "917E"), ("905A00000300000000 00", "917E"), ("905A010003000000 00", "919E"), ("9060000000 00", "917E"), ("905A00000200 00 00", "917E"),
            ("909900000 0", "911C"), ("905A000003 020000 00", "91A0"), ("90AF000000", "91CA"), ("905400000 0", "911C"), ("90FC000000", "911C"), ("90DA000003 0018F5 00", "911C")
        ]
        for (told, answer) in wrong { #expect(card.answer(Self.bytes(told)) == Self.bytes(answer), "\(told)") }
        // No more than 54 bytes at once.
        #expect(card.answer([0x90, 0x3D, 0, 0, 55] + [UInt8](repeating: 0, count: 55) + [0]) == [0x91, 0x7E])
        #expect(card.answer([]) == [0x6E, 0x00])
        // A command in the middle of another ends both.
        #expect(card.answer(Self.bytes("9060000000")).suffix(2) == [0x91, 0xAF] && card.answer(Self.bytes("905A000003 000000 00")) == [0x91, 0xCA])
        #expect(card.answer(Self.bytes("90AF000000")) == [0x91, 0xCA])
    }

    @Test func signingInTakesTheKey() throws {
        for generation in [Card.Generation.ev1, .ev2, .ev3] {
            var talk = Talk(card: card(generation))
            #expect(talk.say(0x5A, Self.here) == Self.done)
            #expect(try talk.signIn(1, Self.writer) == Self.done && talk.ask(0x64, [2]) == [1])
            #expect(try talk.signIn(1, Self.reader) == [0x91, 0xAE] && talk.card.refusedKeys == 1)
            // Nobody's signed in after that, and there's no check on what it says.
            #expect(talk.say(0x64, [2]) == [1] + Self.done)
            #expect(talk.say(0xAA, [3]) == [0x91, 0x40])
        }
        var old = Talk(card: Card(.first, number: ChipSamples.number))
        #expect(old.say(0xAA, [0]) == [0x91, 0x1C])
        // The card's own key is another kind as it's sold.
        var new = Talk(card: Card(number: ChipSamples.number))
        #expect(new.say(0xAA, [0]) == [0x91, 0xAE])
        new.card.ownKey = .init(Self.master)
        #expect(try new.signIn(0, Self.master) == Self.done)
    }

    /// An EV3 counts, and shuts a key for good.
    @Test func wrongKeysAreCounted() throws {
        for (generation, shuts) in [(Card.Generation.ev2, false), (.ev3, true)] {
            var talk = Talk(card: card(generation))
            _ = talk.say(0x5A, Self.here)
            for _ in 0..<4 { #expect(try talk.signIn(1, Self.reader) == [0x91, 0xAE]) }
            // The right one before the last starts the count again.
            #expect(try talk.signIn(1, Self.writer) == Self.done)
            for _ in 0..<5 { #expect(try talk.signIn(1, Self.reader) == [0x91, 0xAE]) }
            #expect(try talk.signIn(1, Self.writer) == (shuts ? [0x91, 0xAE] : Self.done))
            #expect(try talk.signIn(2, Self.reader) == Self.done && talk.card.refusedKeys == 9)
        }
    }

    @Test func aChangedMessageIsRefused() throws {
        for bit in 0..<8 {
            var talk = Talk(card: card())
            _ = talk.say(0x5A, Self.here)
            _ = try talk.signIn(1, Self.writer)
            let head: [UInt8] = [1, 0, 0, 0, 3, 0, 0], before = talk.card.image
            var hidden = try talk.hidden(Array("Ana".utf8) + Card.crc([0x3D] + head + Array("Ana".utf8)))
            hidden[bit] ^= 1 << bit
            #expect(talk.say(0x3D, head + hidden) == [0x91, 0x1E] && talk.card.image == before)
        }
        // A command it didn't hear leaves the two at odds.
        var talk = Talk(card: card())
        _ = talk.say(0x5A, Self.here)
        _ = try talk.signIn(1, Self.writer)
        talk.last = Card.mac([0x45], talk.key, from: talk.last)
        #expect(talk.ask(0x64, [1]) == nil)
    }

    @Test func rightsAreKept() throws {
        let place: [UInt8] = [1, 0, 0, 0, 6, 0, 0]
        var talk = Talk(card: card())
        _ = talk.say(0x5A, Self.here)
        #expect(talk.say(0xBD, place) == [0x91, 0xAE])
        #expect(try talk.signIn(1, Self.writer) == Self.done && talk.say(0xBD, place) == [0x91, 0x9D])
        #expect(try talk.signIn(2, Self.reader) == Self.done && talk.say(0x3D, place + [UInt8](repeating: 0, count: 16)) == [0x91, 0x9D])
        #expect(try talk.signIn(2, Self.reader) == Self.done && talk.say(0xBD, [1, 30, 0, 0, 6, 0, 0]) == [0x91, 0xBE])
        #expect(try talk.signIn(2, Self.reader) == Self.done && talk.say(0xBD, [7, 0, 0, 0, 6, 0, 0]) == [0x91, 0xF0])
        #expect(talk.card.contents(ofFile: 1, in: 0xF51800, with: Self.writer) == nil && talk.card.contents(ofFile: 1, in: 0xF51800) == nil)
        #expect(talk.card.contents(ofFile: 1, in: 0xF51800, with: Self.reader)?.prefix(6) == Data("Gate 7".utf8))
        // For anybody, it's said in plain, whatever the file says of itself.
        var open = Talk(card: card(read: 14))
        _ = open.say(0x5A, Self.here)
        #expect(open.say(0xBD, place) == Array("Gate 7".utf8) + Self.done)
        #expect(try open.signIn(1, Self.writer) == Self.done && open.ask(0xBD, place) == Array("Gate 7".utf8))
        // Written in two parts, in plain and with a check.
        for communication: UInt8 in [0, 1] {
            var plain = Talk(card: card(communication: communication))
            _ = plain.say(0x5A, Self.here)
            _ = try plain.signIn(1, Self.writer)
            let head: [UInt8] = [1, 2, 0, 0, 4, 0, 0], check = Card.mac([0x3D] + head + [9, 8, 7, 6], plain.key, from: plain.last)
            #expect(plain.say(0x3D, head + [9, 8]) == [0x91, 0xAF])
            #expect(plain.say(0xAF, [7, 6] + (communication == 1 ? check[..<8] : [])).suffix(2) == Self.done)
            #expect(plain.card.contents(ofFile: 1, in: 0xF51800, with: Self.reader)?.prefix(7) == Data([0x47, 0x61, 9, 8, 7, 6, 0]))
        }
    }

    @Test func makingThingsTakesTheRightKey() throws {
        var talk = Talk(card: Card(number: ChipSamples.number, room: 100))
        let make: [UInt8] = [1, 0, 0, 0x0B, 0x82]
        #expect(talk.say(0xCA, [0, 0, 0, 0x0B, 0x82]) == [0x91, 0x9E] && talk.say(0xCA, [1, 0, 0, 0x0B, 0x8F]) == [0x91, 0x9E])
        #expect(talk.say(0xCA, make) == Self.done && talk.say(0xCA, make) == [0x91, 0xDE])
        #expect(talk.say(0x6E) == [68, 0, 0] + Self.done && talk.say(0x45) == [0x0F, 0x01] + Self.done && talk.say(0x6A) == [1, 0, 0] + Self.done)
        #expect(talk.say(0x5A, [1, 0, 0]) == Self.done && talk.say(0x45) == [0x0B, 0x82] + Self.done && talk.say(0x64, [1]) == [0] + Self.done)
        let file: [UInt8] = [3, 3, 0xF0, 0xE1, 33, 0, 0]
        #expect(talk.say(0xCD, file) == [0x91, 0xAE])
        #expect(try talk.signIn(1, Data(count: 16)) == Self.done && talk.say(0xCD, file) == [0x91, 0xAE])
        _ = try talk.signIn(0, Data(count: 16))
        #expect(talk.ask(0xCD, file) == [] && talk.ask(0x6F) == [3] && talk.ask(0xF5, [3]) == [0, 3, 0xF0, 0xE1, 33, 0, 0] && talk.ask(0x6E) == [4, 0, 0])
        #expect(talk.say(0xCD, [4] + file.dropFirst()) == [0x91, 0x0E])
        // Taking it away gives nothing back.
        _ = try talk.signIn(0, Data(count: 16))
        #expect(talk.ask(0xDF, [3]) == [] && talk.ask(0x6E) == [4, 0, 0] && talk.say(0xDF, [3]) == [0x91, 0xF0])
        // Its owner's own key, and a list that's only for them.
        var closed = Talk(card: card())
        closed.card.settings = 0x08
        for (command, data) in [(0xCA, make), (0x45, []), (0x6A, [])] as [(UInt8, [UInt8])] { #expect(closed.say(command, data) == [0x91, 0xAE]) }
        #expect(closed.say(0x5A, Self.here) == Self.done)
    }

    @Test func keysAreChangedByWhoMay() throws {
        func change(_ number: UInt8, from old: Data, to new: Data, signedInWith signed: (UInt8, Data), settings: UInt8 = 0x0B, isWrong: Bool = false) throws -> (answer: [UInt8], card: Card) {
            var talk = Talk(card: card(settings: settings))
            _ = talk.say(0x5A, Self.here)
            _ = try talk.signIn(signed.0, signed.1)
            let isOwn = signed.0 == number, told = (isOwn ? [UInt8](new) : zip(old, new).map { $0 ^ $1 }) + [9]
            let hidden = try talk.hidden(told + Card.crc([0xC4, number] + told) + (isOwn ? [] : Card.crc([UInt8](new))) + (isWrong ? [1] : []))
            return (talk.say(0xC4, [number] + hidden).suffix(2), talk.card)
        }
        let new = Data(repeating: 0x44, count: 16), own = (UInt8(0), Self.master)
        #expect(try change(2, from: Self.reader, to: new, signedInWith: own).card.applications[0xF51800]?.keys[2] == .init(new, version: 9))
        #expect(try change(0, from: Self.master, to: new, signedInWith: own).card.applications[0xF51800]?.keys[0] == .init(new, version: 9))
        #expect(try change(2, from: Self.writer, to: new, signedInWith: own).answer == [0x91, 0x1E] && change(2, from: Self.reader, to: new, signedInWith: own, isWrong: true).answer == [0x91, 0x1E])
        #expect(try change(3, from: Self.reader, to: new, signedInWith: own).answer == [0x91, 0x40] && change(2, from: Self.reader, to: new, signedInWith: (1, Self.writer)).answer == [0x91, 0x9D])
        #expect(try change(0, from: Self.master, to: new, signedInWith: own, settings: 0x0A).answer == [0x91, 0x9D] && change(1, from: Self.writer, to: new, signedInWith: own, settings: 0xFB).answer == [0x91, 0x9D])
        #expect(try change(1, from: Self.writer, to: new, signedInWith: (1, Self.writer), settings: 0xEB).answer == Self.done)
    }

    /// Seen on real ones: an EV1 that's asked for more of a list while somebody's signed in never works again.
    @Test func anEV1BreaksWhenAskedForMore() throws {
        for (generation, breaks) in [(Card.Generation.ev1, true), (.ev3, false)] {
            var talk = Talk(card: Card(generation, number: ChipSamples.number))
            talk.card.ownKey = .init(Self.master)
            for number in 1...25 { talk.card.applications[number] = .init(keys: [.new]) }
            #expect(talk.say(0x6A).count == 59 && talk.say(0xAF).count == 20 && !talk.card.isBroken)
            _ = try talk.signIn(0, Self.master)
            #expect(talk.say(0x6A).suffix(2) == [0x91, 0xAF])
            #expect(talk.say(0xAF).suffix(2) == (breaks ? [0x91, 0xC1] : Self.done) && talk.card.isBroken == breaks)
            #expect(talk.say(0x6A).suffix(2) == (breaks ? [0x91, 0xCD] : [0x91, 0xAF]))
        }
    }

    @Test func itForgetsWhoItWasTalkingTo() async throws {
        let chip = SimulatedChip(card()), select = Data(Self.bytes("905A000003 0018F5 00"))
        #expect([UInt8](try await chip.send(select)) == Self.done)
        await chip.putBack()
        #expect([UInt8](try await chip.send(Data(Self.bytes("906F000000")))) == [0x91, 0x9D])
        // The reader's own commands go to the reader.
        #expect([UInt8](try await chip.send(Data([0xFF, 0xCA, 0, 0, 0]))) == [UInt8](ChipSamples.number) + [0x90, 0x00])
        #expect(chip.greeting == Data([0x3B, 0x81, 0x80, 0x01, 0x80, 0x80]))
    }

    @Test func anyCommandIsAnswered() throws {
        var random = SeededRandom(31)
        for generation in Card.Generation.allCases {
            var talk = Talk(card: card(generation))
            for step in 0..<4_000 {
                if step % 40 == 0 {
                    _ = talk.say(0x5A, Self.here)
                    _ = try? talk.signIn(UInt8(step / 40 % 3), [Self.master, Self.writer, Self.reader][step / 40 % 3])
                }
                let command: UInt8 = [0x60, 0xAF, 0x5A, 0xAA, 0x45, 0x64, 0x6E, 0x6A, 0x6F, 0xF5, 0xCA, 0xCD, 0xDF, 0xC4, 0xBD, 0x3D, 0x51].randomElement(using: &random)!
                let count = [0, 1, 3, 5, 7, 23, 33, 40].randomElement(using: &random)!
                #expect(talk.say(command, (0..<count).map { _ in Bool.random(using: &random) ? UInt8.random(in: 0...2, using: &random) : .random(in: 0...255, using: &random) }).count >= 2)
            }
        }
    }
}
