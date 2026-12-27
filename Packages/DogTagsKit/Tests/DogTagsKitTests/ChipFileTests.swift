import Foundation
import Testing
@testable import DogTagsKit

/// Writing files to MIFARE DESFire cards, against simulated ones.
@Suite struct ChipFileTests {
    typealias S = ChipSamples
    typealias Card = SimulatedDESFire

    // MARK: What the tests share

    private static let master = UUID(), writer = UUID(), reader = UUID(), another = UUID()
    /// Invented keys.
    private static let kept: [UUID: Data] = [master: Data(0x10...0x1F), writer: Data(0x20...0x2F), reader: Data(0x30...0x3F), another: Data(0x40...0x4F)]
    private static let key: @Sendable (UUID) -> Data? = { kept[$0] }
    private static func choice(_ id: UUID) -> ChipFile.Key { .kept(id, name: "Doors") }
    private static let here = 0xF51800

    private static func file(_ words: String, _ number: Int = 1, in application: Int = here, master: UUID = master, writer: UUID = writer, reader: UUID? = reader, hasOwnKeys: Bool = false) -> ChipFile {
        ChipFile(application: application, file: number, words: words, masterKey: choice(master), writeKey: choice(writer), readKey: reader.map(choice), hasOwnKeys: hasOwnKeys)
    }

    private static func recipe(_ files: ChipFile...) -> ChipRecipe { ChipRecipe(files: files) }

    /// What a door reads: the words before the first zero, with nothing but zeros after them.
    private func words(on card: SimulatedChip, file: Int = 1, in application: Int = here, with key: Data? = kept[reader]) async -> String? {
        guard let bytes = await card.desfire?.contents(ofFile: file, in: application, with: key) else { return nil }
        let words = bytes.prefix { $0 != 0 }
        return bytes.dropFirst(words.count).allSatisfy { $0 == 0 } ? String(bytes: words, encoding: .utf8) : "?"
    }

    private func write(_ recipe: ChipRecipe, to channel: any ChipChannel) async -> ChipError? { await S.error { try await ChipSession(channel).write(recipe, key: Self.key) } }

    /// An application somebody's door system made, with its own ways: keys in other places, of no version, and a file that's longer.
    private static func doors(settings: UInt8 = 0x0F, version: UInt8 = 0, file: Card.File = .init(read: 3, write: 4, bytes: Data("0000417".utf8) + Data(count: 57))) -> Card.Application {
        let keys = [master, another, another, reader, writer].map { Card.Key(kept[$0]!, version: version) }
        return Card.Application(settings: settings, keys: keys, files: [1: file])
    }

    private func card(_ generation: Card.Generation = .ev2, _ change: (inout Card) -> Void = { _ in }) -> SimulatedChip {
        var card = Card(generation, number: S.number)
        change(&card)
        return SimulatedChip(card)
    }

    /// Everything DogTags may ever say to a card. What isn't here changes the card itself, or takes an application away.
    private static let allowed: Set<UInt8> = [0x60, 0xAF, 0x5A, 0xAA, 0x45, 0x64, 0x6E, 0x6A, 0x6F, 0xF5, 0xCA, 0xCD, 0xDF, 0xC4, 0xBD, 0x3D]
    private static let changing: Set<UInt8> = [0xCA, 0xCD, 0xDF, 0xC4, 0x3D]

    // MARK: Knowing a card

