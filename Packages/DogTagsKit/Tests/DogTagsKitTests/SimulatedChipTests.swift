import Foundation
import Testing
@testable import DogTagsKit

/// The card that isn't there, byte by byte: what a real one answers, sent by hand and not by `ChipSession`.
@Suite struct SimulatedChipTests {
    typealias S = ChipSamples

    private func ask(_ card: SimulatedChip, _ command: [UInt8]) async throws -> [UInt8] { [UInt8](try await card.send(Data(command))) }
    private static let done: [UInt8] = [0x90, 0x00], failed: [UInt8] = [0x63, 0x00]
    private static let factory = [UInt8](repeating: 0xFF, count: 6)

    @Test func aNumberIsGiven() async throws {
        for kind in ChipKind.writable + [.other(nil)] {
            #expect(try await ask(SimulatedChip(kind, number: S.number(for: kind)), [0xFF, 0xCA, 0, 0, 0]) == [UInt8](S.number(for: kind)) + Self.done)
        }
    }

    @Test func pagesAreReadFourAtATime() async throws {
        let card = SimulatedChip(.ntag213, number: S.number)
        // Its number with its check bytes, the locks, and what it has room for.
        #expect(try await ask(card, [0xFF, 0xB0, 0, 0, 16]) == [0x04, 0xA1, 0xB2, 0x9F, 0xC3, 0xD4, 0xE5, 0xF6, 0x04, 0x48, 0, 0, 0xE1, 0x10, 0x12, 0] + Self.done)
        #expect(try await ask(card, [0xFF, 0xB0, 0, 4, 4]) == [0x01, 0x03, 0xA0, 0x0C] + Self.done)
        // From the last page it goes on with the first, and there's none after it.
        #expect(try await ask(card, [0xFF, 0xB0, 0, 44, 16]) == [0, 0, 0, 0, 0x04, 0xA1, 0xB2, 0x9F, 0xC3, 0xD4, 0xE5, 0xF6, 0x04, 0x48, 0, 0] + Self.done)
        #expect(try await ask(card, [0xFF, 0xB0, 0, 45, 16]) == Self.failed)
        #expect(try await ask(card, [0xFF, 0xB0, 0, 4, 32]) == [0x6C, 0x10])
    }

    @Test func pagesAreWrittenOneAtATime() async throws {
        let card = SimulatedChip(.ultralight, number: S.number)
        #expect(try await ask(card, [0xFF, 0xD6, 0, 5, 4, 1, 2, 3, 4]) == Self.done)
        #expect(try await ask(card, [0xFF, 0xB0, 0, 5, 4]) == [1, 2, 3, 4] + Self.done)
        // The number stays, and there's no page 16.
        for page: UInt8 in [0, 1, 16, 200] { #expect(try await ask(card, [0xFF, 0xD6, 0, page, 4, 1, 2, 3, 4]) == Self.failed) }
        #expect(try await ask(card, [0xFF, 0xD6, 0, 5, 16, 1, 2, 3, 4]) == [0x67, 0x00])
        // Page 3 is written once: bits are added to it, and never taken away.
        _ = try await ask(card, [0xFF, 0xD6, 0, 3, 4, 0xE1, 0x10, 0x06, 0])
        _ = try await ask(card, [0xFF, 0xD6, 0, 3, 4, 0, 0, 0x01, 0])
        #expect(try await ask(card, [0xFF, 0xB0, 0, 3, 4]) == [0xE1, 0x10, 0x07, 0] + Self.done)
        // Locking a page, and trying to unlock it.
        _ = try await ask(card, [0xFF, 0xD6, 0, 2, 4, 0, 0, 0x20, 0])
        _ = try await ask(card, [0xFF, 0xD6, 0, 2, 4, 0, 0, 0, 0])
        #expect(try await ask(card, [0xFF, 0xD6, 0, 5, 4, 9, 9, 9, 9]) == Self.failed)
        #expect(try await ask(card, [0xFF, 0xD6, 0, 6, 4, 9, 9, 9, 9]) == Self.done)
    }

    @Test func sectorsTakeTheirKey() async throws {
        let card = SimulatedChip(.classic1K, number: S.shortNumber), block: UInt8 = 9
        #expect(try await ask(card, [0xFF, 0xB0, 0, block, 16]) == [0x69, 0x82])
        // No key has been given to the reader yet.
        #expect(try await ask(card, [0xFF, 0x86, 0, 0, 5, 1, 0, block, 0x60, 0]) == [0x69, 0x84])
        #expect(try await ask(card, [0xFF, 0x82, 0, 0, 6] + Self.factory) == Self.done)
        #expect(try await ask(card, [0xFF, 0x86, 0, 0, 5, 1, 0, block, 0x60, 0]) == Self.done)
        #expect(try await ask(card, [0xFF, 0xD6, 0, block, 16] + [UInt8](1...16)) == Self.done)
        #expect(try await ask(card, [0xFF, 0xB0, 0, block, 16]) == [UInt8](1...16) + Self.done)
        // Its keys' block shows what they may do and the second, and never the first.
        #expect(try await ask(card, [0xFF, 0xB0, 0, 11, 16]) == [0, 0, 0, 0, 0, 0, 0xFF, 0x07, 0x80, 0x69] + Self.factory + Self.done)
        // Only that sector is open, and a wrong key closes it.
        #expect(try await ask(card, [0xFF, 0xB0, 0, 12, 16]) == [0x69, 0x82])
        #expect(try await ask(card, [0xFF, 0x82, 0, 1, 6, 1, 2, 3, 4, 5, 6]) == Self.done)
        #expect(try await ask(card, [0xFF, 0x86, 0, 0, 5, 1, 0, block, 0x60, 1]) == Self.failed)
        #expect(try await ask(card, [0xFF, 0xB0, 0, block, 16]) == [0x69, 0x82])
        // The first block has the card's number, and takes nothing else.
        #expect(try await ask(card, [0xFF, 0x86, 0, 0, 5, 1, 0, 0, 0x60, 0]) == Self.done)
        #expect(try await ask(card, [0xFF, 0xB0, 0, 0, 4]) == [UInt8](S.shortNumber) + Self.done)
        #expect(try await ask(card, [0xFF, 0xD6, 0, 0, 16] + [UInt8](1...16)) == Self.failed)
    }

    @Test func theLongSectorsAreWhereTheyShouldBe() async throws {
        #expect((0..<40).map(ClassicSectors.firstBlock) == (0..<32).map { $0 * 4 } + (0..<8).map { 128 + $0 * 16 } && (0..<40).map(ClassicSectors.keyBlock).suffix(3) == [223, 239, 255])
        #expect((0..<256).allSatisfy { block in
            let sector = ClassicSectors.sector(of: block)
            return (ClassicSectors.firstBlock(of: sector)...ClassicSectors.keyBlock(of: sector)).contains(block)
        })
        let sizes = [ChipKind.classic1K: 1_024, .classic4K: 4_096, .ultralight: 64, .ntag213: 180, .ntag215: 540, .ntag216: 924]
        for (kind, size) in sizes { #expect(await SimulatedChip(kind, number: S.number).memory.count == size) }
    }

