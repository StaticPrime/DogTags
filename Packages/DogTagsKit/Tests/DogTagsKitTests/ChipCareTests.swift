import Foundation
import Testing
@testable import DogTagsKit

/// What can't be put right on a card, and what one person's card must not tell of another.
@Suite struct ChipCareTests {
    typealias S = ChipSamples

    private func chip(_ chip: PagedChip, _ reader: SimulatedChip.Reader = .simple, name: UInt16 = 3) -> SimulatedChip {
        SimulatedChip(chip.kind, chip: chip, number: S.number, reader: reader, greeting: ChipGreeting.bytes(named: name))
    }

    // MARK: What's written once

    /// A blank chip is told how much room it has, and never anything else again: 48 bytes on the smallest, and all there is on the larger
    /// ones, whose readers often call them by the smallest one's name and can't ask them.
    @Test(arguments: SimulatedChip.Reader.allCases) func aBlankChipIsToldItsOwnRoom(on reader: SimulatedChip.Reader) async throws {
        for (kind, size) in [(PagedChip.ultralight, 0x06), (.ultralightSmall, 0x06), (.ultralightLarge, 0x10), (.ultralightC, 0x12)] as [(PagedChip, UInt8)] {
            let card = chip(kind, reader), watched = WatchedChip(card)
            try await ChipSession(watched).write(S.links("example.org"), key: S.noKeys)
            #expect([UInt8](await card.memory[12..<16]) == [0xE1, 0x10, size, 0], "\(kind.pageCount) pages")
            #expect(S.words(await card.messages) == ["link https://example.org"])
            // It's found out without a question old chips don't know, and without asking for a page that isn't there.
            #expect(await watched.commands.allSatisfy { ![0x00, 0xC2].contains($0[1]) && ($0[1] != 0xB0 || Int($0[3]) < kind.pageCount) }, "\(kind.pageCount) pages")
        }
    }

    /// The reader's own name for a chip isn't taken for how much room it has.
    @Test func aBlankChipWithAnothersNameIsToldItsOwnRoom() async throws {
        let card = chip(.ultralight, name: 0x3A)
        try await ChipSession(card).write(S.links("example.org"), key: S.noKeys)
        #expect(await card.memory[14] == 0x06)
    }

    /// One that's no size that's known here is left alone.
    @Test(arguments: SimulatedChip.Reader.allCases) func aBlankChipOfAnotherSizeIsLeftAlone(on reader: SimulatedChip.Reader) async throws {
        for pages in [14, 30, 42, 60] {
            let card = chip(PagedChip(kind: .ultralight, pageCount: pages, messageBytes: 40, lockPage: nil), reader), before = await card.memory, watched = WatchedChip(card)
            #expect(await S.error { try await ChipSession(watched).write(S.links("example.org"), key: S.noKeys) } == .wrongKind(.other(nil)))
            #expect(await watched.writes.isEmpty)
            #expect(await card.memory == before)
            #expect(try await ChipSession(card).identify() == ChipReading(kind: .other(nil), number: S.number))
        }
    }

    /// Readers that give a page at a time can't show where a chip ends. The smallest is known by having no more, and a larger one isn't guessed at.
    @Test func aPageAtATimeIsEnoughForTheSmallest() async throws {
        let refusals: [@Sendable ([UInt8], Data) -> Data] = [
            { $0[1] == 0xB0 && $0[4] != 4 ? Data([0x67, 0x00]) : $1 }, { $0[1] == 0xB0 && $0[4] != 4 ? Data([0x6C, 0x04]) : $1 },
            { $0[1] == 0xB0 && $1.count > 4 ? $1.prefix(4) + Data([0x90, 0x00]) : $1 }
        ]
        for refusal in refusals {
            let small = chip(.ultralight), large = chip(.ultralightC), before = await large.memory
            try await ChipSession(WatchedChip(small, changing: refusal)).write(S.links("example.org"), key: S.noKeys)
            #expect(await small.memory[14] == 0x06)
            #expect(await S.error { try await ChipSession(WatchedChip(large, changing: refusal)).write(S.links("example.org"), key: S.noKeys) } == .wrongKind(.other(nil)))
            #expect(await large.memory == before)
        }
    }

