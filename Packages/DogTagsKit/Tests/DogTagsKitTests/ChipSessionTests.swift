import Foundation
import Testing
@testable import DogTagsKit

/// Reading and writing cards, against simulated ones.
@Suite struct ChipSessionTests {
    typealias S = ChipSamples

    private func card(_ kind: ChipKind, _ reader: SimulatedChip.Reader = .simple) -> SimulatedChip { SimulatedChip(kind, number: S.number(for: kind), reader: reader) }

    private static let paged: [ChipKind] = [.ntag213, .ntag215, .ntag216, .ultralight], sectored: [ChipKind] = [.classic1K, .classic4K]

    // MARK: Knowing a card

    @Test(arguments: ChipKind.writable, SimulatedChip.Reader.allCases)
    func everyKindIsKnown(_ kind: ChipKind, on reader: SimulatedChip.Reader) async throws {
        let card = card(kind, reader), before = await card.memory
        #expect(try await ChipSession(card).identify() == ChipReading(kind: kind, number: S.number(for: kind), room: kind.room))
        #expect(await card.memory == before)
    }

    /// PC/SC part 3's names, as readers give them.
    @Test func cardsAreKnownByWhatReadersSay() {
        #expect(ChipGreeting.bytes(named: 1) == Data([0x3B, 0x8F, 0x80, 0x01, 0x80, 0x4F, 0x0C, 0xA0, 0, 0, 0x03, 0x06, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0x6A]))
        #expect(ChipGreeting(ChipGreeting.bytes(named: 1)) == .sectors(.classic1K) && ChipGreeting(ChipGreeting.bytes(named: 2)) == .sectors(.classic4K))
        #expect(ChipGreeting(ChipGreeting.bytes(named: 3)) == .pages(nil) && ChipGreeting(ChipGreeting.bytes(named: 0x3A)) == .pages(.ultralightC))
        #expect(ChipGreeting(ChipGreeting.bytes(named: 0x26)) == .other("MIFARE Mini") && ChipGreeting(ChipGreeting.bytes(named: 0x7777)) == .other(nil))
        for other in [Data(), Data([0x3B]), Data([0x3B, 0x81, 0x80, 0x01]), Data([0x3B, 0x04, 0x41, 0x11, 0x77, 0x81]), Data(repeating: 0xA0, count: 5_000)] { #expect(ChipGreeting(other) == .other(nil)) }
        // A card with a program of its own can be asked, and so can one whose name is cut short.
        for asked in [Data([0x3B, 0x81, 0x80, 0x01, 0x80, 0x80]), ChipGreeting.bytes(named: 1).prefix(13)] { #expect(ChipGreeting(asked) == .program) }
    }

    @Test func otherCardsOnlyGiveTheirNumber() async throws {
        for count in [4, 7, 8, 10] {
            let number = Data((1...count).map(UInt8.init)), card = WatchedChip(SimulatedChip(.other(nil), number: number))
            #expect(try await ChipSession(card).identify() == ChipReading(kind: .other(nil), number: number))
            #expect(await S.error { try await ChipSession(card).write(S.links("example.org"), key: S.noKeys) } == .wrongKind(.other(nil)))
            // Nothing's asked of it but its number, and what it is.
            #expect(await card.commands.allSatisfy { $0 == ReaderCommand.number || [0x5A, 0x60].contains($0[1]) })
        }
    }

    /// One that's made up each time, none at all, and ones no card has.
    @Test func someNumbersArentACardsOwn() async throws {
        for number: [UInt8] in [[0x08, 1, 2, 3], [], [1, 2, 3], [0, 0, 0, 0], [UInt8](repeating: 1, count: 200)] {
            #expect(try await ChipSession(SimulatedChip(.other(nil), number: Data(number))).identify().number == nil)
        }
        #expect(try await ChipSession(SimulatedChip(.other(nil), number: Data([0x08, 1, 2, 3, 4, 5, 6]))).identify().number != nil)
        let card = card(.ntag213)
        await card.refuse(0xCA)
        #expect(try await ChipSession(card).identify() == ChipReading(kind: .ntag213, number: nil, room: 137))
    }

    /// The chips that go by the name Ultralight, and ones that were never set up for messages, on each kind of reader.
    @Test(arguments: SimulatedChip.Reader.allCases)
    func chipsAreToldApart(on reader: SimulatedChip.Reader) async throws {
        func reading(_ chip: PagedChip, _ settings: [UInt8]? = nil, name: UInt16 = 3) async throws -> ChipReading {
            let card = SimulatedChip(chip.kind, chip: chip, number: S.number, reader: reader, greeting: ChipGreeting.bytes(named: name))
            if let settings { await card.put(settings, at: 12) }
            let reading = try await ChipSession(card).identify()
            // Whatever it was asked, it still listens, and the room it said is there.
            let words = String(repeating: "x", count: min(reading.room, 254) - 7)
            try await ChipSession(card).write(S.text(words), key: S.noKeys)
            #expect(S.words(await card.messages) == ["text \(words)"])
            return reading
        }
        #expect(try await reading(.ultralightC, [0xE1, 0x10, 0x12, 0]).room == 142)
        #expect(try await reading(.ultralightC).room == 142)
        #expect(try await reading(.ultralightC, name: 0x3A).room == 142)
        #expect(try await reading(.ultralightSmall).room == 46)
        #expect(try await reading(.ultralightLarge).room == 126)
        #expect(try await reading(.ultralightLarge, [0xE1, 0x10, 0x10, 0]).room == 126)
        #expect(try await reading(.ntag215, [0, 0, 0, 0]) == ChipReading(kind: .ntag215, number: S.number, room: 492))
    }

    @Test func whatAChipSaysOfItselfIsRead() {
        #expect(PagedChip.Version([0, 4, 4, 2, 1, 0, 0x0F, 3]) == .known(.ntag213) && PagedChip.Version([0, 4, 4, 2, 1, 0, 0x11, 3]) == .known(.ntag215))
        #expect(PagedChip.Version([0, 4, 4, 2, 1, 0, 0x13, 3]) == .known(.ntag216) && PagedChip.Version([0, 4, 3, 1, 1, 0, 0x0B, 3]) == .known(.ultralightSmall))
        // Another maker's.
        #expect(PagedChip.Version([0, 0x53, 4, 2, 1, 0, 0x0F, 3]) == .known(.ntag213))
        #expect(PagedChip.Version([0, 4, 4, 5, 2, 0, 0x13, 3]) == .other("NTAG") && PagedChip.Version([0, 4, 8, 0, 0, 0, 0, 0]) == .other(nil))
        #expect([[], [0, 4], [1, 4, 4, 2, 1, 0, 0x0F, 3], [UInt8](repeating: 0, count: 9)].allSatisfy { PagedChip.Version($0) == nil })
        #expect(ChipSession.handedBack([0xC0, 3, 0, 0x90, 0, 0x97, 2, 7, 8]) == [7, 8] && ChipSession.handedBack([0x5F, 0x46, 1, 9, 0x97, 0]) == [])
        for broken: [UInt8] in [[], [0x97], [0x97, 3, 1], [0x97, 0x81, 1, 1], [0xC0, 200], [0x5F], [0x5F, 1], [0x1F, 0x1F, 0x1F]] { #expect(ChipSession.handedBack(broken) == nil) }
    }

    // MARK: Writing messages

    private static let recipes: [ChipRecipe] = [
        S.links("example.org"), S.links("https://www.example.org/staff/7", "ana@example.org", "+351 912 345 678"),
        ChipRecipe(messages: [ChipMessage(kind: .link, words: "example.org"), ChipMessage(kind: .text, words: "Ana Silva")]), S.text("José Costa, équipe 7"),
        S.text(String(repeating: "Safety. ", count: 16)), S.text(String(repeating: "Safety. ", count: 45)), S.text(String(repeating: "Safety. ", count: 105)),
        ChipRecipe(sectors: [ChipSector(sector: 1, words: "Ana Silva")]),
        ChipRecipe(sectors: [ChipSector(sector: 0, block: 1, words: "A"), ChipSector(sector: 5, block: 1, words: "7"), ChipSector(sector: 5, block: 2, words: "8")]),
        ChipRecipe(sectors: [ChipSector(sector: 39, words: String(repeating: "x", count: 240))]),
        ChipRecipe(numberField: UUID()), ChipRecipe(messages: [ChipMessage(words: "  ")], sectors: [ChipSector(sector: 99, words: "")])
    ]

    /// Every kind of card, and every recipe: it's written and reads back, or it's refused and the card is as it was.
    @Test(arguments: ChipKind.writable, recipes)
    func everyKindTakesWhatItCan(_ kind: ChipKind, _ recipe: ChipRecipe) async throws {
        let card = card(kind), before = await card.memory, watched = WatchedChip(card)
        let error = await S.error { try await ChipSession(watched).write(recipe, key: S.noKeys) }
        let after = await card.memory
        if recipe.isEmpty || (recipe.messageSize == 0 && recipe.sectors.allSatisfy(\.words.isEmpty)) {
            #expect(error == nil && after == before)
            #expect(await watched.commands.isEmpty)
        } else if recipe.kinds.contains(kind) {
            #expect(error == nil)
            if kind.sectorCount == 0 { #expect(S.words(await card.messages) == S.words(recipe)) }
            for sector in recipe.sectors {
                let bytes = Array(sector.words.utf8), blocks = [UInt8](try #require(await card.contents(ofSector: sector.sector))).dropFirst(sector.block * 16)
                #expect(blocks.prefix(bytes.count).elementsEqual(bytes))
                // The rest of its last block is zeros.
                #expect(blocks.prefix((bytes.count + 15) / 16 * 16).dropFirst(bytes.count).allSatisfy { $0 == 0 })
            }
        } else {
            #expect(after == before && error != nil)
            #expect(await watched.writes.isEmpty)
            switch error {
            case .wrongKind(kind), .tooLong, .badSector(39): break
            default: Issue.record("It’s refused for another reason.")
            }
        }
        // Only the commands every reader knows, and ones that ask nothing of the chip.
        #expect(await watched.commands.allSatisfy { $0[0] == 0xFF && [0xCA, 0xB0, 0xD6, 0x82, 0x86].contains($0[1]) || $0 == ReaderCommand.handOnDirectly([0x60]) || $0 == ReaderCommand.startHandingOn
            || kind == .desfire && $0[0] == 0x90 && [0x5A, 0x60, 0xAF].contains($0[1]) })
        try await expectOnlyDataChanged(on: card, from: before, writes: await watched.writes)
    }

    /// The number, the locks, the settings, the passwords and the keys are as they were, and no write went near them.
    private func expectOnlyDataChanged(on card: SimulatedChip, from before: Data, writes: [Int]) async throws {
        let after = await card.memory, kind = card.kind
        if kind == .desfire {
            // It has only files, and none of these recipes do.
            #expect(after == before && writes.isEmpty)
        } else if kind.sectorCount > 0 {
            let kept = [0] + (0..<kind.sectorCount).map(ClassicSectors.keyBlock)
            #expect(kept.allSatisfy { after[$0 * 16..<$0 * 16 + 16] == before[$0 * 16..<$0 * 16 + 16] } && Set(writes).isDisjoint(with: kept))
        } else {
            let isNew = before[12..<16].allSatisfy { $0 == 0 }, end = 4 + (kind == .ultralight ? 12 : Int(before[14]) * 2)
            #expect(after.prefix(isNew ? 12 : 16) == before.prefix(isNew ? 12 : 16) && after.dropFirst(end * 4) == before.dropFirst(end * 4))
            #expect(writes.allSatisfy { ((isNew ? 3 : 4)..<end).contains($0) })
        }
    }

    /// An NTAG 213 page by page, worked out by hand: what says how it's locked stays, and the message follows it.
    @Test func theBytesOnACardAreRight() async throws {
        let card = card(.ntag213), watched = WatchedChip(card)
        try await ChipSession(watched).write(S.links("https://example.org"), key: S.noKeys)
        let expected: [UInt8] = [0x01, 0x03, 0xA0, 0x0C, 0x34, 0x03, 0x10, 0xD1, 0x01, 0x0C, 0x55, 0x04] + Array("example.org".utf8) + [0xFE]
        #expect([UInt8](await card.memory[16..<40]) == expected)
        // The page with the length is written first, saying there's nothing, and last.
        #expect(await watched.writes == [5, 6, 7, 8, 9, 5])
        let lengthPages = await watched.commands.filter { $0[1] == 0xD6 && $0[3] == 5 }.map { Array($0[5...]) }
        #expect(lengthPages == [[0x34, 0x03, 0x00, 0xD1], [0x34, 0x03, 0x10, 0xD1]])
    }

    /// A new Ultralight is told that it has messages, and how much room, after they're there to be found empty.
    @Test func aNewUltralightIsSetUpOnce() async throws {
        let card = card(.ultralight), watched = WatchedChip(card)
        try await ChipSession(watched).write(S.links("example.org"), key: S.noKeys)
        #expect([UInt8](await card.memory[12..<18]) == [0xE1, 0x10, 0x06, 0x00, 0x03, 0x10])
        #expect(await watched.writes.filter { $0 == 3 }.count == 1)
        #expect(await watched.writes.prefix(2) == [4, 3])
        try await ChipSession(watched).write(S.links("example.org/2"), key: S.noKeys)
        #expect(await watched.writes.filter { $0 == 3 }.count == 1)
        #expect(S.words(await card.messages) == ["link https://example.org/2"])
        #expect(try await ChipSession(card).identify().room == 46)
    }

    /// The longest message each has room for, and one byte more.
    @Test(arguments: paged) func theLastByteCanBeUsed(_ kind: ChipKind) async throws {
        let around = kind.room > 262 ? 10 : 7, card = card(kind)
        let longest = String(repeating: "x", count: kind.room - around)
        try await ChipSession(card).write(S.text(longest), key: S.noKeys)
        #expect(S.text(longest).messageSize == kind.room)
        #expect(S.words(await card.messages) == ["text \(longest)"])
        let before = await card.memory
        #expect(await S.error { try await ChipSession(card).write(S.text(longest + "x"), key: S.noKeys) } == .tooLong(count: kind.room + 1, most: kind.room))
        #expect(await card.memory == before)
        // A shorter one after it leaves nothing of it to be read.
        try await ChipSession(card).write(S.links("a.bc"), key: S.noKeys)
        #expect(S.words(await card.messages) == ["link https://a.bc"])
    }

    // MARK: Taken away

    /// Taken away after each command in turn: what a phone finds is what was there, nothing, or all of it, and never a part. Put back and
    /// written again, it has it all.
    @Test(arguments: paged) func aCardTakenAwayNeverHasPartOfAMessage(_ kind: ChipKind) async throws {
        let old = S.links("example.org/old", "+351 912 000 000"), new = S.text(kind == .ultralight ? "José Costa, team 7" : String(repeating: "Ana Silva ", count: kind == .ntag213 ? 12 : 30))
        for isWrittenBefore in [true, false] {
            func fresh() async throws -> SimulatedChip {
                let card = card(kind)
                if isWrittenBefore { try await ChipSession(card).write(old, key: S.noKeys) }
                return card
            }
            let whole = try await fresh(), start = await whole.commandCount, before = S.words(await whole.messages)
            try await ChipSession(whole).write(new, key: S.noKeys)
            let count = await whole.commandCount - start, after = S.words(new)
            #expect(count > 10 && count < 400)
            var found: [[String]?] = []
            for commands in 0..<count {
                let card = try await fresh()
                await card.takeAway(after: commands)
                #expect(await S.error { try await ChipSession(card).write(new, key: S.noKeys) } == .cardGone)
                found.append(S.words(await card.messages))
                await card.putBack()
                try await ChipSession(card).write(new, key: S.noKeys)
                #expect(S.words(await card.messages) == after)
            }
            // In this order, and only these.
            let blank = found.firstIndex { $0 != before } ?? 0, done = found.firstIndex(of: after) ?? count
            #expect(found[..<blank].allSatisfy { $0 == before } && found[blank..<done].allSatisfy { $0 == nil } && found[done...].allSatisfy { $0 == after })
            #expect(done > blank || !isWrittenBefore)
        }
    }

    @Test(arguments: sectored) func aClassicCardTakenAwayCanBeWrittenAgain(_ kind: ChipKind) async throws {
        let recipe = ChipRecipe(sectors: [ChipSector(sector: 2, words: "Ana Silva, 000123"), ChipSector(sector: 7, block: 1, words: "Gate 7")])
        let whole = card(kind)
        try await ChipSession(whole).write(recipe, key: S.noKeys)
        for commands in 0..<(await whole.commandCount) {
            let card = card(kind), before = await card.memory
            await card.takeAway(after: commands)
            #expect(await S.error { try await ChipSession(card).write(recipe, key: S.noKeys) } == .cardGone)
            // Both sectors are opened before either is written.
            if commands < 7 { #expect(await card.memory == before) }
            await card.putBack()
            try await ChipSession(card).write(recipe, key: S.noKeys)
            let memory = await whole.memory
            #expect(await card.memory == memory)
        }
    }

    @Test func identifyingACardThatGoesSaysSo() async throws {
        for kind in ChipKind.writable {
            let whole = card(kind, .standard)
            _ = try await ChipSession(whole).identify()
            for commands in 0..<(await whole.commandCount) {
                let card = card(kind, .standard)
                await card.takeAway(after: commands)
                #expect(await S.error { _ = try await ChipSession(card).identify() } == .cardGone)
            }
        }
    }

    /// Stopped before it starts, it writes nothing.
    @Test func cancellingLeavesTheCard() async throws {
        for (kind, recipe) in [(ChipKind.ntag213, S.links("example.org")), (.classic1K, ChipRecipe(sectors: [ChipSector(words: "7")]))] {
            let card = card(kind), before = await card.memory
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await ChipSession(card).write(recipe, key: S.noKeys)
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(await card.memory == before)
        }
    }

    // MARK: Found before anything's written

    @Test func whatsWrongIsFoundFirst() async throws {
        let id = UUID()
        func sectors(_ sectors: ChipSector...) -> ChipRecipe { ChipRecipe(sectors: sectors) }
        let long = String(repeating: "x", count: 49)
        let wrong: [(ChipKind, ChipRecipe, ChipError)] = [
            (.ntag213, S.links("example.org", "Ana Silva"), .badLink("It isn’t a web address, a phone number or an email address.")),
            (.ntag216, S.text(String(repeating: "x", count: 900)), .tooLong(count: 910, most: 868)),
            (.classic1K, S.links("example.org"), .wrongKind(.classic1K)), (.ntag213, sectors(ChipSector(words: "7")), .wrongKind(.ntag213)),
            (.classic1K, ChipRecipe(messages: [ChipMessage(words: "example.org")], sectors: [ChipSector(words: "7")]), .messagesAndSectors),
            (.classic1K, sectors(ChipSector(words: "7"), ChipSector(sector: 16, words: "7")), .badSector(16)),
            (.classic4K, sectors(ChipSector(sector: 40, words: "7")), .badSector(40)), (.classic1K, sectors(ChipSector(sector: -1, words: "7")), .badSector(-1)),
            (.classic1K, sectors(ChipSector(sector: .max, block: .max, words: "7")), .badSector(.max)), (.classic1K, sectors(ChipSector(sector: 0, block: 0, words: "7")), .badSector(0)),
            (.classic1K, sectors(ChipSector(sector: 3, block: 3, words: "7")), .badSector(3)), (.classic1K, sectors(ChipSector(sector: 3, block: -1, words: "7")), .badSector(3)),
            (.classic4K, sectors(ChipSector(sector: 32, block: 15, words: "7")), .badSector(32)),
            (.classic1K, sectors(ChipSector(sector: 3, words: long)), .sectorTooLong(sector: 3, count: 49, most: 48)),
            (.classic1K, sectors(ChipSector(sector: 0, block: 1, words: long)), .sectorTooLong(sector: 0, count: 49, most: 32)),
            (.classic1K, sectors(ChipSector(sector: 3, words: "Ana Silva, badge 7"), ChipSector(sector: 3, block: 1, words: "7")), .sectorsOverlap(3)),
            (.classic1K, sectors(ChipSector(words: "7"), ChipSector(sector: 2, words: "7", key: .kept(id, name: "Doors"))), .missingKey("Doors"))
        ]
        for (kind, recipe, expected) in wrong {
            let card = card(kind), before = await card.memory
            #expect(await S.error { try await ChipSession(card).write(recipe, key: S.noKeys) } == expected)
            #expect(await card.memory == before)
        }
        // A key that isn't one.
        let recipe = sectors(ChipSector(words: "7", key: .kept(id, name: "Doors")))
        #expect(await S.error { try await ChipSession(card(.classic1K)).write(recipe) { _ in Data([1, 2, 3]) } } == .missingKey("Doors"))
    }

    // MARK: Keys

    private static let kept = UUID()
    /// Blocks that only the second key writes, as doors have them, and the first key reads.
    private static let doorAccess: [UInt8] = [0x78, 0x77, 0x88]

    @Test func keysOpenTheirOwnSectors() async throws {
        let card = card(.classic1K), key: @Sendable (UUID) -> Data? = { $0 == Self.kept ? S.firstKey : nil }
        await card.setKeys(S.firstKey, S.secondKey, inSector: 4)
        let recipe = ChipRecipe(sectors: [ChipSector(sector: 4, words: "Ana", key: .kept(Self.kept, name: "Doors")), ChipSector(sector: 5, words: "Bo")])
        let watched = WatchedChip(card)
        try await ChipSession(watched).write(recipe, key: key)
        #expect(await card.contents(ofSector: 4)?.prefix(4) == Data("Ana\0".utf8))
        #expect(await card.contents(ofSector: 5)?.prefix(3) == Data("Bo\0".utf8))
        // Only the two keys the recipe has are ever tried, and the reader isn't told to remember them.
        let held = await watched.commands.filter { $0[1] == 0x82 }
        #expect(Set(held.map { Data($0[5...]) }) == [S.firstKey, Data(ChipPlan.factoryKey)] && held.allSatisfy { $0[2] == 0 })
    }

    @Test func aWrongKeyIsFoundBeforeAnyWrite() async throws {
        let card = card(.classic1K)
        await card.setKeys(S.firstKey, S.secondKey, inSector: 5)
        let before = await card.memory, first = ChipSector(sector: 4, words: "Ana")
        func write(_ sector: ChipSector) async -> ChipError? {
            await S.error { try await ChipSession(card).write(ChipRecipe(sectors: [first, sector])) { _ in S.secondKey } }
        }
        #expect(await write(ChipSector(sector: 5, words: "Bo")) == .wrongKey(sector: 5))
        #expect(await write(ChipSector(sector: 5, words: "Bo", key: .kept(Self.kept, name: "Doors"))) == .wrongKey(sector: 5))
        // On a new card, the second key can be read by anyone, so it opens nothing. It's the right one here once it's a secret.
        #expect(await write(ChipSector(sector: 5, words: "Bo", key: .kept(Self.kept, name: "Doors"), isKeyB: true)) == .wrongKey(sector: 5))
        #expect(await write(ChipSector(sector: 6, words: "Bo", isKeyB: true)) == .wrongKey(sector: 6))
        #expect(await card.memory == before)
        await card.put(Self.doorAccess, at: ClassicSectors.keyBlock(of: 5) * 16 + 6)
        #expect(await write(ChipSector(sector: 5, words: "Bo", key: .kept(Self.kept, name: "Doors"), isKeyB: true)) == nil)
        #expect(await card.contents(ofSector: 5)?.prefix(3) == Data("Bo\0".utf8))
    }

    /// The first key reads what the second writes.
    @Test func aKeyThatOnlyReadsIsWrong() async throws {
        for sector in [6, 33] {
            let card = card(.classic4K)
            await card.setKeys(S.firstKey, S.secondKey, inSector: sector)
            await card.put(Self.doorAccess, at: ClassicSectors.keyBlock(of: sector) * 16 + 6)
            let before = await card.memory, kept = ChipSector.Key.kept(Self.kept, name: "Doors")
            #expect(await S.error { try await ChipSession(card).write(ChipRecipe(sectors: [ChipSector(sector: sector, words: "7", key: kept)])) { _ in S.firstKey } } == .wrongKey(sector: sector))
            #expect(await card.memory == before)
            try await ChipSession(card).write(ChipRecipe(sectors: [ChipSector(sector: sector, words: "7", key: kept, isKeyB: true)])) { _ in S.secondKey }
            #expect(await card.contents(ofSector: sector)?.first == UInt8(ascii: "7"))
        }
    }

    @Test func whatKeysMayDoIsRead() throws {
        let new = try #require(SectorAccess([0xFF, 0x07, 0x80])), doors = try #require(SectorAccess(Self.doorAccess)), locked = try #require(SectorAccess([0x8F, 0x07, 0x87]))
        for block in 0..<3 {
            #expect(new.writers(ofBlock: block, in: 1) == .either && doors.writers(ofBlock: block, in: 1) == .secondKey && locked.writers(ofBlock: block, in: 1) == .nobody)
        }
        #expect(new.writers(ofBlock: 14, in: 32) == .either && new.writers(ofBlock: 15, in: 32) == .nobody && new.writers(ofBlock: 3, in: 1) == .nobody)
        // Bits that don't match their copy, and too few.
        #expect(SectorAccess([0xFF, 0x07, 0x81]) == nil && SectorAccess([0, 0, 0]) == nil && SectorAccess([0xFF, 0x07]) == nil)
        // Of all the ways there are, none with one bit changed is one.
        for bits in 0..<4_096 {
            let first = bits >> 8, second = bits >> 4 & 0xF, third = bits & 0xF
            let all = [(~second & 0xF) << 4 | ~first & 0xF, first << 4 | ~third & 0xF, third << 4 | second].map(UInt8.init)
            let isRead = SectorAccess(all) != nil, isStrict = (0..<24).allSatisfy { bit in
                var changed = all
                changed[bit / 8] ^= 1 << UInt8(bit % 8)
                return SectorAccess(changed) == nil
            }
            if !isRead || !isStrict { Issue.record("\(bits)") }
        }
    }

    // MARK: Locked

    @Test(arguments: ChipKind.writable.filter { $0 != .desfire }) func aLockedCardIsLeftAlone(_ kind: ChipKind) async throws {
        let card = card(kind), recipe = kind.sectorCount > 0 ? ChipRecipe(sectors: [ChipSector(words: "7")]) : S.links("example.org")
        await card.lock()
        let before = await card.memory, watched = WatchedChip(card)
        #expect(await S.error { try await ChipSession(watched).write(recipe, key: S.noKeys) } == .isLocked)
        #expect(await watched.writes.isEmpty)
        #expect(await card.memory == before)
        #expect(try await ChipSession(card).identify() == ChipReading(kind: kind, number: S.number(for: kind)))
    }

    /// Each way there is of locking part of a chip: a short message still goes before it, and a long one doesn't start.
    @Test func partOfAChipCanBeLocked() async throws {
        let ways: [(ChipKind, [UInt8], at: Int, room: Int)] = [
            // Its first pages, one of them, and the ones past 15, in twos and in sixteens.
            (.ntag213, [0x20], 10, 0), (.ntag213, [0x40], 10, 1), (.ntag213, [0x10], 11, 25), (.ntag213, [0x01], 160, 41), (.ntag213, [0x00, 0x08], 160, 129),
            (.ntag215, [0x02], 520, 110), (.ntag215, [0x80], 520, 492), (.ntag216, [0x00, 0x10], 904, 812), (.ntag216, [0x00, 0x20], 904, 868), (.ultralight, [0x80], 11, 42),
            // From a page on, it takes a password; or anyone may read it and nobody write it.
            (.ntag213, [8], 167, 9), (.ntag215, [0], 527, 0), (.ntag216, [100], 911, 380), (.ntag215, [0x0F], 15, 0), (.ntag215, [0xF0], 15, 0),
            // The bits that stop others from changing lock nothing themselves.
            (.ntag213, [0x07], 10, 137), (.ntag213, [0x08], 10, 137), (.ultralight, [0x08], 10, 0)
        ]
        for (kind, bytes, place, room) in ways {
            let card = card(kind)
            await card.put(bytes, at: place)
            #expect(try await ChipSession(card).identify().room == room, "\(kind.title), \(place)")
            let before = await card.memory, watched = WatchedChip(card)
            if room < kind.room { #expect(await S.error { try await ChipSession(watched).write(S.text(String(repeating: "x", count: kind.room - 10)), key: S.noKeys) } == .isLocked) }
            #expect(await watched.writes.isEmpty)
            #expect(await card.memory == before)
            guard room >= 9 else { continue }
            try await ChipSession(card).write(S.text(String(repeating: "x", count: min(room, 254) - 7)), key: S.noKeys)
            #expect(await card.messages?.count == 1)
            // One byte more needs what's locked.
            if room < kind.room { #expect(await S.error { try await ChipSession(card).write(S.text(String(repeating: "x", count: room - 6)), key: S.noKeys) } == .isLocked) }
        }
    }

    /// A password can keep a chip's settings, or its messages, from being read at all.
    @Test func aChipThatCantBeReadIsLeftAlone() async throws {
        for (kind, page) in [(ChipKind.ntag213, UInt8(40)), (.ntag215, 130), (.ntag216, 226), (.ntag213, 4), (.ntag216, 4)] {
            let card = card(kind), before = await card.memory, watched = WatchedChip(card) { $0[1] == 0xB0 && $0[3] >= page ? Data([0x63, 0x00]) : $1 }
            #expect(await S.error { try await ChipSession(watched).write(S.links("example.org"), key: S.noKeys) } == .isLocked)
            let reading = try await ChipSession(watched).identify()
            #expect(reading.room == 0 && reading.number == S.number)
            #expect(await card.memory == before)
        }
        // One that can't be read from the start still gives its number, and the reader's own answer when it's to be written.
        let card = card(.ntag213)
        await card.refuse(0xB0, with: 0x6300)
        #expect(try await ChipSession(card).identify() == ChipReading(kind: .ultralight, number: S.number))
        #expect(await S.error { try await ChipSession(card).write(S.links("example.org"), key: S.noKeys) } == .refused(0x6300))
    }

    /// Chips with something else in the place that says what they have room for, which can't be put right.
    @Test func aChipSetUpForSomethingElseIsLeftAlone() async throws {
        for settings: [UInt8] in [[1, 2, 3, 4], [0xE1, 0, 0, 0], [0xE1, 0x20, 0x12, 0], [0, 0, 0, 1]] {
            let card = card(.ntag213)
            await card.put(settings, at: 12)
            let before = await card.memory
            #expect(await S.error { try await ChipSession(card).write(S.links("example.org"), key: S.noKeys) } == .isLocked)
            #expect(try await ChipSession(card).identify().room == 0)
            #expect(await card.memory == before)
        }
        // One that says it has room for nothing, or for more than there is.
        let card = card(.ntag213)
        await card.put([0xE1, 0x10, 0, 0], at: 12)
        #expect(await S.error { try await ChipSession(card).write(S.links("example.org"), key: S.noKeys) } == .tooLong(count: 16, most: 0))
        await card.put([0xE1, 0x10, 0xFF, 0], at: 12)
        #expect(await S.error { try await ChipSession(card).write(S.links("example.org"), key: S.noKeys) } == .wrongKind(.other(nil)))
        #expect(try await ChipSession(card).identify() == ChipReading(kind: .other(nil), number: S.number))
        await card.put([0xE1, 0x10, 0x3E, 0], at: 12)
        #expect(await S.error { try await ChipSession(card).write(S.links("example.org"), key: S.noKeys) } == .isLocked)
    }

    /// A small Ultralight can't say that it takes a password. It's found as the first page is refused, twice.
    @Test func aRefusedPageMeansItsLocked() async throws {
        let card = SimulatedChip(.ultralight, chip: .ultralightSmall, number: S.number)
        try await ChipSession(card).write(S.links("example.org"), key: S.noKeys)
        await card.refuse(0xD6, with: 0x6300)
        #expect(await S.error { try await ChipSession(card).write(S.links("example.org/2"), key: S.noKeys) } == .isLocked)
        #expect(S.words(await card.messages) == ["link https://example.org"])
        // A reader that doesn't know how to write is another matter.
        await card.refuse(0xD6, with: 0x6D00)
        #expect(await S.error { try await ChipSession(card).write(S.links("example.org/2"), key: S.noKeys) } == .refused(0x6D00))
    }

    // MARK: Readers

    @Test func readersThatRefuseSaySo() async throws {
        for (kind, command) in [(ChipKind.ntag213, UInt8(0xB0)), (.classic1K, 0x82), (.classic1K, 0x86), (.classic1K, 0xD6)] {
            let card = card(kind), before = await card.memory
            await card.refuse(command)
            let recipe = kind.sectorCount > 0 ? ChipRecipe(sectors: [ChipSector(words: "7")]) : S.links("example.org")
            #expect(await S.error { try await ChipSession(card).write(recipe, key: S.noKeys) } == .refused(0x6A81))
            #expect(try await ChipSession(card).identify().number == S.number(for: kind))
            #expect(await card.memory == before)
        }
    }

    /// Some give a page at a time, and refuse to give four or say how many they'd give.
    @Test func readersThatGiveOnePageAtATimeWork() async throws {
        let refusals: [@Sendable ([UInt8], Data) -> Data] = [
            { $0[1] == 0xB0 && $0[4] != 4 ? Data([0x67, 0x00]) : $1 }, { $0[1] == 0xB0 && $0[4] != 4 ? Data([0x6C, 0x04]) : $1 },
            { $0[1] == 0xB0 ? $1.prefix(4) + Data([0x90, 0x00]) : $1 }, { $0[1] == 0xB0 ? $1.prefix(4) + Data([0x62, 0x82]) : $1 }
        ]
        for refusal in refusals {
            let card = card(.ntag215), watched = WatchedChip(card, changing: refusal)
            #expect(try await ChipSession(watched).identify() == ChipReading(kind: .ntag215, number: S.number, room: 492))
            try await ChipSession(watched).write(S.links("example.org/staff"), key: S.noKeys)
            #expect(S.words(await card.messages) == ["link https://example.org/staff"])
        }
    }

    @Test func whatDoesntReadBackIsFound() async throws {
        for (kind, recipe) in [(ChipKind.ntag213, S.links("example.org")), (.ultralight, S.links("example.org")), (.classic1K, ChipRecipe(sectors: [ChipSector(words: "Ana Silva")]))] {
            // It says it's written, and it isn't.
            let card = card(kind)
            await card.refuse(0xD6, with: 0x9000)
            #expect(await S.error { try await ChipSession(card).write(recipe, key: S.noKeys) } == .notKept)
        }
        // A page of the message that didn't take: its length never goes on.
        let card = card(.ntag213), watched = WatchedChip(card) { $0[1] == 0xB0 && $0[3] == 8 ? Data($1.map { $0 | 0x20 }.prefix(16)) + $1.suffix(2) : $1 }
        #expect(await S.error { try await ChipSession(watched).write(S.links("example.org/A"), key: S.noKeys) } == .notKept)
        #expect(await card.messages == nil)
    }

    // MARK: Anything at all

    private static let greetings = [ChipGreeting.bytes(named: 1), ChipGreeting.bytes(named: 2), ChipGreeting.bytes(named: 3), ChipGreeting.bytes(named: 0x3A), Data(), Data(repeating: 0xFF, count: 300)]

    /// Whatever a card answers, it ends, soon, with an answer or one of its own errors.
    @Test(arguments: 0..<8) func hostileAnswersAreSafe(_ seed: Int) async throws {
        var random = SeededRandom(UInt64(seed) + 4_000)
        let recipes = [S.links("example.org"), S.text(String(repeating: "x", count: 800)), ChipRecipe(sectors: [ChipSector(words: "7"), ChipSector(sector: 39, words: "8")])]
        for _ in 0..<150 {
            let start = random.next(), goodness = [0, 50, 90, 98, 100].randomElement(using: &random)!
            let settings: [UInt8] = [[0xE1, 0x10, 0x6D, 0], [0xE1, 0x10, 0x12, 0], [0, 0, 0, 0], [0xE1, 0x1F, 0xFF, 0]].randomElement(using: &random)!
            let isPlausible = Bool.random(using: &random)
            let chip = HostileChip(Self.greetings.randomElement(using: &random)!) { command, count in
                var random = SeededRandom(start &+ UInt64(count))
                func bytes(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8.random(in: 0...255, using: &random) } }
                if isPlausible, command[1] == 0xB0 { return (command[3] == 0 ? [UInt8](repeating: 0, count: 12) + settings : bytes(16)) + [0x90, 0x00] }
                let isGood = Int.random(in: 0..<100, using: &random) < goodness
                let answer = bytes([0, 1, 2, 4, 7, 8, 16, 17, 100, 256, 300, 5_000].randomElement(using: &random)!)
                return isGood ? answer + [0x90, 0x00] : [answer, [0x6C, answer.first ?? 0], [0x67, 0], [0x62, 0x82], [0x63, 0]].randomElement(using: &random)!
            }
            let session = ChipSession(chip)
            if let reading = try? await session.identify() { #expect(reading.room <= 868 && [nil, 4, 7, 8, 10].contains(reading.number?.count)) }
            for recipe in recipes {
                do { try await session.write(recipe, key: S.noKeys) } catch { #expect(error is ChipError) }
            }
            #expect(await chip.count < 4_000)
        }
    }

    // MARK: Speed

    @Test func theSessionItselfTakesNoTime() async throws {
        let recipe = S.text(String(repeating: "x", count: 850))
        let seconds = try WorkTimer.seconds { _ = try ChipPlan(recipe, key: S.noKeys) }
        #expect(seconds < 0.05)
        let card = card(.ntag216)
        try await ChipSession(card).write(recipe, key: S.noKeys)
        // Each command takes a real card some 10 to 20 thousandths of a second: under 7 seconds for the longest message there is.
        #expect(await card.commandCount < 350)
    }
}