    /// Each way of handing a card's own question on, and what happens to a card that doesn't know it.
    @Test func readersHandQuestionsOn() async throws {
        let version: [UInt8] = [0, 4, 4, 2, 1, 0, 0x11, 3], direct: [UInt8] = [0xFF, 0, 0, 0, 3, 0xD4, 0x42, 0x60], first: [UInt8] = [0xFF, 0xB0, 0, 0, 4]
        #expect(try await ask(SimulatedChip(.ntag215, number: S.number, reader: .direct), direct) == [0xD5, 0x43, 0] + version + Self.done)
        let old = SimulatedChip(.ultralight, number: S.number, reader: .direct)
        #expect(try await ask(old, direct) == [0xD5, 0x43, 1] + Self.done)
        #expect(try await ask(old, first) == Self.failed)
        _ = try await ask(old, [0xFF, 0, 0, 0, 4, 0xD4, 0x4A, 1, 0])
        #expect(try await ask(old, first).suffix(2) == Self.done)
        let standard = SimulatedChip(.ntag215, number: S.number, reader: .standard)
        #expect(try await ask(standard, [0xFF, 0xC2, 0, 0, 2, 0x81, 0]).suffix(2) == Self.done)
        #expect(try await ask(standard, [0xFF, 0xC2, 0, 1, 3, 0x95, 1, 0x60, 0]).suffix(12) == [0x97, 8] + version + Self.done)
        #expect(try await ask(standard, first) == [0x69, 0x86])
        #expect(try await ask(standard, [0xFF, 0xC2, 0, 0, 2, 0x82, 0]).suffix(2) == Self.done)
        #expect(try await ask(standard, first).suffix(2) == Self.done)
        let simple = SimulatedChip(.ntag215, number: S.number)
        for command in [direct, [0xFF, 0xC2, 0, 0, 2, 0x81, 0]] { #expect(try await ask(simple, command) == [0x6A, 0x81]) }
    }

    @Test func itCanBeTakenAwayAndPutBack() async throws {
        let card = SimulatedChip(.ntag213, number: S.number), question: [UInt8] = [0xFF, 0xCA, 0, 0, 0]
        await card.takeAway(after: 2)
        for _ in 0..<2 { #expect(try await ask(card, question).count == 9) }
        for _ in 0..<2 { #expect(await S.error { _ = try await ask(card, question) } == .cardGone) }
        #expect(await card.commandCount == 2)
        await card.putBack()
        #expect(try await ask(card, question).count == 9)
        await card.takeAway()
        #expect(await S.error { _ = try await ask(card, question) } == .cardGone)
    }

    /// It's asked anything at all in checks of the app, too.
    @Test func anyCommandIsAnswered() async throws {
        var random = SeededRandom(77)
        for kind in ChipKind.writable + [.other(nil)] {
            for reader in SimulatedChip.Reader.allCases {
                let card = SimulatedChip(kind, number: S.number(for: kind), reader: reader)
                for _ in 0..<800 {
                    var command = (0..<Int.random(in: 0...24, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
                    if !command.isEmpty { command[0] = 0xFF }
                    if command.count > 1 { command[1] = [0xCA, 0xB0, 0xD6, 0x82, 0x86, 0xC2, 0x00].randomElement(using: &random)! }
                    if command.count > 4, Bool.random(using: &random) { command[4] = UInt8(command.count - 5) }
                    #expect(try await ask(card, command).count >= 2)
                }
                let new = await SimulatedChip(kind, number: S.number(for: kind)).memory
                #expect(await card.memory.prefix(7) == new.prefix(7))
                await card.lock()
                _ = await card.messages
            }
        }
        #expect(await SimulatedChip(.classic1K, number: Data(repeating: 1, count: 5_000)).memory.count == 1_024)
        for (kind, sector) in [(ChipKind.ntag213, 0), (.classic1K, 16), (.classic1K, -1), (.classic4K, .max)] {
            #expect(await SimulatedChip(kind, number: Data()).contents(ofSector: sector) == nil)
        }
    }
}