    /// The Ultralight with 40 bytes says the same of its size as the one with 48.
    @Test func theSmallestUltralightIsntTakenForALargerOne() {
        #expect(PagedChip.Version([0, 4, 3, 1, 2, 0, 0x0B, 3]) == .other(nil) && PagedChip.Version([0, 4, 3, 2, 2, 0, 0x0B, 3]) == .other(nil))
    }

    // MARK: What's left of somebody else's

    /// A card that was somebody else's has nothing of theirs on it once it's written, however much longer theirs was.
    @Test(arguments: [ChipKind.ntag213, .ntag215, .ntag216, .ultralight]) func aUsedCardTellsNothingOfItsLastPerson(_ kind: ChipKind) async throws {
        let theirs = String(repeating: "Ana Silva ", count: (kind.room - 10) / 10), card = SimulatedChip(kind, number: S.number)
        try await ChipSession(card).write(S.text(theirs), key: S.noKeys)
        try await ChipSession(card).write(S.links("a.bc"), key: S.noKeys)
        let fresh = SimulatedChip(kind, number: S.number)
        try await ChipSession(fresh).write(S.links("a.bc"), key: S.noKeys)
        let new = await fresh.memory
        #expect(await card.memory == new)
    }

    /// Taken away at any moment and then written for somebody else, it's the same.
    @Test func nothingIsLeftHoweverOftenItsTakenAway() async throws {
        let theirs = S.text(String(repeating: "Ana Silva ", count: 12))
        let fresh = SimulatedChip(.ntag213, number: S.number)
        try await ChipSession(fresh).write(S.links("a.bc"), key: S.noKeys)
        let new = await fresh.memory
        for commands in 0..<200 {
            let card = SimulatedChip(.ntag213, number: S.number)
            try await ChipSession(card).write(theirs, key: S.noKeys)
            await card.takeAway(after: commands)
            let error = await S.error { try await ChipSession(card).write(S.text("Bo Chen, team 7"), key: S.noKeys) }
            await card.putBack()
            try await ChipSession(card).write(S.links("a.bc"), key: S.noKeys)
            #expect(await card.memory == new, "\(commands)")
            if error == nil { return #expect(commands > 40) }
        }
        Issue.record("It never ended.")
    }

    /// Shorter words in a sector leave nothing of the longer ones that were there, which a door would read on into.
    @Test func shorterWordsInASectorLeaveNoneOfTheLongerOnes() async throws {
        for (sector, block) in [(2, 0), (0, 1), (35, 3)] {
            let room = try #require(ClassicSectors.room(in: sector, from: block))
            for count in [17, 32, room] where count <= room {
                func recipe(_ words: String) -> ChipRecipe { ChipRecipe(sectors: [ChipSector(sector: sector, block: block, words: words)]) }
                let whole = SimulatedChip(.classic4K, number: S.shortNumber), start = await whole.memory
                try await ChipSession(whole).write(recipe(String(repeating: "x", count: count)), key: S.noKeys)
                var steps = 0
                while steps < 80 {
                    let card = SimulatedChip(.classic4K, number: S.shortNumber)
                    try await ChipSession(card).write(recipe(String(repeating: "x", count: count)), key: S.noKeys)
                    await card.takeAway(after: steps)
                    let error = await S.error { try await ChipSession(card).write(recipe("Bo"), key: S.noKeys) }
                    await card.putBack()
                    try await ChipSession(card).write(recipe("Bo"), key: S.noKeys)
                    var expected = start
                    expected.replaceSubrange((ClassicSectors.firstBlock(of: sector) + block) * 16..<(ClassicSectors.firstBlock(of: sector) + block) * 16 + 2, with: Data("Bo".utf8))
                    #expect(await card.memory == expected, "\(sector), \(count), \(steps)")
                    if error == nil { break }
                    steps += 1
                }
                #expect(steps > 8 && steps < 80)
            }
        }
    }

    /// What isn't the rest of the same words is somebody else's, and stays: another entry's block, other data, and one the key can't write.
    @Test func whatElseIsInASectorStays() async throws {
        let full = String(repeating: "x", count: 16), start = ClassicSectors.firstBlock(of: 3) * 16
        func after(_ second: [UInt8], _ sectors: [ChipSector] = [ChipSector(sector: 3, words: "Bo")], access: [UInt8]? = nil, key: ChipSector.Key = .factory) async throws -> [UInt8] {
            let card = SimulatedChip(.classic1K, number: S.shortNumber)
            await card.put(Array(full.utf8) + second, at: start)
            if let access { await card.put(access, at: ClassicSectors.keyBlock(of: 3) * 16 + 6) }
            try await ChipSession(card).write(ChipRecipe(sectors: sectors), key: S.noKeys)
            #expect(await card.memory[start..<start + 16] == Data("Bo".utf8) + Data(count: 14))
            return [UInt8](await card.memory[start + 16..<start + 48])
        }
        let words = Array("Gate 7".utf8) + [UInt8](repeating: 0, count: 26)
        #expect(try await after(words) == [UInt8](repeating: 0, count: 32))
        // Not text, and text with something after it.
        for other in [[0xFF, 0xFE, 1, 2] + [UInt8](repeating: 0, count: 28), Array("Gate".utf8) + [0, 7] + [UInt8](repeating: 0, count: 26)] { #expect(try await after(other) == other) }
        // Another entry of the badge's own, with something in it for this person or not.
        let entries = [ChipSector(sector: 3, words: "Bo"), ChipSector(sector: 3, block: 1, words: "")]
        #expect(try await after(words, entries) == words)
        // The second block can be read with either key, and written with neither.
        #expect(try await after(words, access: [0xDF, 0x07, 0x82]) == words)
    }

    // MARK: Keys

    /// A reader remembers the last key it was given, for whoever uses it next, so the last is one that everybody knows.
    @Test func theReaderIsLeftWithNoKeyOfTheirs() async throws {
        let id = UUID(), recipe = ChipRecipe(sectors: [ChipSector(sector: 4, words: "Ana", key: .kept(id, name: "Doors"))])
        for (first, error) in [(S.firstKey, nil), (S.secondKey, ChipError.wrongKey(sector: 4))] {
            let card = SimulatedChip(.classic1K, number: S.shortNumber), watched = WatchedChip(card)
            await card.setKeys(first, S.secondKey, inSector: 4)
            #expect(await S.error { try await ChipSession(watched).write(recipe) { _ in S.firstKey } } == error)
            let held = await watched.commands.filter { $0[1] == 0x82 }.map { Data($0[5...]) }
            #expect(held.first == S.firstKey && held.last == Data(ChipPlan.factoryKey))
        }
    }

    // MARK: Told wrong

    /// Settings that a password keeps from being read come back as the chip's first pages, since it reads on from its start there (NTAG21x).
    /// Nothing before them is closed then, whatever the chip's number is.
    @Test func settingsKeptFromReadersCloseNothingElse() async throws {
        for (kind, page) in [(ChipKind.ntag213, 40), (.ntag215, 130), (.ntag216, 226)] {
            // Its check byte is where the first page that takes a password would be.
            for last in [UInt8](arrayLiteral: 0x04, 0x11, 0x2F, 0xF0) {
                let number = Data([0x04, 0xA1, 0x88 ^ 0x04 ^ 0xA1 ^ last, 1, 2, 3, 4]), card = SimulatedChip(kind, number: number), start = await card.memory.prefix(12)
                let watched = WatchedChip(card) { $0[1] == 0xB0 && Int($0[3]) == page && $1.count == 18 ? $1.prefix(4) + start + $1.suffix(2) : $1 }
                #expect(try await ChipSession(watched).identify() == ChipReading(kind: kind, number: number, room: kind.room))
            }
        }
    }
}