    @Test func generationsAreToldApart() async throws {
        for (generation, kind) in [(Card.Generation.first, ChipKind.other("MIFARE DESFire without AES")), (.ev1, .desfire), (.ev2, .desfire), (.ev3, .desfire)] {
            let card = card(generation), before = await card.memory
            #expect(try await ChipSession(card).identify() == ChipReading(kind: kind, number: S.number))
            #expect(await card.memory == before)
            if kind != .desfire { #expect(await write(Self.recipe(Self.file("7")), to: card) == .needsDESFire(kind)) }
        }
        let others: [(UInt8, UInt8, ChipKind)] = [
            (2, 0x11, .other("MIFARE Plus")), (2, 0x22, .other("MIFARE Plus")), (0x82, 0x11, .other("MIFARE Plus")), (8, 0x30, .other("MIFARE DESFire Light")), (4, 0x30, .other("NTAG")),
            (1, 0xA0, .other("MIFARE DUOX")), (1, 0x22, .desfire), (1, 0x42, .desfire), (0x81, 0x43, .desfire), (1, 0x44, .other("MIFARE DESFire")), (0x91, 0x62, .other("MIFARE DESFire")), (9, 9, .other(nil))
        ]
        for (type, major, kind) in others {
            let card = card { $0.version[0][1] = type; $0.version[0][3] = major }
            #expect(try await ChipSession(card).identify().kind == kind, "\(type) \(major)")
        }
        // One that gives another number each time has none, and one that says too little is anything.
        #expect(try await ChipSession(SimulatedChip(Card(number: S.number, givesRandomNumbers: true))).identify() == ChipReading(kind: .desfire, number: nil))
        #expect(try await ChipSession(card { $0.version = [[4, 1, 1, 1]] }).identify().kind == .other(nil))
        // As some readers say it.
        #expect(ChipGreeting(ChipGreeting.bytes(named: 0xFF20)) == .program && ChipGreeting(Data([0x3B, 0x86, 0x80, 0x01, 6, 0x75, 0x77, 0x81, 2, 0x80, 0])) == .program)
    }

    // MARK: A new card

    @Test(arguments: [Card.Generation.ev1, .ev2, .ev3]) func aNewCardIsSetUpAndWritten(_ generation: Card.Generation) async throws {
        for checksOwnKeyChange in [false, true] {
            let card = card(generation) { $0.checksOwnKeyChange = checksOwnKeyChange }
            #expect(await write(Self.recipe(Self.file("Ana Silva, 000123")), to: card) == nil)
            let after = try #require(await card.desfire), application = try #require(after.applications[Self.here])
            // Its own key alone changes it, anybody may ask what's in it, and nothing's closed for good.
            #expect(application.settings == 0x0B && application.cipher == 0x80 && application.keys.map(\.bytes) == [Self.master, Self.writer, Self.reader].map { Self.kept[$0]! })
            #expect(application.keys.allSatisfy { $0.version == 1 } && after.applications.count == 1)
            #expect(application.files == [1: .init(read: 2, write: 1, bytes: Data("Ana Silva, 000123".utf8) + Data(count: 15))])
            #expect(await words(on: card) == "Ana Silva, 000123")
            #expect(await words(on: card, with: Self.kept[Self.writer]) == nil)
            // The card itself is as it was.
            #expect(after.settings == 0x0F && after.ownKey == nil && after.refusedKeys == 0 && Set(after.log.map { $0[0] }).isSubset(of: Self.allowed))
        }
    }

    @Test func filesForAnybodyAreReadWithoutAKey() async throws {
        let card = card()
        #expect(await write(Self.recipe(Self.file("Gate 7", reader: nil)), to: card) == nil)
        #expect(await words(on: card, with: nil) == "Gate 7")
        #expect(await card.desfire?.applications[Self.here]?.keys.count == 2)
        #expect(await write(Self.recipe(Self.file("Gate 8", reader: nil)), to: card) == nil)
        #expect(await words(on: card, with: nil) == "Gate 8")
        // Doors that find it with a key would be shut out, and the other way round it would be open to all.
        #expect(await write(Self.recipe(Self.file("Gate 9")), to: card) == .otherFile(application: Self.here, file: 1))
        #expect(await words(on: card, with: nil) == "Gate 8")
    }

    /// Several applications and files, long and short, and one with nothing for this person.
    @Test func filesGoWhereTheyShould() async throws {
        let long = String(repeating: "Ana Silva ", count: 60)
        let recipe = Self.recipe(Self.file("1", 0), Self.file(long, 31), Self.file("", 7, writer: Self.another), Self.file("José", 2, in: 1, reader: nil), Self.file("x", 3, in: 0xFF_FFFF, writer: Self.master, reader: Self.master))
        let card = card()
        #expect(await write(recipe, to: card) == nil)
        for file in recipe.files where !file.words.isEmpty {
            let key: Data? = switch file.readKey {
            case let .kept(id, _): Self.kept[id]
            default: nil
            }
            #expect(await words(on: card, file: file.file, in: file.application, with: key) == file.words)
        }
        let applications = try #require(await card.desfire).applications
        #expect(applications.mapValues { $0.files.keys.sorted() } == [Self.here: [0, 31], 1: [2], 0xFF_FFFF: [3]])
        // The key of the one with nothing in it is there, for when there is.
        #expect(applications[Self.here]?.keys.map(\.bytes) == [Self.master, Self.writer, Self.reader, Self.another].map { Self.kept[$0]! } && applications[0xFF_FFFF]?.keys.count == 1)
        #expect(recipe.applications.map { $0.keys.count } == [4, 2, 1])
        #expect(recipe.applications[0].number(of: Self.choice(Self.reader)) == 2 && recipe.applications[0].number(of: .kept(Self.another, name: "Another name")) == 3 && recipe.applications[1].number(of: Self.choice(Self.reader)) == nil)
        var later = recipe
        later.files[2].words = "Team 7"
        #expect(await write(later, to: card) == nil)
        #expect(await words(on: card, file: 7) == "Team 7")
    }

    /// Signed in to, a real card can break when it's asked for another part of an answer, so each command and its answer is one.
    @Test func noMoreIsAskedForWhileSignedIn() async throws {
        let watched = WatchedChip(card(.ev1)), long = String(repeating: "Ana Silva ", count: 60)
        for words in [long, "Bo", long + long] { #expect(await write(Self.recipe(Self.file(words), Self.file("7", 2, in: 9)), to: watched) == nil) }
        var signedIn = false, isFirst = false
        for command in await watched.commands where command[0] == 0x90 {
            if command[1] == 0xAF, isFirst { signedIn = true } else { #expect(command[1] != 0xAF || !signedIn) }
            isFirst = command[1] == 0xAA
            if [0x5A, 0xAA].contains(command[1]) { signedIn = false }
            #expect(command.count <= 60)
        }
        #expect(await watched.card.desfire?.isBroken == false)
    }

    // MARK: A card that was written before

    @Test func anotherPersonsWordsAreWrittenOver() async throws {
        let card = card(), theirs = String(repeating: "José ", count: 30), room = 4_096
        #expect(await write(Self.recipe(Self.file(theirs)), to: card) == nil)
        let first = try #require(await card.desfire)
        for words in ["Bo", String(repeating: "x", count: 150), "José Costa, equipe 7, porta 12", "7", theirs] {
            #expect(await write(Self.recipe(Self.file(words)), to: card) == nil)
            #expect(await self.words(on: card) == words)
        }
        // Only what's in it was touched: nothing was made, and no key was changed.
        let after = try #require(await card.desfire)
        #expect(after.room == first.room && after.applications == first.applications && first.room == room - 32 - 192)
        #expect(!after.log.dropFirst(first.log.count).contains { [0xCA, 0xCD, 0xDF, 0xC4].contains($0[0]) })
        // One that's too short is made again.
        #expect(await write(Self.recipe(Self.file(theirs + theirs)), to: card) == nil)
        let made = try #require(await card.desfire)
        #expect(await words(on: card) == theirs + theirs)
        #expect(made.applications[Self.here]?.files[1]?.bytes.count == 384 && made.room == after.room - 384 && made.applications[Self.here]?.keys == after.applications[Self.here]?.keys)
    }

    /// Another file can be added later, with the keys the application has. Its keys can't be more than it was made with.
    /// What's asked before a card's written, as an error that leaves the card as it was.
    private struct Told: Error, Equatable { var words: [UUID: Data] }

    @Test func whatIsThereIsToldBeforeAnythingIsWritten() async throws {
        func told(_ recipe: ChipRecipe, _ card: SimulatedChip) async -> Told? {
            do { try await ChipSession(card).write(recipe, key: Self.key) { throw Told(words: $0) } } catch { return error as? Told }
            return nil
        }
        // One that gives another number each time can be known by nothing else.
        let card = SimulatedChip(Card(number: S.number, givesRandomNumbers: true)), ana = Self.recipe(Self.file("E-001"), Self.file("Ana Silva", 2, reader: nil))
        var before = await card.memory
        #expect(await told(ana, card) == Told(words: [:]))
        #expect(await card.memory == before)
        try await ChipSession(card).write(ana, key: Self.key)
        before = await card.memory
        let bo = Self.recipe(Self.file("E-002, and more"), Self.file("Bo Chen", 2, reader: nil), Self.file("New", 3)), ids = bo.files.map(\.id)
        #expect(await told(bo, card) == Told(words: [ids[0]: Data("E-001".utf8), ids[1]: Data("Ana Silva".utf8)]))
        #expect(await card.memory == before)
        // Asked and let go on, it's written as ever.
        try await ChipSession(card).write(bo, key: Self.key) { _ in }
        #expect(await words(on: card) == "E-002, and more")
        // What isn't words is told as it is, and what goes on to the end whole.
        let odd = self.card { $0.applications[Self.here] = Self.doors(file: .init(read: 3, write: 4, bytes: Data([0xFF, 0xFE, 0, 7]) + Data(count: 28))) }
        let full = self.card { $0.applications[Self.here] = Self.doors(file: .init(read: 3, write: 4, bytes: Data(repeating: 0x41, count: 32))) }
        let recipe = Self.recipe(Self.file("7"))
        #expect(await told(recipe, odd) == Told(words: [recipe.files[0].id: Data([0xFF, 0xFE])]))
        #expect(await told(recipe, full) == Told(words: [recipe.files[0].id: Data(repeating: 0x41, count: 32)]))
        // A card that's refused isn't asked about.
        let stranger = self.card { $0.applications[Self.here] = Self.doors(file: .init(read: 1, write: 1, bytes: Data(count: 32))) }
        #expect(await told(recipe, stranger) == nil)
    }

    @Test func filesAreAddedLater() async throws {
        let card = card(), first = Self.file("Ana")
        #expect(await write(Self.recipe(first), to: card) == nil)
        #expect(await write(Self.recipe(first, Self.file("7", 2, reader: nil)), to: card) == nil)
        #expect(await words(on: card, file: 2, with: nil) == "7")
        let before = await card.memory
        #expect(await write(Self.recipe(first, Self.file("7", 3, writer: Self.another)), to: card) == .otherApplication(Self.here))
        #expect(await card.memory == before)
    }

    /// A file that's too short is taken away before a longer one is made, so there has to be room for that one first, whatever a card takes for it.
    @Test func aShortFileIsKeptWhenThereMayBeNoRoom() async throws {
        let longer = Self.recipe(Self.file(String(repeating: "7", count: 40)))
        for (room, unknown, expected) in [(64, false, .noRoom(needed: 96, left: 64)), (95, false, .noRoom(needed: 96, left: 95)), (4_000, true, .fileTooLong(file: 1, count: 40, most: 32)), (96, false, nil)] as [(Int, Bool, ChipError?)] {
            let card = card { $0.fileSettingsSize = 32 }
            #expect(await write(Self.recipe(Self.file("Ana")), to: card) == nil)
            await card.changeDESFire {
                $0.room = room
                if unknown { $0.answers = [0x6E: 0x1C] }
            }
            let before = await card.memory
            #expect(await write(longer, to: card) == expected)
            #expect(await words(on: card) == (expected == nil ? longer.files[0].words : "Ana"))
            if expected != nil { #expect(await card.memory == before) }
        }
    }

    @Test func doorSystemsOwnApplicationsAreWrittenTo() async throws {
        for version: UInt8 in [0, 7] {
            let card = card { $0.applications[Self.here] = Self.doors(version: version) }
            #expect(await write(Self.recipe(Self.file("0000512")), to: card) == nil)
            #expect(await words(on: card) == "0000512")
            #expect(await card.desfire?.applications[Self.here]?.keys == Self.doors(version: version).keys)
            #expect(await card.desfire?.refusedKeys == 0)
            // The numbers of its keys aren't the badge's, so a longer file isn't made in its place.
            #expect(await write(Self.recipe(Self.file(String(repeating: "7", count: 65))), to: card) == .fileTooLong(file: 1, count: 65, most: 64))
        }
        // The right to both reading and writing does for either.
        let both = card { $0.applications[Self.here] = Self.doors(file: .init(read: 3, write: 15, readAndWrite: 4, bytes: Data(count: 32))) }
        #expect(await write(Self.recipe(Self.file("0000512")), to: both) == nil)
        #expect(await words(on: both) == "0000512")
        // What isn't words after them is another's.
        let mixed = card { $0.applications[Self.here] = Self.doors(file: .init(read: 3, write: 4, bytes: Data("0000417".utf8) + Data([0, 9]) + Data(repeating: 0xEE, count: 40))) }
        #expect(await write(Self.recipe(Self.file("7")), to: mixed) == nil)
        #expect(await mixed.desfire?.contents(ofFile: 1, in: Self.here, with: Self.kept[Self.reader]) == Data("7".utf8) + Data(count: 15) + Data(repeating: 0xEE, count: 33))
    }

    /// A file is only made again when it's just as DogTags makes them: another's would lose the rights it had, for good.
    @Test func anothersShortFileIsntMadeAgain() async throws {
        let keys: [Card.Key] = [Self.master, Self.writer, Self.reader, Self.another].map { .init(Self.kept[$0]!) }, old = Data("0000417".utf8) + Data(count: 25)
        let theirs: [(String, UInt8, UInt8, Card.File)] = [
            ("a key that does both", 0x0B, 0x80, .init(read: 2, write: 1, readAndWrite: 3, bytes: old)), ("another key that changes its rights", 0x0B, 0x80, .init(read: 2, write: 1, change: 3, bytes: old)),
            ("rights that never change", 0x0B, 0x80, .init(read: 2, write: 1, change: 15, bytes: old)), ("an application of other settings", 0x09 | 0x02 | 0x04, 0x80, .init(read: 2, write: 1, bytes: old)),
            ("files that have names too", 0x0B, 0xA0, .init(read: 2, write: 1, bytes: old))
        ]
        for (name, settings, cipher, file) in theirs {
            let card = card { $0.applications[Self.here] = .init(settings: settings, cipher: cipher, keys: keys, files: [1: file]) }, before = await card.memory
            #expect(await write(Self.recipe(Self.file(String(repeating: "7", count: 40))), to: card) == .fileTooLong(file: 1, count: 40, most: 32), "\(name)")
            #expect(await card.memory == before, "\(name)")
            // What fits is written, and the file stays as it was.
            #expect(await write(Self.recipe(Self.file("0000512")), to: card) == nil, "\(name)")
            #expect(await words(on: card) == "0000512", "\(name)")
        }
    }

    /// An application somebody else made, with nothing in it yet and keys that say they're new and aren't: the badge's own are tried too.
    @Test func anEmptyApplicationWithTheRightKeysIsFilled() async throws {
        let keys: [Card.Key] = [Self.master, Self.writer, Self.reader].map { .init(Self.kept[$0]!, version: 0) }
        let card = card(.ev3) { $0.applications[Self.here] = .init(keys: keys) }
        #expect(await write(Self.recipe(Self.file("0000512")), to: card) == nil)
        #expect(await words(on: card) == "0000512")
        #expect(await card.desfire?.applications[Self.here]?.keys == keys)
    }

    /// Keys of a door system's that say they're new and aren't: the card says so, and nothing's changed.
    @Test func keysThatOnlySayTheyreNewStay() async throws {
        for key in [Self.writer, Self.another] {
            let card = card {
                $0.applications[Self.here] = .init(settings: 0x0B, keys: [.init(Self.kept[Self.master]!, version: 0), .init(Self.kept[key]!, version: 0), .init(Self.kept[Self.reader]!, version: 0)],
                                                   files: [9: .init(read: 2, write: 1, bytes: Data(count: 32))])
            }
            let keys = await card.desfire?.applications[Self.here]?.keys
            #expect(await write(Self.recipe(Self.file("7")), to: card) == (key == Self.writer ? nil : .wrongFileKey(application: Self.here, .write)))
            #expect(await card.desfire?.applications[Self.here]?.keys == keys)
            #expect(await card.desfire?.applications[Self.here]?.files.keys.sorted() == (key == Self.writer ? [1, 9] : [9]))
        }
    }

    // MARK: Taken away

    /// Taken away after each command in turn, put back and written again: it always ends just as one that stayed does.
    @Test(arguments: [false, true]) func aCardTakenAwayIsFinishedLater(_ hasOwnKeys: Bool) async throws {
        func file(_ words: String, _ number: Int, in application: Int = Self.here, reader: UUID? = Self.reader) -> ChipFile { Self.file(words, number, in: application, reader: reader, hasOwnKeys: hasOwnKeys) }
        let old = Self.recipe(file("José Costa, José Costa, José Costa, José Costa e José Costa, équipe José", 1))
        let new = Self.recipe(file("Ana Silva", 1), file("", 2), file(String(repeating: "7", count: 80), 4, reader: nil), file("Gate 7", 1, in: 2))
        let longer = Self.recipe(file(String(repeating: "Ana Silva ", count: 12), 1))
        for (start, recipe) in [(nil, new), (nil, old), (old, Self.recipe(file("Bo", 1))), (old, longer), (new, longer)] as [(ChipRecipe?, ChipRecipe)] {
            func fresh() async throws -> SimulatedChip {
                let card = card(.ev3)
                if let start { try #require(await write(start, to: card) == nil) }
                return card
            }
            let whole = try await fresh(), first = await whole.commandCount
            try #require(await write(recipe, to: whole) == nil)
            let count = await whole.commandCount - first, expected = await whole.desfire?.applications, room = await whole.desfire?.room
            #expect(count > 15 && count < 200)
            for commands in 0..<count {
                let card = try await fresh()
                await card.takeAway(after: commands)
                #expect(await write(recipe, to: card) == .cardGone)
                await card.putBack()
                #expect(await write(recipe, to: card) == nil, "\(commands)")
                let after = try #require(await card.desfire)
                #expect(after.applications == expected && after.room == room && after.refusedKeys == 0 && after.settings == 0x0F, "\(commands)")
            }
        }
    }

    /// Taken away and then written for somebody else, it has nothing of the one before.
    @Test func nothingIsLeftOfWhoeverWasFirst() async throws {
        let theirs = Self.recipe(Self.file(String(repeating: "Zoë é ", count: 20))), next = Self.recipe(Self.file("Ana Silva, 000123, Ana Silva, 000123")), last = Self.recipe(Self.file("Bo"))
        for commands in 0..<100 {
            let card = card()
            try #require(await write(theirs, to: card) == nil)
            await card.takeAway(after: commands)
            let error = await write(next, to: card)
            await card.putBack()
            #expect(await write(last, to: card) == nil)
            #expect(await words(on: card) == "Bo", "\(commands)")
            if error == nil { return #expect(commands > 20) }
        }
        Issue.record("It never ended.")
    }

    /// The same for a sector, when it's taken away in the middle of a letter.
    @Test func halfALetterInASectorIsStillWords() async throws {
        let theirs = ChipRecipe(sectors: [ChipSector(sector: 2, words: "x" + String(repeating: "é", count: 23))]), last = ChipRecipe(sectors: [ChipSector(sector: 2, words: "Bo")])
        for commands in 0..<14 {
            let card = SimulatedChip(.classic1K, number: S.shortNumber)
            try await ChipSession(card).write(theirs, key: S.noKeys)
            await card.takeAway(after: commands)
            _ = await write(last, to: card)
            await card.putBack()
            try await ChipSession(card).write(last, key: S.noKeys)
            #expect(await card.contents(ofSector: 2) == Data("Bo".utf8) + Data(count: 46), "\(commands)")
        }
        for (bytes, isText) in [([0x41, 0xC3], true), ([0x41, 0xF0, 0x9F, 0x98], true), ([], true), ([0xFF, 0x41, 0x41, 0x41], false), ([0x41, 0xFE, 0xFE, 0xFE, 0xFE], false)] as [([UInt8], Bool)] {
            #expect(ChipSession.areWords(bytes[...]) == isText)
        }
    }

    // MARK: Found before anything's written

    @Test func whatsWrongWithARecipeIsFoundFirst() async throws {
        let long = String(repeating: "x", count: 8_161), id = UUID()
        func keyless(_ change: (inout ChipFile) -> Void) -> ChipRecipe {
            var file = Self.file("7")
            change(&file)
            return Self.recipe(file)
        }
        var mixed = Self.recipe(Self.file("7")), sectors = mixed
        mixed.messages = [ChipMessage(words: "example.org")]
        sectors.sectors = [ChipSector(words: "7")]
        let many = ChipRecipe(files: (0..<14).map { Self.file("7", $0, writer: UUID(), reader: nil) })
        let wrong: [(ChipRecipe, ChipError)] = [
            (Self.recipe(Self.file("7", in: 0)), .badFile(application: 0, file: 1)), (Self.recipe(Self.file("7", in: 0x100_0000)), .badFile(application: 0x100_0000, file: 1)),
            (Self.recipe(Self.file("7", 32)), .badFile(application: Self.here, file: 32)), (Self.recipe(Self.file("7", -1, in: .min)), .badFile(application: .min, file: -1)),
            (Self.recipe(Self.file("7"), Self.file("8")), .filesOverlap(application: Self.here, file: 1)), (Self.recipe(Self.file(long)), .fileTooLong(file: 1, count: 8_161, most: 8_160)),
            (keyless { $0.masterKey = .factory }, .needsKey(application: Self.here)), (keyless { $0.writeKey = .factory }, .needsKey(application: Self.here)), (keyless { $0.readKey = .factory }, .needsKey(application: Self.here)),
            (Self.recipe(Self.file("7"), Self.file("8", 2, master: Self.another)), .keysDiffer(application: Self.here)), (Self.recipe(Self.file("7"), Self.file("8", 2, hasOwnKeys: true)), .keysDiffer(application: Self.here)),
            (many, .tooManyKeys(application: Self.here)), (mixed, .filesAndOthers), (sectors, .filesAndOthers), (Self.recipe(Self.file("7", writer: id)), .missingKey("Doors"))
        ]
        for (recipe, expected) in wrong {
            let watched = WatchedChip(card())
            #expect(await write(recipe, to: watched) == expected)
            #expect(await watched.commands.isEmpty)
            if case .missingKey = expected { #expect(recipe.kinds == [.desfire]) } else { #expect(recipe.problems == [expected] && recipe.kinds.isEmpty) }
        }
        // Keys that aren't ones for this, and the one everybody knows, typed in.
        for (bytes, expected) in [(Data(count: 6), ChipError.missingKey("Doors")), (Data(count: 17), .missingKey("Doors")), (Data(), .missingKey("Doors")), (Data(count: 16), .needsKey(application: Self.here))] {
            #expect(await S.error { try await ChipSession(card()).write(Self.recipe(Self.file("7"))) { $0 == Self.writer ? bytes : Self.kept[$0] } } == expected)
        }
        // With nothing in it, there's nothing wrong with it either.
        #expect(Self.recipe(Self.file("", 99, in: -5)).problems.isEmpty && ChipRecipe(files: [ChipFile()]).applications.isEmpty)
        let untouched = WatchedChip(card())
        #expect(await write(Self.recipe(Self.file("")), to: untouched) == nil)
        #expect(await untouched.commands.isEmpty)
    }

    @Test func otherCardsAreRefused() async throws {
        for kind in ChipKind.writable + [.other(nil)] where kind != .desfire {
            let watched = WatchedChip(SimulatedChip(kind, number: S.number(for: kind)))
            #expect(await write(Self.recipe(Self.file("7")), to: watched) == .needsDESFire(kind))
            #expect(await watched.writes.isEmpty)
        }
        for recipe in [S.links("example.org"), ChipRecipe(sectors: [ChipSector(words: "7")])] { #expect(await write(recipe, to: card()) == .wrongKind(.desfire)) }
    }

    /// Every reason a card can have, each found with nothing on it changed.
    @Test func whatsWrongWithACardIsFoundFirst() async throws {
        let here = Self.here, other = Card.File(read: 3, write: 4, bytes: Data(count: 32)), good = Self.file("0000512")
        func with(_ change: (inout Card.File) -> Void) -> Card.Application {
            var file = other
            change(&file)
            return Self.doors(file: file)
        }
        let full = Dictionary(uniqueKeysWithValues: (1...28).map { ($0, Card.Application(keys: [.new])) })
        let wrong: [(String, ChipError, Card.Generation, (inout Card) -> Void)] = [
            ("closed", .isClosed, .ev2, { $0.settings = 0x0B }), ("closed, and its lists too", .isClosed, .ev2, { $0.settings = 0x08; $0.ownKey = .new }),
            ("too little room", .noRoom(needed: 32, left: 31), .ev2, { $0.room = 31 }), ("no place for it", .isFull, .ev1, { $0.applications = full }),
            ("another kind of keys", .otherApplication(here), .ev2, { $0.applications[here] = .init(cipher: 0, keys: [.new, .new, .new]) }),
            ("doesn't say how it is", .otherApplication(here), .ev2, { $0.applications[here] = Self.doors(settings: 0x0D) }),
            ("too few keys", .otherApplication(here), .ev2, { $0.applications[here] = .init(keys: [.new, .new]) }),
            ("not left by DogTags", .wrongFileKey(application: here, .master), .ev2, { $0.applications[here] = .init(keys: [.init(Data(count: 15) + [1], version: 0), .new, .new]) }),
            ("waits to be confirmed", .otherFile(application: here, file: 1), .ev2, { $0.applications[here] = with { $0.type = 1 } }),
            ("said in plain", .otherFile(application: here, file: 1), .ev2, { $0.applications[here] = with { $0.communication = 0 } }),
            ("anybody writes it", .otherFile(application: here, file: 1), .ev2, { $0.applications[here] = with { $0.write = 14 } }),
            ("anybody does both", .otherFile(application: here, file: 1), .ev2, { $0.applications[here] = with { $0.readAndWrite = 14 } }),
            ("nobody writes it", .otherFile(application: here, file: 1), .ev2, { $0.applications[here] = with { $0.write = 15 } }),
            ("anybody reads it", .otherFile(application: here, file: 1), .ev2, { $0.applications[here] = with { $0.read = 14 } }),
            ("too short, with something else in it", .fileTooLong(file: 1, count: 7, most: 4), .ev2, { $0.applications[here] = with { $0.bytes = Data([1, 0, 1, 0]) } })
        ]
        for (name, expected, generation, change) in wrong {
            let card = card(generation, change), before = await card.memory, theirs = Self.file("7", 1, in: 0x77)
            for recipe in [Self.recipe(good), Self.recipe(theirs, good)] where recipe.files.count == 1 || ![.noRoom(needed: 32, left: 31), .isFull].contains(expected) {
                #expect(await write(recipe, to: card) == expected, "\(name)")
                #expect(await card.memory == before, "\(name)")
            }
            #expect(await card.desfire?.log.contains { Self.changing.contains($0[0]) } == false, "\(name)")
        }
        // A card that's closed to new ones takes words in the ones it has.
        let closed = card { $0.settings = 0x08; $0.applications[here] = Self.doors() }
        #expect(await write(Self.recipe(good), to: closed) == nil)
        // What an application itself takes isn't known, so the card is the one to say. It can be finished when there's room after all.
        let tight = card { $0.applicationSize = 5_000 }, before = await tight.memory
        #expect(await write(Self.recipe(good), to: tight) == .isFull)
        #expect(await tight.memory == before)
        let tighter = card { $0.applicationSize = 80; $0.room = 100 }
        #expect(await write(Self.recipe(good), to: tighter) == .isFull)
        await tighter.changeDESFire { $0.room = 64 }
        #expect(await write(Self.recipe(good), to: tighter) == nil)
    }

    // MARK: Keys

    @Test func aWrongKeyIsTriedOnce() async throws {
        let good = Self.recipe(Self.file("Ana")), first = Self.file("7", 1, in: 5)
        for generation in [Card.Generation.ev1, .ev3] {
            for (use, file) in [(ChipFile.Use.write, Self.file("Bo", writer: Self.another)), (.read, Self.file("Bo", reader: Self.another)), (.master, Self.file("Bo", 2, master: Self.another)),
                                (.master, Self.file(String(repeating: "x", count: 40), master: Self.another)), (.write, Self.file("Bo", 2, writer: Self.another)), (.read, Self.file("Bo", 2, reader: Self.another))] {
                let card = card(generation)
                #expect(await write(good, to: card) == nil)
                let before = await card.memory
                #expect(await write(Self.recipe(first, file), to: card) == .wrongFileKey(application: Self.here, use), "\(use)")
                #expect(await card.memory == before)
                #expect(await card.desfire?.refusedKeys == 1)
                // It asks nothing more of the card once a key was refused.
                #expect(await card.desfire?.log.last?.first == 0xAF)
            }
        }
        // A closed key is a wrong one.
        let shut = card(.ev3)
        #expect(await write(good, to: shut) == nil)
        for _ in 0..<5 { _ = await write(Self.recipe(Self.file("Bo", writer: Self.another)), to: shut) }
        #expect(await write(good, to: shut) == .wrongFileKey(application: Self.here, .write))
        await shut.changeDESFire { $0.answers = [0xAA: 0xAD] }
        #expect(await write(good, to: shut) == .isWaiting)
    }

    @Test func eachCardCanHaveItsOwn() async throws {
        let recipe = Self.recipe(Self.file("Ana Silva", hasOwnKeys: true)), card = card(.ev1)
        #expect(await write(recipe, to: card) == nil)
        // As a door works them out: the number, and the application's as the card's told it.
        let bytes = [UInt8](S.number) + [0x00, 0x18, 0xF5]
        for (number, id) in [Self.master, Self.writer, Self.reader].enumerated() {
            let own = Data(try ChipCipher.ownKey(from: [UInt8](Self.kept[id]!), for: bytes))
            #expect(await card.desfire?.applications[Self.here]?.keys[number].bytes == own)
            if id == Self.reader { #expect(await words(on: card, with: own) == "Ana Silva") }
        }
        #expect(await words(on: card) == nil)
        #expect(await write(Self.recipe(Self.file("Bo", hasOwnKeys: true)), to: card) == nil)
        // One for all isn't this one's.
        #expect(await write(Self.recipe(Self.file("Bo")), to: card) == .wrongFileKey(application: Self.here, .read))
        #expect(await card.desfire?.refusedKeys == 1)
    }

    /// Cards that give another number each time take the same keys as every other, and none of their own: a door couldn't work them out.
    @Test func cardsThatHideTheirNumber() async throws {
        let shy = SimulatedChip(Card(number: S.number, givesRandomNumbers: true)), before = await shy.memory
        #expect(await write(Self.recipe(Self.file("Ana", hasOwnKeys: true)), to: shy) == .needsNumber)
        #expect(await shy.memory == before)
        #expect(await write(Self.recipe(Self.file("Ana")), to: shy) == nil)
        #expect(await words(on: shy) == "Ana")
        // A reader that gives it another way round doesn't agree with the card.
        let turned = WatchedChip(card()) { $0[0] == 0xFF ? Data(S.number.reversed()) + $1.suffix(2) : $1 }
        #expect(await write(Self.recipe(Self.file("Ana", hasOwnKeys: true)), to: turned) == .needsNumber)
    }

    /// What only the card's to read isn't said while nobody's signed in, and what should come hidden isn't believed in plain.
    @Test func nothingSecretIsSaidInPlain() async throws {
        let chip = WatchedChip(card { $0.applications[Self.here] = .init(keys: [.new, .new], files: [1: .init(read: 14, write: 0, bytes: Data(count: 32))]) }), key = [UInt8](Self.kept[Self.master]!)
        var card = DESFireCard(ChipSession(chip))
        #expect(try await card.select(Self.here))
        for isSignedIn in [false, true] {
            await #expect(throws: ChipError.refused(0)) { try await card.changeKey(1, from: ChipFilePlan.factoryKey, to: key, isSignedIn: isSignedIn) }
        }
        await #expect(throws: ChipError.refused(0)) { try await card.write(Array("Ana".utf8), to: 1, at: 0) }
        await #expect(throws: ChipError.refused(0)) { try await card.read(0..<8, of: 1, isOpen: false) }
        #expect(await chip.commands.count == 1)
    }

    /// Each time somebody signs in, what they make up is new.
    @Test func whatsMadeUpIsNeverTheSame() async throws {
        let watched = WatchedChip(card())
        for words in ["Ana", "Ana"] { #expect(await write(Self.recipe(Self.file(words)), to: watched) == nil) }
        let told = await watched.commands.filter { $0[1] == 0xAF && $0.count > 5 }
        #expect(told.count >= 8 && Set(told).count == told.count)
    }

    /// A read key nobody has chosen yet doesn't come back as one nobody needs.
    @Test func aKeyThatIsntChosenStaysSo() throws {
        let door = ChipSector.Key.kept(UUID(), name: "Doors")
        for file in [ChipFile(words: "x", readKey: .factory), ChipFile(words: "x", masterKey: door, writeKey: door, readKey: .factory), ChipFile(words: "x", masterKey: door, writeKey: door),
                     ChipFile(words: "x", masterKey: door, writeKey: door, readKey: door, hasOwnKeys: true)] {
            #expect(try JSONDecoder().decode(ChipFile.self, from: JSONEncoder().encode(file)) == file)
        }
        #expect(ChipRecipe(files: [ChipFile(words: "x", masterKey: door, writeKey: door, readKey: .factory)]).problems == [.needsKey(application: 1)])
        #expect([0, 1, 32, 33].map(ChipFile.size(for:)) == [32, 32, 32, 64])
    }

    // MARK: Told wrong

    /// One bit changed on its way back, in any answer: it's never taken for done.
    @Test func aChangedAnswerIsNoticed() async throws {
        let recipe = Self.recipe(Self.file("Ana Silva, 000123"))
        let whole = WatchedChip(card())
        #expect(await write(recipe, to: whole) == nil)
        for index in 0..<(await whole.commands.count) {
            for place in [0, -3] {
                let counter = Counter(), watched = WatchedChip(card()) { _, answer in
                    guard counter.next() == index, answer.count > 2 else { return answer }
                    var answer = answer
                    answer[place < 0 ? answer.count + place : place] ^= 0x04
                    return answer
                }
                let error = await write(recipe, to: watched)
                // What it says before anybody's signed in can't be checked. Whatever comes of it, the words are there when it says so.
                if error == nil { #expect(await words(on: watched.card) == "Ana Silva, 000123") }
                await watched.card.putBack()
                let again = await write(recipe, to: watched.card)
                #expect(again == nil, "\(index)")
            }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = -1
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    /// Whatever a card says, it ends, and soon.
    @Test func aCardThatLiesIsLeft() async throws {
        let recipe = Self.recipe(Self.file("Ana Silva", hasOwnKeys: true)), greeting = Data([0x3B, 0x81, 0x80, 0x01, 0x80, 0x80])
        let ends = HostileChip(greeting) { _, _ in [0x91, 0xAF] }
        #expect(await write(recipe, to: ends) != nil)
        #expect(await ends.count < 300)
        var random = SeededRandom(9)
        for _ in 0..<400 {
            let seed = UInt64.random(in: 0...(.max), using: &random), lies = Int.random(in: 0...40, using: &random)
            let counter = Counter(), watched = WatchedChip(card { $0.applications[Self.here] = Self.doors() }) { command, answer in
                guard counter.next() >= lies else { return answer }
                var random = SeededRandom(seed &+ UInt64(command[1]))
                let bytes = (0..<Int.random(in: 0...70, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
                return Data(bytes) + (Bool.random(using: &random) ? [0x91, 0x00] : [0x91, [0xAF, 0xAE, 0x1E, 0x0C].randomElement(using: &random)!])
            }
            let error = await write(recipe, to: watched)
            #expect(error != nil)
            #expect(await watched.commands.count < 600)
        }
        // A file it says is as long as can be.
        let long = WatchedChip(card { $0.applications[Self.here] = Self.doors() }) { $0[1] == 0xF5 ? Data([0, 3, 0xF0, 0x34, 0xFF, 0xFF, 0xFF, 0x91, 0x00]) : $1 }
        #expect(await write(Self.recipe(Self.file("7")), to: long) == .otherFile(application: Self.here, file: 1))
    }

    @Test func cancellingLeavesTheCard() async throws {
        let card = card(), before = await card.memory
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await ChipSession(card).write(Self.recipe(Self.file("7")), key: Self.key)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await card.memory == before)
    }

    // MARK: In a badge

    private static let fields = [DataField(name: "Full Name"), DataField(name: "ID Number"), DataField(name: "Expires", kind: .date)]

    @Test func filesAreMergedRenamedAndFound() throws {
        let ids = Self.fields.map(\.id), chip = Self.recipe(Self.file("{ID Number};{Expires|yyMM}"), Self.file("{Full Name}", 2))
        let design = BadgeDesign(data: RecordSamples.data(Self.fields, [["Ana Silva", "000123", "2028-12-31"], ["Bo Chen", "", ""]]), chip: chip), context = RecordSamples.context("de_DE")
        #expect(design.merged(with: design.data.records[0], context: context).chip?.files.map(\.words) == ["000123;2812", "Ana Silva"])
        #expect(design.usedFields.map(\.id) == ids && design.chipUses(of: ids[1]) == [.chip])
        #expect(design.renamingField(ids[1], to: "Badge").chip?.files.map(\.words) == ["{Badge};{Expires|yyMM}", "{Full Name}"])
        #expect(design.removingField(ids[1]).chip == chip)
        #expect(design.problems(for: design.data.records[0], context: context).isEmpty)
        #expect(design.problems(for: design.data.records[1], context: context).map(\.kind) == [.emptyField(ids[1]), .emptyField(ids[2])])
        var draft = FieldDraft(design)
        #expect(draft.uses(of: ids[1]) == [.chip])
        draft.rename(ids[1], to: "Badge")
        #expect(draft.applied(to: design, context: context).chip?.files[0].words == "{Badge};{Expires|yyMM}")
        var twice = design
        twice.chip?.files[1].file = 1
        let problem = try #require(twice.problems(for: twice.data.records[0], context: context).first)
        #expect(problem.kind == .chip(.filesOverlap(application: Self.here, file: 1)) && problem.message == "Ana Silva’s smart card can’t be written. Two things go in file 1 of application F51800. Give one of them another file.")
    }

    @Test func whichCardsTakeFiles() {
        #expect(Self.recipe(Self.file("7")).kinds == [.desfire] && ChipKind.desfire.room == 0 && ChipFile.hex(1) == "000001" && ChipFile.hex(0xF51800) == "F51800" && ChipFile.hex(-3) == "-3")
        #expect([1, 32, 33, 8_160].map(ChipFile.size) == [32, 32, 64, 8_160])
    }
}
