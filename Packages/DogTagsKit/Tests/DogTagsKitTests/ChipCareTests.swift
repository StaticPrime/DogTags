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
